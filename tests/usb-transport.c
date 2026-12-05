/* Executes the production USB packet buffering/HTTP framing against fake
 * bulk transfers. No USB interface is opened and no printer is contacted. */
#include "transport/usb/usb-transport.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct {
  const char* input;
  size_t length, position, fragment;
  char output[65536];
  size_t written;
} Fixture;
static ssize_t input(void* context, void* data, size_t size) {
  Fixture* f = context;
  if (f->position == f->length) {
    return -1;
  }
  size_t n = f->length - f->position;
  if (n > size) {
    n = size;
  }
  if (n > f->fragment) {
    n = f->fragment;
  }
  memcpy(data, f->input + f->position, n);
  f->position += n;
  return (ssize_t)n;
}
static int output(void* context, const void* data, size_t size) {
  Fixture* f = context;
  assert(f->written + size < sizeof(f->output));
  if (size) {
    memcpy(f->output + f->written, data, size);
  }
  f->written += size;
  f->output[f->written] = 0;
  return 1;
}
static G680USBConnection* connection(Fixture* f, const char* response, size_t fragment) {
  memset(f, 0, sizeof(*f));
  f->input = response;
  f->length = strlen(response);
  f->fragment = fragment;
  return g680_usb_fixture(f, input, output);
}
int main(void) {
  /* Descriptor captured from the real G600, firmware 4.021: IPP is an
   * alternate of vendor interfaces 2/3, separate from raw printer 1. */
  const unsigned char configuration[] = {
#include "fixtures/g600-usb-configuration.inc"
  };
  unsigned char alternate = 255;
  for (unsigned interface = 0; interface < 6; interface++) {
    int found = g680_usb_ipp_alternate(configuration, sizeof(configuration), interface, &alternate);
    assert(found == (interface == 2 || interface == 3));
    if (found) {
      assert(alternate == 1);
    }
  }
  unsigned char damaged[sizeof(configuration)];
  memcpy(damaged, configuration, sizeof(damaged));
  assert(!g680_usb_ipp_alternate(configuration, sizeof(configuration) - 1, 2, &alternate));
  damaged[9] = 0;
  assert(!g680_usb_ipp_alternate(damaged, sizeof(damaged), 2, &alternate));
  memcpy(damaged, configuration, sizeof(damaged));
  damaged[0x55 + 5] = 255;
  assert(!g680_usb_ipp_alternate(damaged, sizeof(damaged), 2, &alternate));
  assert(g680_usb_ipp_alternate(damaged, sizeof(damaged), 3, &alternate));
  puts(
      "PASS: real G600 descriptors select IPP alternate 1 on interfaces 2/3 "
      "only; truncated/malformed/foreign-class alternates rejected");
  G680USBAddress address;
  const char* models[] = {"G600", "G610", "G620", "G640", "G650", "G660", "G670", "G680", "G690", "G695"};
  for (size_t i = 0; i < sizeof(models) / sizeof(*models); i++) {
    char uri[128];
    snprintf(uri, sizeof(uri), "usb://Canon/%s?serial=ABC123", models[i]);
    assert(g680_usb_address(uri, &address) && !strcmp(address.serial, "ABC123"));
    snprintf(uri, sizeof(uri), "usb://Canon/%s%%20series?location=0x14100000", models[i]);
    assert(g680_usb_address(uri, &address) && address.location == 0x14100000);
  }
  assert(g680_usb_address("usb://Canon/G680?serial=a%26b%3Dc&interface=1", &address) &&
         !strcmp(address.serial, "a&b=c"));
  const char* invalid[] = {"socket://Canon/G600%20series",
                           "g680usb://Canon/G600%20series?serial=ABC123",
                           "usb://Other/G600%20series",
                           "usb://Canon/PRO-200S%20series",
                           "usb://Canon/G6000",
                           "usb://Canon/G630",
                           "usb://Canon/G6500%20series",
                           "usb://Canon/G600%20series?serial=",
                           "usb://Canon/G600%20series?serial=a&serial=b",
                           "usb://Canon/G600%20series?serial=%00",
                           "usb://Canon/G600%20series?serial=%0a",
                           "usb://Canon/G600%20series?serial=%zz",
                           "usb://user@Canon/G600%20series",
                           "usb://Canon/G600%20series?location=0",
                           "usb://Canon/G600%20series?location=99999999999999",
                           "usb://Canon/G600%20series#fragment"};
  for (size_t i = 0; i < sizeof(invalid) / sizeof(*invalid); i++) {
    assert(!g680_usb_address(invalid[i], &address));
  }
  puts(
      "PASS: USB identity parsing, escaped serials, location selection and "
      "foreign/ambiguous/malformed URI rejection");
  for (size_t fragment = 1; fragment <= 32768; fragment *= 8) {
    Fixture f;
    G680USBConnection* c = connection(&f,
                                      "HTTP/1.1 200 OK\r\nX-CHMP-Session: session-1\r\n\r\n"
                                      "HTTP/1.1 200 OK\r\nTransfer-Encoding: "
                                      "chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n",
                                      fragment);
    void* body = NULL;
    size_t length = 0;
    char error[512];
    assert(g680_usb_http(c, "POST", "/canon/ij/command2/port1", "application/octet-stream", "<cmd/>", 6, &body, &length,
                         error, sizeof(error)));
    assert(length == 0);
    free(body);
    assert(g680_usb_http(c, "GET", "/canon/ij/command2/port1", "application/octet-stream", NULL, 0, &body, &length,
                         error, sizeof(error)));
    assert(length == 5 && !memcmp(body, "abcde", 5));
    free(body);
    assert(strstr(f.output, "X-CHMP-Version: 1.3.0") && strstr(f.output, "X-CHMP-Session: session-1"));
    g680_usb_close(c);
  }
  const char* responses[] = {"HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nabc",
                             "HTTP/1.0 200 OK\r\nContent-Length: 0\r\n\r\n",
                             "HTTP/1.1 409 Busy\r\n\r\n",
                             "HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nab",
                             "HTTP/1.1 200 OK\r\nContent-Length: 2097153\r\n\r\n",
                             "HTTP/1.1 200 OK\r\nContent-Length: 1\r\nContent-Length: 1\r\n\r\na",
                             "HTTP/1.1 200 OK\r\nContent-Length: 1\r\nTransfer-Encoding: "
                             "chunked\r\n\r\na",
                             "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\naXX0\r\n\r\n",
                             "HTTP/1.1 200 OK\r\n\r\n",
                             "HTTP/1.1 200 OK\nContent-Length: 0\n\n"};
  for (size_t i = 0; i < sizeof(responses) / sizeof(*responses); i++) {
    Fixture f;
    G680USBConnection* c = connection(&f, responses[i], 7);
    void* body = NULL;
    size_t length = 0;
    char error[512];
    int ok = g680_usb_http(c, "POST", "/ipp/print", "application/ipp", "test", 4, &body, &length, error, sizeof(error));
    assert(ok == (i < 2));
    if (!ok) {
      assert(!body && length == 0 && *error);
    }
    free(body);
    g680_usb_close(c);
  }
  puts(
      "PASS: fragmented USB responses, read buffering, CHMP POST/GET session "
      "propagation, chunked/length framing and malformed/truncated responses");
}
