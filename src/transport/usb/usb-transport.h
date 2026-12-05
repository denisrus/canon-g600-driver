/* Native USB control transport. Printing uses Apple's CUPS USB backend.
 * No Canon plugin or Windows runtime is required. */
#ifndef G680_USB_TRANSPORT_H
#define G680_USB_TRANSPORT_H
#include <stddef.h>
#include <sys/types.h>
typedef struct G680USBConnection G680USBConnection;
typedef struct {
  char serial[256];
  unsigned location;
} G680USBAddress;
int g680_usb_address(const char* uri, G680USBAddress* address);
/* Select an advertised printer-class IPP alternate from a configuration. */
int g680_usb_ipp_alternate(const unsigned char* data, size_t length, unsigned interface_number,
                           unsigned char* alternate);
G680USBConnection* g680_usb_open(const char* uri, char* error, size_t capacity);
void g680_usb_close(G680USBConnection* connection);
/* Total HTTP transaction deadline, independent of per-transfer timeouts. */
void g680_usb_timeout(G680USBConnection* connection, unsigned milliseconds);
int g680_usb_write(G680USBConnection* connection, const void* data, size_t length);
ssize_t g680_usb_read(G680USBConnection* connection, void* data, size_t length);
const char* g680_usb_session(G680USBConnection* connection);
int g680_usb_set_session(G680USBConnection* connection, const char* session);
/* HTTP response storage belongs to the caller and is released with free(). */
int g680_usb_http(G680USBConnection* connection, const char* method, const char* path, const char* type,
                  const void* body, size_t length, void** response, size_t* response_length, char* error,
                  size_t capacity);
#ifdef G680_USB_TEST
G680USBConnection* g680_usb_fixture(void* context, ssize_t (*read)(void*, void*, size_t),
                                    int (*write)(void*, const void*, size_t));
#endif
#endif
