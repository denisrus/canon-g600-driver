/* Bounded HTTP framing shared by USB IPP status and Canon CHMP settings.
 * Source bytes are read through the USB transport's packet buffer. */
#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "usb-transport.h"

#define BODY_LIMIT (2 * 1024 * 1024)
#define LINE_LIMIT 8192
#define HEADER_LIMIT 16384
#define REQUEST_TIMEOUT_MS 5000

#pragma mark - Reading

static int read_exact(G680USBConnection* c, void* data, size_t length) {
  while (length) {
    ssize_t n = g680_usb_read(c, data, length);
    if (n <= 0) {
      return 0;
    }
    data = (char*)data + n;
    length -= (size_t)n;
  }
  return 1;
}

/* Reads one CRLF-terminated line into `text` without its terminator. */
static int read_line(G680USBConnection* c, char* text, size_t capacity) {
  size_t length = 0;
  while (length + 1 < capacity) {
    char b;
    if (!read_exact(c, &b, 1) || !b) {
      return 0;
    }
    text[length++] = b;
    if (b == '\n') {
      if (length < 2 || text[length - 2] != '\r') {
        return 0;
      }
      text[length - 2] = 0;
      return 1;
    }
  }
  return 0;
}

/* Parses an unsigned size in `base` that is no larger than the body limit. */
static int size_value(const char* text, int base, size_t* value) {
  if (!*text || *text == '-' || *text == '+') {
    return 0;
  }
  char* end;
  errno = 0;
  unsigned long long n = strtoull(text, &end, base);
  if (errno || *end || n > BODY_LIMIT) {
    return 0;
  }
  *value = (size_t)n;
  return 1;
}

#pragma mark - Request

/* Only the printer's IPP and CHMP endpoints are reachable through this transport. */
static int is_supported_request(const char* method, const char* path, const char* type, size_t length) {
  int knownMethod = !strcmp(method, "POST") || !strcmp(method, "GET");
  int knownPath = !strcmp(path, "/ipp/print") || !strcmp(path, "/canon/ij/command2/port1");
  int knownType = !strcmp(type, "application/ipp") || !strcmp(type, "application/octet-stream");
  return knownMethod && knownPath && knownType && length <= BODY_LIMIT;
}

static int send_request(G680USBConnection* c, const char* method, const char* path, const char* type, const void* body,
                        size_t length) {
  char headers[2048], session[320] = {0};
  if (*g680_usb_session(c)) {
    snprintf(session, sizeof(session), "X-CHMP-Session: %s\r\n", g680_usb_session(c));
  }
  const char* chmp = strcmp(type, "application/ipp") ? "X-CHMP-Version: 1.3.0\r\nX-CHMP-Timeout: 5\r\n" : "";
  int n = snprintf(headers, sizeof(headers),
                   "%s %s HTTP/1.1\r\nHost: localhost\r\nContent-Type: "
                   "%s\r\nContent-Length: %zu\r\nConnection: Keep-Alive\r\n%s%s\r\n",
                   method, path, type, length, chmp, session);
  return n >= 0 && (size_t)n < sizeof(headers) && g680_usb_write(c, headers, (size_t)n) &&
         g680_usb_write(c, body, length);
}

#pragma mark - Response

typedef enum { response_ok, response_rejected, response_malformed } ResponseStatus;

/* Reads the status line. A rejection is described in `error`. */
static ResponseStatus read_status_line(G680USBConnection* c, char* error, size_t capacity) {
  char text[LINE_LIMIT];
  if (!read_line(c, text, sizeof(text)) || (strncmp(text, "HTTP/1.1 ", 9) && strncmp(text, "HTTP/1.0 ", 9))) {
    return response_malformed;
  }
  if (!strncmp(text + 9, "200", 3) && (!text[12] || text[12] == ' ')) {
    return response_ok;
  }
  if (!strncmp(text + 9, "409", 3)) {
    snprintf(error, capacity,
             "The printer's settings interface is busy. Finish the other "
             "printer operation and refresh.");
  } else {
    snprintf(error, capacity, "The USB printer rejected the request (%s).", text);
  }
  return response_rejected;
}

/* How the response headers frame the body. */
typedef struct {
  size_t content_length;
  int has_length;
  int chunked;
} BodyFraming;

