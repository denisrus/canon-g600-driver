/* Drive the real auto-setup entry point with a read-only USB IPP fixture.
 * URI validation still uses production code; no device is enumerated/opened. */
#include <stdio.h>

#include "auto-setup/auto-setup.h"
#include "transport/usb/usb-ipp.h"

/* Replaces the USB transport query: this test links no device access. */
ipp_t* g680_usb_attributes(const char* uri, const char* const* attributes, int count) {
  (void)uri;
  (void)attributes;
  if (count != 6) {
    return NULL;
  }
  fputs("DEBUG: Fixture read-only USB attributes.\n", stderr);
  ipp_t* response = ippNew();
  ippSetStatusCode(response, IPP_STATUS_OK);
  ippAddString(response, IPP_TAG_PRINTER, IPP_TAG_TEXT, "printer-make-and-model", NULL, "Canon G680 series");
  ippAddString(response, IPP_TAG_PRINTER, IPP_TAG_TEXT, "printer-device-id", NULL,
               "MFG:Canon;MDL:G680 series;SN:Fixture123;");
  ippAddString(response, IPP_TAG_PRINTER, IPP_TAG_KEYWORD, "media-default", NULL, "na_letter_8.5x11in");
  return response;
}
int main(int argc, char** argv) { return g600_auto_setup(argc, argv); }
