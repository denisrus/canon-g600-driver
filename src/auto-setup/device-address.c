/* Validating the device URI that macOS passes to the auto-setup tool. */

#include <cups/cups.h>
#include <string.h>
#include <strings.h>

#include "auto-setup.h"
#include "transport/usb/usb-transport.h"

static int is_printable_uri(const char* uri) {
  if (strlen(uri) > 4000 || strchr(uri, '#')) {
    return 0;
  }
  for (const unsigned char* p = (const unsigned char*)uri; *p; p++) {
    if (*p < 33 || *p > 126) {
      return 0;
    }
  }
  return 1;
}

/* An ippusb queue URI can only identify the advertised USB service. Accept the Canon G600
 * family names. */
static int is_g600_ipp_usb_service(const char* host) {
  return !strncasecmp(host, "Canon ", 6) && g600_model_in(host) &&
         (strstr(host, "._ipp._tcp.") || strstr(host, "._ipps._tcp."));
}

int g600_valid_device_uri(const char* uri, int* system_ipp) {
  int ipp_usb = !strncmp(uri, "ippusb://", 9);
  *system_ipp = ipp_usb || !strncmp(uri, "ipp://", 6) || !strncmp(uri, "ipps://", 7) || !strncmp(uri, "dnssd://", 8);
  if (!strncmp(uri, "usb://", 6)) {
    G680USBAddress address;
    return g680_usb_address(uri, &address);
  }
  if (!is_printable_uri(uri)) {
    return 0;
  }
  char scheme[32], user[256], host[1024], resource[2048];
  int port;
  http_uri_status_t status = httpSeparateURI(HTTP_URI_CODING_ALL, uri, scheme, sizeof(scheme), user, sizeof(user), host,
                                             sizeof(host), &port, resource, sizeof(resource));
  if ((status != HTTP_URI_STATUS_OK && status != HTTP_URI_STATUS_UNKNOWN_SCHEME) || *user || !*host) {
    return 0;
  }
  if (ipp_usb) {
    return is_g600_ipp_usb_service(host);
  }
  int known_scheme =
      !strcmp(scheme, "ipp") || !strcmp(scheme, "ipps") || !strcmp(scheme, "dnssd") || !strcmp(scheme, "socket");
  return known_scheme && ((port > 0 && port <= 65535) || !strcmp(scheme, "dnssd"));
}
