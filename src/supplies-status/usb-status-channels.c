/* Opening status: checks that the CUPS USB backend offers idle side and back
 * channels and that its device is a G600 speaking IVEC. */

#include <cups/sidechannel.h>
#include <poll.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

#include "media-quality/g600-models.h"
#include "usb-status-internal.h"

static int is_g600_model(const char* name) {
  for (size_t i = 0; i < G600_MODEL_COUNT; i++) {
    if (!strncasecmp(name, g600_models[i], 4) && (!name[4] || !strcasecmp(name + 4, " series"))) {
      return 1;
    }
  }
  return 0;
}

/* Whether a comma-separated command set (modified in place) lists IVEC. */
static int lists_ivec(char* commands) {
  char* next;
  for (char* cmd = strtok_r(commands, ",", &next); cmd; cmd = strtok_r(NULL, ",", &next)) {
    if (!strcasecmp(cmd, "IVEC")) {
      return 1;
    }
  }
  return 0;
}

/* Whether an IEEE 1284 device ID (modified in place) identifies a Canon G600 that speaks IVEC. */
static int is_g600_device_id(char* id) {
  int manufacturer = 0, model = 0, ivec = 0;
  char* next;
  for (char* field = strtok_r(id, ";", &next); field; field = strtok_r(NULL, ";", &next)) {
    if (!strcasecmp(field, "MFG:Canon")) {
      manufacturer = 1;
    } else if (!strncasecmp(field, "MDL:", 4)) {
      model |= is_g600_model(field + 4);
    } else if (!strncasecmp(field, "CMD:", 4)) {
      ivec |= lists_ivec(field + 4);
    }
  }
  return manufacturer && model && ivec;
}

/* Whether this filter runs under a backend that provides idle side and back channels. */
static int channels_available(void) {
  struct stat back, side;
  if (fstat(backchannel, &back) || (!S_ISFIFO(back.st_mode) && !S_ISSOCK(back.st_mode)) || fstat(CUPS_SC_FD, &side) ||
      !S_ISSOCK(side.st_mode)) {
    return 0;
  }
  struct pollfd channels[] = {{.fd = backchannel}, {.fd = CUPS_SC_FD}};
  return poll(channels, 2, 0) == 0;
}

static int backend_supports_bidi(void) {
  char bidi = 0;
  int size = 1;
  return cupsSideChannelDoRequest(CUPS_SC_CMD_GET_BIDI, &bidi, &size, 0.75) == CUPS_SC_STATUS_OK && size == 1 &&
         bidi == CUPS_SC_BIDI_SUPPORTED;
}

/* Asks the backend for the device ID, NUL-terminated in `id`. */
static int backend_device_id(char* id, int capacity) {
  int size = capacity - 1;
  if (cupsSideChannelDoRequest(CUPS_SC_CMD_GET_DEVICE_ID, id, &size, 0.75) != CUPS_SC_STATUS_OK || size < 1 ||
      size >= capacity) {
    return 0;
  }
  id[size] = 0;
  return 1;
}

int g680_usb_status_open(G680USBStatus* state, const char* uri) {
  if (!uri || strncmp(uri, "usb://", 6) || !channels_available() || !backend_supports_bidi()) {
    return 0;
  }
  char id[2048];
  if (!backend_device_id(id, (int)sizeof(id))) {
    return 0;
  }
  state->reasons = -1;
  state->connected = is_g600_device_id(id);
  return state->connected;
}
