/* Strict accessors for the printer's IVEC status XML. */

#include <stdlib.h>
#include <string.h>

#include "usb-status-internal.h"

/* Canon IVEC namespace of the printer's status XML. */
static const char canon[] = "http://www.canon.com/ns/cmd/2008/07/common/";

int g680_xml_is_element(xmlNodePtr node, const char* name) {
  return node && node->type == XML_ELEMENT_NODE && node->ns && xmlStrEqual(node->ns->href, BAD_CAST canon) &&
         xmlStrEqual(node->name, BAD_CAST name);
}

xmlNodePtr g680_xml_child(xmlNodePtr node, const char* name) {
  for (xmlNodePtr item = node ? node->children : NULL; item; item = item->next) {
    if (g680_xml_is_element(item, name)) {
      return item;
    }
  }
  return NULL;
}

int g680_xml_text(xmlNodePtr node, char* buffer, size_t size) {
  // Scalar fields are text-only. Don't flatten embedded elements or entities.
  buffer[0] = 0;
  xmlNodePtr text = node ? node->children : NULL;
  if (!text || text->next || (text->type != XML_TEXT_NODE && text->type != XML_CDATA_SECTION_NODE) || !text->content) {
    return 0;
  }
  size_t n = strlen((const char*)text->content);
  if (n >= size) {
    return 0;
  }
  memcpy(buffer, text->content, n + 1);
  return 1;
}

int g680_xml_text_equals(xmlNodePtr node, const char* expected) {
  char text[128];
  return g680_xml_text(node, text, sizeof(text)) && !strcmp(text, expected);
}

int g680_xml_integer(xmlNodePtr node, int min, int max, int* result) {
  char text[24], *end;
  if (!g680_xml_text(node, text, sizeof(text)) || !text[0]) {
    return 0;
  }
  long n = strtol(text, &end, 10);
  if (*end || n < min || n > max) {
    return 0;
  }
  *result = (int)n;
  return 1;
}