/* Interprets one `Name: value` header held in `text`. Returns 0 for a malformed or repeated header. */
static int apply_header(G680USBConnection* c, char* text, BodyFraming* framing) {
  char* value = strchr(text, ':');
  if (!value) {
    return 0;
  }
  *value++ = 0;
  while (*value == ' ' || *value == '\t') {
    value++;
  }
  if (!strcasecmp(text, "content-length")) {
    if (framing->has_length || !size_value(value, 10, &framing->content_length)) {
      return 0;
    }
    framing->has_length = 1;
  } else if (!strcasecmp(text, "transfer-encoding")) {
    if (framing->chunked || strcasecmp(value, "chunked")) {
      return 0;
    }
    framing->chunked = 1;
  } else if (!strcasecmp(text, "x-chmp-session")) {
    return g680_usb_set_session(c, value);
  }
  return 1;
}

/* Reads headers up to the blank line. A response cannot declare both framings. */
static int read_headers(G680USBConnection* c, BodyFraming* framing) {
  char text[LINE_LIMIT];
  size_t total = 0;
  for (;;) {
    if (!read_line(c, text, sizeof(text))) {
      return 0;
    }
    total += strlen(text) + 2;
    if (total > HEADER_LIMIT) {
      return 0;
    }
    if (!*text) {
      return !(framing->chunked && framing->has_length);
    }
    if (!apply_header(c, text, framing)) {
      return 0;
    }
  }
}

/* Reads a chunked body into `output`, which holds BODY_LIMIT bytes. Trailers are not accepted. */
static int read_chunked_body(G680USBConnection* c, unsigned char* output, size_t* used) {
  char text[LINE_LIMIT];
  for (;;) {
    if (!read_line(c, text, sizeof(text))) {
      return 0;
    }
    char* extension = strchr(text, ';');
    if (extension) {
      *extension = 0;
    }
    size_t count;
    if (!size_value(text, 16, &count) || count > BODY_LIMIT - *used) {
      return 0;
    }
    if (!count) {
      return read_line(c, text, sizeof(text)) && !*text;
    }
    char crlf[2];
    if (!read_exact(c, output + *used, count) || !read_exact(c, crlf, 2) || memcmp(crlf, "\r\n", 2)) {
      return 0;
    }
    *used += count;
  }
}

/* Reads the body as its headers frame it. An unframed body is accepted only when `requiresFraming`
 * is false, and is then empty. Returns a NUL-terminated buffer the caller frees, or NULL. */
static unsigned char* read_body(G680USBConnection* c, const BodyFraming* framing, int requiresFraming, size_t* length) {
  unsigned char* output = malloc(BODY_LIMIT + 1);
  if (!output) {
    return NULL;
  }
  size_t used = 0;
  int complete = !requiresFraming;
  if (framing->chunked) {
    complete = read_chunked_body(c, output, &used);
  } else if (framing->has_length) {
    complete = read_exact(c, output, framing->content_length);
    used = framing->content_length;
  }
  if (!complete) {
    free(output);
    return NULL;
  }
  output[used] = 0;
  *length = used;
  return output;
}

#pragma mark - Transaction

int g680_usb_http(G680USBConnection* c, const char* method, const char* path, const char* type, const void* body,
                  size_t length, void** response, size_t* response_length, char* error, size_t capacity) {
  *response = NULL;
  *response_length = 0;
  g680_usb_timeout(c, REQUEST_TIMEOUT_MS);
  if (!c || !is_supported_request(method, path, type, length)) {
    snprintf(error, capacity, "Invalid USB request.");
    return 0;
  }
  if (!send_request(c, method, path, type, body, length)) {
    snprintf(error, capacity, "USB request could not be sent. Check the connection and retry.");
    return 0;
  }
  ResponseStatus status = read_status_line(c, error, capacity);
  if (status == response_rejected) {
    return 0;
  }
  // A CHMP POST acknowledgement may omit its body length; GET and IPP responses must be framed.
  int requiresFraming = !strcmp(method, "GET") || !strcmp(type, "application/ipp");
  BodyFraming framing = {0};
  if (status == response_ok && read_headers(c, &framing)) {
    *response = read_body(c, &framing, requiresFraming, response_length);
  }
  if (!*response) {
    snprintf(error, capacity,
             "The USB printer response was incomplete, oversized or incorrectly "
             "framed. Refresh before retrying.");
    return 0;
  }
  return 1;
}
