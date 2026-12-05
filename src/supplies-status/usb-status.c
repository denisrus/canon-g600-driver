/* Reading the backend's back channel: splitting the stream into status documents,
 * handling each snapshot, and waiting for supplies or job completion. */

#include <errno.h>
#include <libxml/parser.h>
#include <poll.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "usb-status-internal.h"

static const char xml_declaration[] = "<?xml";

static double monotonic_seconds(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec * 1e-9;
}

/* Returns the successful print-service parameter set of a GetStatusResponse document, or NULL. */
static xmlNodePtr print_status_params(xmlDocPtr doc) {
  xmlNodePtr root = xmlDocGetRootElement(doc);
  if (doc->intSubset || doc->extSubset || !root || root->ns || !xmlStrEqual(root->name, BAD_CAST "cmd")) {
    return NULL;
  }
  xmlNodePtr contents = g680_xml_child(root, "contents");
  if (!g680_xml_text_equals(g680_xml_child(contents, "operation"), "GetStatusResponse")) {
    return NULL;
  }
  for (xmlNodePtr params = contents->children; params; params = params->next) {
    if (!g680_xml_is_element(params, "param_set")) {
      continue;
    }
    xmlChar* service = xmlGetProp(params, BAD_CAST "servicetype");
    int print = service && xmlStrEqual(service, BAD_CAST "print");
    xmlFree(service);
    if (print && g680_xml_text_equals(g680_xml_child(params, "response"), "OK")) {
      return params;
    }
  }
  return NULL;
}

static void handle_response(G680USBStatus* state, const char* data, size_t length) {
  xmlDocPtr doc =
      xmlReadMemory(data, (int)length, NULL, NULL, XML_PARSE_NONET | XML_PARSE_NOERROR | XML_PARSE_NOWARNING);
  if (!doc) {
    return;
  }
  xmlNodePtr params = print_status_params(doc);
  if (params) {
    state->last_snapshot = monotonic_seconds();
    g680_status_handle_supplies(state, params);
    g680_status_handle_job(state, params);
    g680_status_handle_device(state, params);
  }
  xmlFreeDoc(doc);
}

/* Finds the end of the document that starts before `cursor`. Sets `*restart` when a new
 * declaration begins first, which means the earlier document was truncated. */
static char* frame_boundary(char* cursor, const char* limit, int* restart) {
  // A job name can contain literal XML delimiters inside a CDATA section.
  while (cursor < limit) {
    char* tag = memchr(cursor, '<', (size_t)(limit - cursor));
    if (!tag) {
      break;
    }
    size_t remaining = (size_t)(limit - tag);
    if (remaining >= 9 && !memcmp(tag, "<![CDATA[", 9)) {
      char* end = memmem(tag + 9, remaining - 9, "]]>", 3);
      if (!end) {
        break;
      }
      cursor = end + 3;
    } else if (remaining >= 6 && !memcmp(tag, "</cmd>", 6)) {
      return tag + 6;
    } else if (remaining >= 5 && !memcmp(tag, xml_declaration, 5)) {
      *restart = 1;
      return tag;
    } else {
      cursor = tag + 1;
    }
  }
  return NULL;
}

/* Handles every complete document in the frame buffer. Returns where unconsumed bytes begin. */
static char* consume_documents(G680USBStatus* state) {
  char* cursor = state->frame;
  char* limit = state->frame + state->length;
  while (cursor < limit) {
    char* begin = memmem(cursor, (size_t)(limit - cursor), xml_declaration, sizeof(xml_declaration) - 1);
    if (!begin) {
      // Keep enough tail bytes for a split opening declaration.
      size_t tail = (size_t)(limit - cursor);
      return tail < sizeof(xml_declaration) ? cursor : limit - (sizeof(xml_declaration) - 2);
    }
    int restart = 0;
    char* finish = frame_boundary(begin + sizeof(xml_declaration) - 1, limit, &restart);
    if (!finish) {
      return begin;
    }
    if (!restart) {
      handle_response(state, begin, (size_t)(finish - begin));
    }
    cursor = finish;
  }
  return cursor;
}

/* Moves the unconsumed bytes to the start of the buffer, dropping a buffer that filled
 * without a complete document. */
static void compact_frame(G680USBStatus* state, char* cursor) {
  state->length = (size_t)(state->frame + state->length - cursor);
  if (state->length == sizeof(state->frame)) {
    state->length = 0;
  } else if (state->length) {
    memmove(state->frame, cursor, state->length);
  }
}

/* Reads available back-channel bytes. Returns 0 when nothing more can be read now. */
static int read_backchannel(G680USBStatus* state, int wait_ms) {
  // Some libcups versions read even after the backchannel timeout. Poll
  // the scheduler's descriptor directly so it cannot block print delivery.
  struct pollfd ready = {.fd = backchannel, .events = POLLIN};
  if (poll(&ready, 1, wait_ms) <= 0) {
    return 0;
  }
  if (!(ready.revents & POLLIN)) {
    state->connected = 0;
    return 0;
  }
  ssize_t bytes = read(backchannel, state->frame + state->length, sizeof(state->frame) - state->length);
  if (bytes <= 0) {
    if (!bytes || (errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK)) {
      state->connected = 0;
    }
    return 0;
  }
  state->length += (size_t)bytes;
  return 1;
}

void g680_usb_status_poll(G680USBStatus* state, int wait_ms) {
  if (!state->connected) {
    return;
  }
  for (int read_count = 0; read_count < 8; read_count++, wait_ms = 0) {
    if (!read_backchannel(state, wait_ms)) {
      return;
    }
    compact_frame(state, consume_documents(state));
  }
}

void g680_usb_status_wait_for_supply(G680USBStatus* state, const volatile sig_atomic_t* canceled) {
  double deadline = monotonic_seconds() + 4;
  while (state->connected && !*canceled && monotonic_seconds() < deadline) {
    int had_supplies = state->supplies_known;
    g680_usb_status_poll(state, 150);
    if (!had_supplies && state->supplies_known) {
      // The printer can have older snapshots buffered on its USB endpoint.
      double settle = monotonic_seconds() + .25;
      if (settle < deadline) {
        deadline = settle;
      }
    }
  }
}

int g680_usb_status_wait_for_job(G680USBStatus* state, const volatile sig_atomic_t* canceled) {
  // Keep the backend attached while a confirmed job is printing. A silent
  // device, missing UUID, or stalled status stream must never hold delivery.
  double seen_until = monotonic_seconds() + 3;
  double progress_until = monotonic_seconds() + 120;
  int pages = -1;
  while (state->connected && !*canceled && !state->terminal_job && monotonic_seconds() < seen_until &&
         monotonic_seconds() < progress_until) {
    g680_usb_status_poll(state, 150);
    if (state->active_job) {
      seen_until = state->last_snapshot + 3;
      if (state->printed > pages) {
        progress_until = monotonic_seconds() + 120;
        pages = state->printed;
      }
    }
  }
  return state->terminal_job && state->terminal_job != job_completed;
}
