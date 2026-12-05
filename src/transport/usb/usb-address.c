/* Parsing and validating usb://Canon/<model>?serial=…&location=… addresses. */

#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "media-quality/g600-models.h"
#include "usb-transport.h"

/* Percent-decodes `length` bytes into `output`. Rejects control characters and truncation. */
static int percent_decode(const char* start, size_t length, char* output, size_t capacity) {
  size_t n = 0;
  for (size_t i = 0; i < length; i++) {
    unsigned char c = start[i];
    if (c == '%') {
      if (i + 2 >= length || !isxdigit(start[i + 1]) || !isxdigit(start[i + 2])) {
        return 0;
      }
      char hex[3] = {start[i + 1], start[i + 2], 0};
      c = (unsigned char)strtoul(hex, NULL, 16);
      i += 2;
    }
    if (c < 32 || c == 127 || n + 1 >= capacity) {
      return 0;
    }
    output[n++] = c;
  }
  output[n] = 0;
  return 1;
}

/* Whether `model` is a G600-family name, optionally followed by " series". */
static int is_supported_model(const char* model) {
  for (size_t i = 0; i < G600_MODEL_COUNT; i++) {
    size_t length = strlen(g600_models[i]);
    if (!strncasecmp(model, g600_models[i], length) && (!model[length] || !strcasecmp(model + length, " series"))) {
      return 1;
    }
  }
  return 0;
}

/* Parameters already seen in the address query; each may appear once. */
typedef struct {
  int serial, location;
} SeenParameters;

/* Applies one decoded key=value pair of the address query. Returns 0 for an invalid parameter. */
static int apply_query_parameter(const char* key, const char* value, G680USBAddress* address, SeenParameters* seen) {
  if (!strcmp(key, "serial")) {
    if (seen->serial++ || !*value) {
      return 0;
    }
    strcpy(address->serial, value);
    return 1;
  }
  if (!strcmp(key, "location")) {
    char* tail;
    unsigned long location = strtoul(value, &tail, 0);
    if (seen->location++ || !*value || *tail || !location || location > 0xffffffffUL) {
      return 0;
    }
    address->location = (unsigned)location;
    return 1;
  }
  // Apple's backend options are accepted and ignored.
  return !strcmp(key, "interface") || !strcmp(key, "waiteof");
}

/* Parses the `?key=value&...` query that starts at `query`, which may be NULL. */
static int parse_address_query(const char* query, G680USBAddress* address) {
  SeenParameters seen = {0};
  while (query && *++query) {
    const char* end = strchr(query, '&');
    if (!end) {
      end = query + strlen(query);
    }
    const char* equal = memchr(query, '=', (size_t)(end - query));
    if (!equal) {
      return 0;
    }
    char key[64], value[256];
    if (!percent_decode(query, (size_t)(equal - query), key, sizeof(key)) ||
        !percent_decode(equal + 1, (size_t)(end - equal - 1), value, sizeof(value)) ||
        !apply_query_parameter(key, value, address, &seen)) {
      return 0;
    }
    if (!*end) {
      break;
    }
    query = end;
  }
  return 1;
}

int g680_usb_address(const char* uri, G680USBAddress* address) {
  if (!uri || !address || strncmp(uri, "usb://Canon/", 12) || strlen(uri) > 4000 || strchr(uri, '#')) {
    return 0;
  }
  const char* rest = uri + 12;
  const char* query = strchr(rest, '?');
  size_t n = query ? (size_t)(query - rest) : strlen(rest);
  char model[128];
  if (!percent_decode(rest, n, model, sizeof(model)) || !is_supported_model(model)) {
    return 0;
  }
  memset(address, 0, sizeof(*address));
  return parse_address_query(query, address);
}
