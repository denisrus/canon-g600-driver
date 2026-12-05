/* Verify real libcups IPP messages through the production USB HTTP path. */
#include "transport/usb/usb-ipp.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct {
  unsigned char bytes[4096];
  size_t length, position;
} Buffer;
typedef struct {
  Buffer response;
  int wrong_id, requests;
} Fixture;
static ssize_t encode(void* context, ipp_uchar_t* data, size_t count) {
  Buffer* b = context;
  assert(b->length + count <= sizeof(b->bytes));
  memcpy(b->bytes + b->length, data, count);
  b->length += count;
  return (ssize_t)count;
}
static ssize_t input(void* context, void* data, size_t size) {
  Fixture* f = context;
  Buffer* b = &f->response;
  size_t n = b->length - b->position;
  if (n > size) {
    n = size;
  }
  if (n > 13) {
    n = 13;
  }
  if (!n) {
    return -1;
  }
  memcpy(data, b->bytes + b->position, n);
  b->position += n;
  return (ssize_t)n;
}
static int output(void* context, const void* data, size_t length) {
  Fixture* f = context;
  const unsigned char* bytes = data;
  if (length > 4 && !memcmp(data, "POST", 4)) {
    assert(strstr(data, "POST /ipp/print HTTP/1.1\r\n"));
    assert(strstr(data, "Content-Type: application/ipp"));
    return 1;
  }
  assert(length >= 8 && bytes[2] == 0 && bytes[3] == IPP_OP_GET_PRINTER_ATTRIBUTES);
  int id = (bytes[4] << 24) | (bytes[5] << 16) | (bytes[6] << 8) | bytes[7];
  ipp_t* response = ippNew();
  ippSetVersion(response, 2, 0);
  ippSetRequestId(response, id + f->wrong_id);
  ippSetStatusCode(response, IPP_STATUS_OK);
  ippAddString(response, IPP_TAG_OPERATION, IPP_TAG_CHARSET, "attributes-charset", NULL, "utf-8");
  ippAddString(response, IPP_TAG_OPERATION, IPP_TAG_LANGUAGE, "attributes-natural-language", NULL, "en");
  ippAddInteger(response, IPP_TAG_PRINTER, IPP_TAG_ENUM, "printer-state", 3);
  ippAddInteger(response, IPP_TAG_PRINTER, IPP_TAG_INTEGER, "marker-levels", 90);
  Buffer payload = {0};
  assert(ippWriteIO(&payload, encode, 1, NULL, response) == IPP_STATE_DATA);
  int header = snprintf((char*)f->response.bytes, sizeof(f->response.bytes),
                        "HTTP/1.1 200 OK\r\nContent-Length: %zu\r\n\r\n", payload.length);
  memcpy(f->response.bytes + header, payload.bytes, payload.length);
  f->response.length = (size_t)header + payload.length;
  f->requests++;
  ippDelete(response);
  return 1;
}
int main(void) {
  const char* attributes[] = {"printer-state", "marker-levels"};
  for (int wrong = 0; wrong < 2; wrong++) {
    Fixture fixture = {0};
    fixture.wrong_id = wrong;
    G680USBConnection* c = g680_usb_fixture(&fixture, input, output);
    ipp_t* response = g680_usb_query_attributes(c, attributes, 2);
    assert(fixture.requests == 1);
    if (wrong) {
      assert(!response);
    } else {
      assert(response && ippGetStatusCode(response) == IPP_STATUS_OK);
      assert(ippGetInteger(ippFindAttribute(response, "printer-state", IPP_TAG_ENUM), 0) == 3);
      assert(ippGetInteger(ippFindAttribute(response, "marker-levels", IPP_TAG_INTEGER), 0) == 90);
    }
    ippDelete(response);
    g680_usb_close(c);
  }
  puts(
      "PASS: actual IPP Get-Printer-Attributes over fragmented USB HTTP, "
      "printer/supply attributes and response request-ID validation");
}
