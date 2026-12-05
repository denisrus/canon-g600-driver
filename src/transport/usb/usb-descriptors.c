/* Finding the IPP-over-USB alternate setting in a raw configuration descriptor. */

#include <IOKit/usb/IOUSBLib.h>

#include "usb-transport.h"

int g680_usb_ipp_alternate(const unsigned char* data, size_t length, unsigned interface_number,
                           unsigned char* alternate) {
  if (!data || !alternate || length < 9 || data[0] != 9 || data[1] != kUSBConfDesc) {
    return 0;
  }
  size_t total = data[2] | ((size_t)data[3] << 8);
  if (total < 9 || total > length) {
    return 0;
  }
  int found = 0;
  unsigned char selected = 0;
  for (size_t offset = 9; offset < total;) {
    if (total - offset < 2 || data[offset] < 2 || data[offset] > total - offset) {
      return 0;
    }
    const unsigned char* d = data + offset;
    if (d[1] == kUSBInterfaceDesc) {
      if (d[0] < 9) {
        return 0;
      }
      // Interface descriptor: number, alternate, endpoint count, then class 7 (printer),
      // subclass 1 and protocol 4 (IPP over USB).
      int isIPP = d[2] == interface_number && d[4] >= 2 && d[5] == 7 && d[6] == 1 && d[7] == 4;
      if (isIPP && !found) {
        found = 1;
        selected = d[3];
      }
    }
    offset += d[0];
  }
  if (found) {
    *alternate = selected;
  }
  return found;
}
