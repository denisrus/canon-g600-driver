/* Identifying the printer from its IPP attributes and IEEE 1284 device ID. */

#include <ctype.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

#include "auto-setup.h"
#include "media-quality/g600-models.h"
#include "transport/usb/usb-transport.h"

const char* g600_text_attribute(ipp_t* response, const char* name) {
  ipp_attribute_t* attr = ippFindAttribute(response, name, IPP_TAG_ZERO);
  if (!attr || ippGetGroupTag(attr) != IPP_TAG_PRINTER || ippGetCount(attr) != 1) {
    return NULL;
  }
  ipp_tag_t tag = ippGetValueTag(attr);
  if (tag != IPP_TAG_TEXT && tag != IPP_TAG_NAME && tag != IPP_TAG_KEYWORD && tag != IPP_TAG_URI) {
    return NULL;
  }
  return ippGetString(attr, 0, NULL);
}

/* Narrows [*start, *end) to exclude leading and trailing whitespace. */
static void trim_span(const char** start, const char** end) {
  while (*start < *end && isspace((unsigned char)**start)) {
    (*start)++;
  }
  while (*end > *start && isspace((unsigned char)(*end)[-1])) {
    (*end)--;
  }
}

static int key_is(const char* key, size_t length, const char* name) {
  return length == strlen(name) && !strncasecmp(key, name, length);
}

/* Copies the value of the first `short_key` or `long_key` field of an IEEE 1284 device ID.
 * Leaves `value` unchanged when the field is missing or does not fit. */
static void device_id_value(const char* id, const char* short_key, const char* long_key, char* value, size_t capacity) {
  if (!id || strlen(id) > 4096) {
    return;
  }
  for (const char* p = id; *p;) {
    const char* end = strchr(p, ';');
    if (!end) {
      end = p + strlen(p);
    }
    const char* colon = memchr(p, ':', (size_t)(end - p));
    if (colon) {
      const char *key = p, *key_end = colon;
      trim_span(&key, &key_end);
      size_t n = (size_t)(key_end - key);
      if (key_is(key, n, short_key) || key_is(key, n, long_key)) {
        const char* field = colon + 1;
        trim_span(&field, &end);
        if ((size_t)(end - field) < capacity) {
          memcpy(value, field, (size_t)(end - field));
          value[end - field] = 0;
        }
        return;
      }
    }
    p = *end ? end + 1 : end;
  }
}

const char* g600_model_in(const char* text) {
  if (!text || strlen(text) > 1024) {
    return NULL;
  }
  for (size_t i = 0; i < G600_MODEL_COUNT; i++) {
    for (const char* p = text; (p = strcasestr(p, g600_models[i])); p++) {
      if ((p == text || !isalnum((unsigned char)p[-1])) && !isalnum((unsigned char)p[4])) {
        return g600_models[i];
      }
    }
  }
  return NULL;
}

/* The serial number in a usb:// address, used when the device ID has none. */
static void usb_address_serial(const char* uri, char* serial, size_t capacity) {
  G680USBAddress address;
  if (!strncmp(uri, "usb://", 6) && g680_usb_address(uri, &address) && strlen(address.serial) < capacity) {
    strcpy(serial, address.serial);
  }
}

int g600_identify_printer(ipp_t* response, const char* uri, G600PrinterIdentity* identity) {
  char manufacturer[128] = "", id_model[128] = "";
  identity->serial[0] = 0;
  const char* id = g600_text_attribute(response, "printer-device-id");
  device_id_value(id, "MFG", "MANUFACTURER", manufacturer, sizeof(manufacturer));
  device_id_value(id, "MDL", "MODEL", id_model, sizeof(id_model));
  device_id_value(id, "SN", "SERIALNUMBER", identity->serial, sizeof(identity->serial));
  if (!*identity->serial) {
    usb_address_serial(uri, identity->serial, sizeof(identity->serial));
  }
  const char* reported = g600_text_attribute(response, "printer-make-and-model");
  const char* model = g600_model_in(id_model);
  const char* reported_model = g600_model_in(reported);
  // Two specific but different regional models cannot both be right.
  int conflict = model && reported_model && strcmp(model, "G600") && strcmp(reported_model, "G600") &&
                 strcmp(model, reported_model);
  if (!model || !strcmp(model, "G600")) {
    model = reported_model ? reported_model : model;
  }
  int canon = *manufacturer ? !strcasecmp(manufacturer, "Canon") : reported && !strncasecmp(reported, "Canon ", 6);
  if (!canon || !model || conflict || (*id_model && !g600_model_in(id_model))) {
    return 0;
  }
  snprintf(identity->label, sizeof(identity->label), !strcmp(model, "G600") ? "Canon G600 series" : "Canon %s", model);
  return 1;
}
