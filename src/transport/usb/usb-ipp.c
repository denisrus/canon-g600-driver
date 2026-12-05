#include "usb-ipp.h"

#include <stdlib.h>
#include <string.h>

#include "usb-transport.h"
typedef struct {
  unsigned char* data;
  size_t size, position;
} Buffer;

static ssize_t encode(void* context, ipp_uchar_t* bytes, size_t count) {
  Buffer* b = context;
  if (count > b->size - b->position) {
    return -1;
  }
  memcpy(b->data + b->position, bytes, count);
  b->position += count;
  return (ssize_t)count;
}

static ssize_t decode(void* context, ipp_uchar_t* bytes, size_t count) {
  Buffer* b = context;
  if (count > b->size - b->position) {
    count = b->size - b->position;
  }
  if (!count) {
    return 0;
  }
  memcpy(bytes, b->data + b->position, count);
  b->position += count;
  return (ssize_t)count;
}

ipp_t* g680_usb_attributes(const char* uri, const char* const* names, int count) {
  char error[512];
  G680USBConnection* connection = g680_usb_open(uri, error, sizeof(error));
  if (!connection) {
    return NULL;
  }
  ipp_t* response = g680_usb_query_attributes(connection, names, count);
  g680_usb_close(connection);
  return response;
}

ipp_t* g680_usb_query_attributes(G680USBConnection* connection, const char* const* names, int count) {
  if (!connection || !names || count < 1 || count > 64) {
    return NULL;
  }

  char error[512];
  ipp_t *request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES), *response = NULL;
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", NULL, "ipp://localhost/ipp/print");
  ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes", count, NULL, names);
  size_t size = ippLength(request);
  Buffer buffer = {malloc(size), size, 0};
  void* data = NULL;
  size_t length = 0;
  if (buffer.data && ippWriteIO(&buffer, encode, 1, NULL, request) == IPP_STATE_DATA &&
      g680_usb_http(connection, "POST", "/ipp/print", "application/ipp", buffer.data, buffer.position, &data, &length,
                    error, sizeof(error))) {
    Buffer input = {data, length, 0};
    response = ippNew();
    if (ippReadIO(&input, decode, 1, NULL, response) != IPP_STATE_DATA ||
        ippGetRequestId(response) != ippGetRequestId(request) || input.position != length) {
      ippDelete(response);
      response = NULL;
    }
  }
  free(data);
  free(buffer.data);
  ippDelete(request);
  return response;
}
