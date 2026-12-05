#include "printer-attributes.h"

#include <cups/cups.h>
#include <string.h>
#include <sys/socket.h>

#include "usb/usb-ipp.h"

/* Where a network printer's IPP service is reached. */
typedef struct {
  char scheme[32];
  char host[1024];
  char resource[2048];
  int port;
} G600IPPEndpoint;

/* Connects through CUPS to a Bonjour or IPP-over-USB device and records the endpoint it reached.
 * Returns NULL when the device is unreachable, or when an ippusb service is not local. */
static inline http_t* g600_connect_service(const char* uri, int ipp_usb, G600IPPEndpoint* endpoint) {
  cups_dest_t dest = {0};
  dest.name = "G600SupplyMonitor";
  dest.num_options = cupsAddOption("device-uri", uri, 0, &dest.options);
  http_t* http = cupsConnectDest(&dest, CUPS_DEST_FLAGS_DEVICE, 3000, NULL, endpoint->resource,
                                 sizeof(endpoint->resource), NULL, NULL);
  cupsFreeOptions(dest.num_options, dest.options);
  if (!http) {
    return NULL;
  }
  if (ipp_usb && !httpAddrLocalhost(httpGetAddress(http))) {
    httpClose(http);
    return NULL;
  }
  httpGetHostname(http, endpoint->host, sizeof(endpoint->host));
  endpoint->port = httpAddrPort(httpGetAddress(http));
  strcpy(endpoint->scheme, httpIsEncrypted(http) ? "ipps" : "ipp");
  return http;
}

/* Works out the IPP endpoint of a network device URI. `*http` receives the connection that a
 * Bonjour or IPP-over-USB lookup opened, if any. Returns 0 for an unsupported or unreachable device. */
static inline int g600_ipp_endpoint(const char* uri, G600IPPEndpoint* endpoint, http_t** http) {
  char user[256];
  *http = NULL;
  http_uri_status_t status = httpSeparateURI(HTTP_URI_CODING_ALL, uri, endpoint->scheme, sizeof(endpoint->scheme), user,
                                             sizeof(user), endpoint->host, sizeof(endpoint->host), &endpoint->port,
                                             endpoint->resource, sizeof(endpoint->resource));
  /* libcups may return a warning for the macOS ippusb scheme. */
  if ((status != HTTP_URI_STATUS_OK && status != HTTP_URI_STATUS_UNKNOWN_SCHEME) || !*endpoint->host || *user) {
    return 0;
  }
  int ipp_usb = !strcmp(endpoint->scheme, "ippusb");
  if (ipp_usb || !strcmp(endpoint->scheme, "dnssd")) {
    *http = g600_connect_service(uri, ipp_usb, endpoint);
    return *http != NULL;
  }
  if (!strcmp(endpoint->scheme, "socket")) {
    /* G600's observed and Bonjour-advertised IPP endpoint. RAW port/query
     * options belong to the socket transport, never to this HTTP request. */
    strcpy(endpoint->scheme, "ipp");
    endpoint->port = 631;
    strcpy(endpoint->resource, "/ipp/print");
    return 1;
  }
  return !strcmp(endpoint->scheme, "ipp") || !strcmp(endpoint->scheme, "ipps");
}

static int g600_valid_endpoint(const G600IPPEndpoint* endpoint) {
  return endpoint->port >= 1 && endpoint->port <= 65535 && endpoint->resource[0] == '/' &&
         !strchr(endpoint->resource, '?') && !strchr(endpoint->resource, '#');
}

/* Sends Get-Printer-Attributes on `http` and closes it. */
static inline ipp_t* g600_request_attributes(http_t* http, const char* printer_uri, const char* resource,
                                             const char* const* attributes, int count) {
  httpSetTimeout(http, 3.0, NULL, NULL);
  ipp_t* request = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES);
  ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", NULL, printer_uri);
  ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes", count, NULL, attributes);
  ipp_t* response = cupsDoRequest(http, request, resource);
  httpClose(http);
  return response;
}

ipp_t* g600_printer_attributes(const char* uri, const char* const* attributes, int count) {
  if (!uri || !attributes || count < 1 || count > 64) {
    return NULL;
  }
  if (!strncmp(uri, "usb://", 6)) {
    return g680_usb_attributes(uri, attributes, count);
  }
  G600IPPEndpoint endpoint;
  http_t* http;
  if (!g600_ipp_endpoint(uri, &endpoint, &http)) {
    return NULL;
  }
  char printer_uri[4096];
  if (!g600_valid_endpoint(&endpoint) ||
      httpAssembleURI(HTTP_URI_CODING_ALL, printer_uri, sizeof(printer_uri), endpoint.scheme, NULL, endpoint.host,
                      endpoint.port, endpoint.resource) != HTTP_URI_STATUS_OK) {
    if (http) {
      httpClose(http);
    }
    return NULL;
  }
  if (!http) {
    http_encryption_t encryption =
        !strcmp(endpoint.scheme, "ipps") ? HTTP_ENCRYPTION_ALWAYS : HTTP_ENCRYPTION_IF_REQUESTED;
    http = httpConnect2(endpoint.host, endpoint.port, NULL, AF_UNSPEC, encryption, 1, 3000, NULL);
  }
  if (!http) {
    return NULL;
  }
  return g600_request_attributes(http, printer_uri, endpoint.resource, attributes, count);
}
