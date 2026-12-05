#ifndef G680_USB_IPP_H
#define G680_USB_IPP_H
#include <cups/ipp.h>

#include "usb-transport.h"
/* Read-only status/media query through an IPP-over-USB interface. */
ipp_t* g680_usb_attributes(const char* uri, const char* const* names, int count);
/* Same query on a caller-owned connection; also used by the bulk-I/O fixture.
 */
ipp_t* g680_usb_query_attributes(G680USBConnection* connection, const char* const* names, int count);
#endif
