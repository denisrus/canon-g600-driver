/* Private to the USB transport: the connection that usb-device.c opens and usb-io.c
 * reads and writes. Callers use the opaque type in usb-transport.h. */

#ifndef G680_USB_CONNECTION_H
#define G680_USB_CONNECTION_H

#include <IOKit/usb/IOUSBLib.h>
#include <stddef.h>
#include <stdint.h>

#include "usb-transport.h"

#define USB_BUFFER 32768

struct G680USBConnection {
  IOUSBInterfaceInterface942** interface;
  UInt8 input, output;
  UInt8 original_alternate, selected_alternate;
  unsigned char buffer[USB_BUFFER];
  size_t available, position;
  char session[256];
  uint64_t deadline_ms;
#ifdef G680_USB_TEST
  void* fixture;
  ssize_t (*fixture_read)(void*, void*, size_t);
  int (*fixture_write)(void*, const void*, size_t);
#endif
};

#endif
