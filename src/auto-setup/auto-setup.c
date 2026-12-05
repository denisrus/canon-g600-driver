/* macOS APAutoSetupTool: device-uri, input-ppd -> configured PPD on stdout.
 * Read-only device queries; no queue administration, printing or daemon. */

#include "auto-setup.h"

#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "transport/printer-attributes.h"

#define QUERY_TIMEOUT_SECONDS 10

/* Asks the printer for its attributes, waiting out a first-run Local Network consent prompt. */
static ipp_t* query_printer(const char* uri, int system_ipp, int ipp_usb) {
  const char* attributes[] = {"printer-make-and-model", "printer-device-id",  "printer-uuid",
                              "media-default",          "media-type-default", "media-col-default"};
  for (;;) {
    errno = 0;
    ipp_t* response = g600_printer_attributes(uri, attributes, 6);
    /* A new app's Local Network consent can arrive just after the first
     * connection was denied. Keep the existing ten-second overall bound
     * while giving that consent time to take effect. Never retry an IPP
     * error response or send any operation other than the same read. */
    if (response || !system_ipp || ipp_usb || (errno != EHOSTUNREACH && errno != ENETUNREACH)) {
      return response;
    }
    usleep(250000);
  }
}

/* Writes the PPD that keeps the native defaults when the printer cannot be reached. */
static int emit_unavailable_printer(ppd_file_t* ppd, const char* uri, int system_ipp, int ipp_usb) {
  fputs("WARNING: Printer unavailable; retaining the native G600 defaults.\n", stderr);
  // The local proxy may be absent while adding an offline USB printer.
  // Preserve defaults and keep polling enabled for when it reconnects.
  if (ipp_usb) {
    return g600_write_configured_ppd(ppd, (G600DeviceConfiguration){.uri = uri, .system_ipp = system_ipp});
  }
  return g600_write_original_ppd() || fflush(stdout) ? 1 : 0;
}

/* Queries the printer and writes the PPD configured for it. Returns the exit status. */
static int configure_for_printer(ppd_file_t* ppd, const char* uri, int system_ipp) {
  int ipp_usb = !strncmp(uri, "ippusb://", 9);
  signal(SIGALRM, g600_fallback_timeout);
  alarm(QUERY_TIMEOUT_SECONDS);
  ipp_t* response = query_printer(uri, system_ipp, ipp_usb);
  alarm(0);
  if (!response || ippGetStatusCode(response) > IPP_STATUS_OK_EVENTS_COMPLETE) {
    if (response) {
      ippDelete(response);
    }
    return emit_unavailable_printer(ppd, uri, system_ipp, ipp_usb);
  }
  G600PrinterIdentity identity;
  int result = 1;
  if (!g600_identify_printer(response, uri, &identity)) {
    fputs("ERROR: This device does not identify as a Canon G600-family printer.\n", stderr);
  } else {
    result =
        g600_write_configured_ppd(ppd, (G600DeviceConfiguration){.uri = uri,
                                                                 .system_ipp = system_ipp,
                                                                 .model = identity.label,
                                                                 .serial = identity.serial,
                                                                 .uuid = g600_text_attribute(response, "printer-uuid"),
                                                                 .paper = g600_paper_default(response),
                                                                 .media = g600_media_default(response)});
  }
  ippDelete(response);
  return result;
}

int g600_auto_setup(int argc, char** argv) {
  if (argc == 2 && !strcmp(argv[1], "--help")) {
    puts(
        "Usage: g680-autosetup device-uri input.ppd\nWrites a "
        "device-configured PPD to stdout. Device queries are read-only.");
    return 0;
  }

  if (argc != 3) {
    fputs("Usage: g680-autosetup device-uri input.ppd\n", stderr);
    return 1;
  }

  const char* uri = argv[1];
  int system_ipp;
  if (!g600_valid_device_uri(uri, &system_ipp)) {
    fputs("ERROR: Unsupported or invalid auto-setup device address.\n", stderr);
    return 1;
  }
  if (g600_load_source_ppd(argv[2])) {
    return 1;
  }
  ppd_file_t* ppd = ppdOpenFile(argv[2]);
  int result = 1;
  if (g600_is_native_ppd(ppd)) {
    result = configure_for_printer(ppd, uri, system_ipp);
  } else {
    fputs("ERROR: Auto-setup requires this driver's G600 PPD.\n", stderr);
  }
  if (ppd) {
    ppdClose(ppd);
  }
  g600_release_source_ppd();
  return result;
}
