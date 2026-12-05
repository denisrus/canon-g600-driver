#ifndef G680_UTILITY_BRIDGING_H
#define G680_UTILITY_BRIDGING_H
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#include <cups/cups.h>

#include "../transport/usb/usb-ipp.h"
#include "../transport/usb/usb-transport.h"
// Preserve the queue-default API used by the existing utility.
static inline int g680_cups_get_dests(cups_dest_t** d) { return cupsGetDests(d); }
static inline cups_dest_t* g680_cups_get_dest(const char* name, int count, cups_dest_t* d) {
  return cupsGetDest(name, NULL, count, d);
}
static inline int g680_cups_set_dests(int count, cups_dest_t* d) { return cupsSetDests2(CUPS_HTTP_DEFAULT, count, d); }

// Resolve the device behind a Bonjour queue, never the local CUPS scheduler.
// DEVICE avoids creating a queue; this only opens/closes the IPP connection.
static inline int g680_cups_device_host(const char* uri, char* host, int capacity) {
  cups_dest_t dest = {0};
  dest.name = "G600Utility";
  dest.num_options = cupsAddOption("device-uri", uri, 0, &dest.options);
  char resource[2048];
  http_t* http = cupsConnectDest(&dest, CUPS_DEST_FLAGS_DEVICE, 2500, NULL, resource, sizeof(resource), NULL, NULL);
  int found = 0;
  if (http) {
    // A local IPP-over-USB proxy is not a Wi-Fi control endpoint.
    if (!httpAddrLocalhost(httpGetAddress(http))) {
      httpGetHostname(http, host, capacity);
      found = host[0] != 0;
    }
    httpClose(http);
  }
  cupsFreeOptions(dest.num_options, dest.options);
  return found;
}

#pragma clang diagnostic pop

#endif
