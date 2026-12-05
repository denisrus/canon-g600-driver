#include "ivec-commands.h"

#include <libxml/xmlwriter.h>
#include <string.h>

#include "filter-support.h"

/* Canon's print-service job ID, sent with every command of the job. */
static const char* const kJobID = "00000002";

void g680_emit_with_adjustments(FILE* out, const char* operation, const G680Field* fields,
                                const G680Field* adjustments) {
  xmlBufferPtr b = xmlBufferCreate();
  if (!b) {
    g680_fail("cannot allocate XML buffer");
  }
  xmlTextWriterPtr w = xmlNewTextWriterMemory(b, 0);
  if (!w) {
    g680_fail("cannot allocate XML writer");
  }
#define XML(call)                       \
  do {                                  \
    if ((call) < 0) {                   \
      g680_fail("XML encoding failed"); \
    }                                   \
  } while (0)
  // Match Canon's declaration spelling and contiguous <cmd> framing.
  // libxml's document writer uppercases UTF-8 and adds a newline.
  XML(xmlTextWriterStartElement(w, BAD_CAST "cmd"));
  XML(xmlTextWriterWriteAttribute(w, BAD_CAST "xmlns:ivec", BAD_CAST "http://www.canon.com/ns/cmd/2008/07/common/"));
  XML(xmlTextWriterWriteAttribute(w, BAD_CAST "xmlns:vcn", BAD_CAST "http://www.canon.com/ns/cmd/2008/07/canon/"));
  XML(xmlTextWriterStartElement(w, BAD_CAST "ivec:contents"));
  XML(xmlTextWriterWriteElement(w, BAD_CAST "ivec:operation", BAD_CAST operation));
  XML(xmlTextWriterStartElement(w, BAD_CAST "ivec:param_set"));
  XML(xmlTextWriterWriteAttribute(w, BAD_CAST "servicetype", BAD_CAST "print"));
  XML(xmlTextWriterWriteElement(w, BAD_CAST "ivec:jobID", BAD_CAST kJobID));
  for (const G680Field* f = fields; f && f->name; f++) {
    XML(xmlTextWriterWriteElement(w, BAD_CAST f->name, BAD_CAST f->value));
  }
  if (adjustments) {
    XML(xmlTextWriterStartElement(w, BAD_CAST "ivec:color_adjustment"));
    for (const G680Field* f = adjustments; f->name; f++) {
      XML(xmlTextWriterStartElement(w, BAD_CAST "ivec:color_adjustment_item"));
      XML(xmlTextWriterWriteAttribute(w, BAD_CAST "name", BAD_CAST f->name));
      XML(xmlTextWriterWriteString(w, BAD_CAST f->value));
      XML(xmlTextWriterEndElement(w));
    }
    XML(xmlTextWriterEndElement(w));
  }
  XML(xmlTextWriterEndElement(w));
  XML(xmlTextWriterEndElement(w));
  XML(xmlTextWriterEndElement(w));
  XML(xmlTextWriterEndDocument(w));
  xmlFreeTextWriter(w);
  /* No whitespace between an XML command and its following binary data. */
  size_t len = xmlBufferLength(b);
  while (len && (b->content[len - 1] == '\n' || b->content[len - 1] == '\r')) {
    len--;
  }
  static const char declaration[] = "<?xml version=\"1.0\" encoding=\"utf-8\"?>";
  if (fwrite(declaration, 1, sizeof(declaration) - 1, out) != sizeof(declaration) - 1) {
    g680_fail("cannot write XML declaration");
  }
  if (fwrite(b->content, 1, len, out) != len) {
    g680_fail("cannot write XML");
  }
  xmlBufferFree(b);
#undef XML
}

void g680_emit(FILE* out, const char* operation, const G680Field* fields) {
  g680_emit_with_adjustments(out, operation, fields, NULL);
}

void g680_transfer(FILE* in, FILE* out, size_t count) {
  unsigned char buffer[65536];
  while (count) {
    size_t n = count < sizeof(buffer) ? count : sizeof(buffer);
    if (fread(buffer, 1, n, in) != n) {
      g680_fail("truncated input raster");
    }
    if (fwrite(buffer, 1, n, out) != n) {
      g680_fail("cannot write output");
    }
    count -= n;
  }
}
