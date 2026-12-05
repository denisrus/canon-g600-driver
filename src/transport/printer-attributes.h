/* Read-only IPP Get-Printer-Attributes for printer auto-configuration, over the
 * network, macOS IPP-over-USB services or the native USB transport. */

#ifndef G680_PRINTER_ATTRIBUTES_H
#define G680_PRINTER_ATTRIBUTES_H

#include <cups/ipp.h>

/* Requests `attributes` from the printer at `uri` (usb://, ipp(s)://, dnssd://, ippusb://
 * or socket://). Returns NULL when the device is unsupported or unreachable. */
ipp_t* g600_printer_attributes(const char* uri, const char* const* attributes, int count);

#endif
