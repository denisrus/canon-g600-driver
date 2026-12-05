/* Printer attention conditions and status messages, reported as CUPS STATE and INFO lines. */

#include <stdio.h>
#include <string.h>

#include "usb-status-internal.h"

/* Printer attention conditions, as bits in G680USBStatus.reasons. */
enum { reason_media_jam, reason_door_open, reason_media_empty, reason_attention, reason_count };

static const char* const reason_keywords[] = {"media-jam-error", "cover-open-error", "media-empty-error",
                                              "com.g600.attention-required-error"};

static const char* const reason_signals[] = {"MediaJam", "DoorOpen", "MediaEmpty", "AttentionRequired"};

static const char* const reason_guidance[] = {"Paper is jammed. Remove the jammed paper.", "Close the printer cover.",
                                              "No paper. Load paper in the rear tray.", "Check the printer display."};

/* Whether the snapshot's status detail or detail list carries `signal`. */
static int reports_signal(xmlNodePtr params, const char* signal) {
  if (g680_xml_text_equals(g680_xml_child(params, "status_detail"), signal)) {
    return 1;
  }
  xmlNodePtr details = g680_xml_child(params, "status_detail_list");
  for (xmlNodePtr item = details ? details->children : NULL; item; item = item->next) {
    if (g680_xml_is_element(item, "item") && g680_xml_text_equals(item, signal)) {
      return 1;
    }
  }
  return 0;
}

/* Returns the attention conditions as reason bits. An unexplained stop or support code is
 * reported as a generic attention condition. */
static int device_reasons(xmlNodePtr params, const char* mode, const char* code) {
  int reasons = 0;
  for (int i = 0; i < reason_count; i++) {
    if (reports_signal(params, reason_signals[i])) {
      reasons |= 1 << i;
    }
  }
  if (!reasons && (*code || !strcmp(mode, "stopped") || !strcmp(mode, "notready"))) {
    reasons = 1 << reason_attention;
  }
  return reasons;
}

/* Reports each condition that changed since the last snapshot. Returns guidance for the first
 * active condition, or NULL. */
static const char* report_reason_changes(const G680USBStatus* state, int reasons) {
  const char* guidance = NULL;
  for (int i = 0; i < reason_count; i++) {
    int set = reasons & (1 << i);
    if (state->reasons < 0 || !!set != !!(state->reasons & (1 << i))) {
      fprintf(stderr, "STATE: %c%s\n", set ? '+' : '-', reason_keywords[i]);
    }
    if (set && !guidance) {
      guidance = reason_guidance[i];
    }
  }
  return guidance;
}

/* The status message shown when no attention condition needs guidance, or NULL for none. */
static const char* activity_message(const G680USBStatus* state, const char* mode) {
  static const char* outcomes[] = {"Printing completed.", "Printer ended the job.", "Printer canceled the job.",
                                   "Printer reports the job failed."};
  if (state->terminal_job) {
    return outcomes[state->terminal_job - 1];
  }
  if (!strcmp(mode, "busying")) {
    return "Printer is busy.";
  }
  if (!strcmp(mode, "canceling")) {
    return "Canceling printing.";
  }
  if (state->active_job || (!state->job_uuid && !strcmp(mode, "processing"))) {
    return "Printing.";
  }
  if (!strcmp(mode, "idle") && (!state->job_uuid || state->reasons > 0)) {
    return "Printer is idle.";
  }
  return NULL;
}

/* Sends `text`, with its support code, as an INFO message when it differs from the last one. */
static void publish_message(G680USBStatus* state, const char* text, const char* code) {
  if (!text) {
    state->message[0] = 0;
    return;
  }
  char message[sizeof(state->message)];
  if (*code) {
    snprintf(message, sizeof(message), "%s (Support Code: %s)", text, code);
  } else {
    snprintf(message, sizeof(message), "%s", text);
  }
  if (strcmp(state->message, message)) {
    strcpy(state->message, message);
    fprintf(stderr, "INFO: %s\n", message);
  }
}

/* Reads the alphanumeric support code; anything else is discarded. */
static void support_code(xmlNodePtr params, char* code, size_t size) {
  g680_xml_text(g680_xml_child(params, "current_support_code"), code, size);
  if (strspn(code, "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz") != strlen(code)) {
    code[0] = 0;
  }
}

void g680_status_handle_device(G680USBStatus* state, xmlNodePtr params) {
  char mode[32], code[16];
  if (!g680_xml_text(g680_xml_child(params, "status"), mode, sizeof(mode))) {
    return;
  }
  support_code(params, code, sizeof(code));
  int reasons = device_reasons(params, mode, code);
  const char* text = report_reason_changes(state, reasons);
  if (!strcmp(code, "2114")) {
    text = "Paper settings do not match. Check the paper size and type on the printer.";
  }
  // The activity message considers the previous snapshot's reasons.
  if (!text) {
    text = activity_message(state, mode);
  }
  state->reasons = reasons;
  publish_message(state, text, code);
}
