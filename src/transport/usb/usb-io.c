/* Bulk transfers with a per-transaction deadline, and the CHMP session token. */

#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "usb-connection.h"

/* Longest single transfer, and the per-transaction budget when no deadline is set. */
#define TRANSFER_TIMEOUT_MS 3000

#define DEFAULT_TIMEOUT_MS 5000

static uint64_t monotonic_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000;
}

void g680_usb_timeout(G680USBConnection* connection, unsigned milliseconds) {
  if (connection) {
    connection->deadline_ms = monotonic_ms() + milliseconds;
  }
}

/* Milliseconds left before the transaction deadline, capped at the default timeout. */
static unsigned remaining_ms(const G680USBConnection* connection) {
  if (!connection->deadline_ms) {
    return DEFAULT_TIMEOUT_MS;
  }
  uint64_t now = monotonic_ms();
  if (now >= connection->deadline_ms) {
    return 0;
  }
  uint64_t left = connection->deadline_ms - now;
  return left > DEFAULT_TIMEOUT_MS ? DEFAULT_TIMEOUT_MS : (unsigned)left;
}

/* The no-data timeout of a single bulk transfer. */
static unsigned transfer_timeout(unsigned remaining) {
  return remaining < TRANSFER_TIMEOUT_MS ? remaining : TRANSFER_TIMEOUT_MS;
}

int g680_usb_write(G680USBConnection* connection, const void* data, size_t length) {
  if (!connection || (!data && length) || !remaining_ms(connection)) {
    return 0;
  }
#ifdef G680_USB_TEST
  if (connection->fixture_write) {
    return connection->fixture_write(connection->fixture, data, length);
  }
#endif
  while (length) {
    unsigned timeout = remaining_ms(connection);
    if (!timeout) {
      return 0;
    }
    UInt32 count = length > USB_BUFFER ? USB_BUFFER : (UInt32)length;
    if ((*connection->interface)
            ->WritePipeTO(connection->interface, connection->output, (void*)data, count, transfer_timeout(timeout),
                          timeout) != kIOReturnSuccess) {
      return 0;
    }
    data = (const char*)data + count;
    length -= count;
  }
  return 1;
}

/* Performs one bulk-in transfer into the packet buffer. On success `*count` holds the bytes received. */
static int read_transfer(G680USBConnection* connection, UInt32* count, unsigned timeout) {
#ifdef G680_USB_TEST
  if (connection->fixture_read) {
    ssize_t n = connection->fixture_read(connection->fixture, connection->buffer, *count);
    *count = n > 0 ? (UInt32)n : 0;
    return n > 0;
  }
#endif
  return (*connection->interface)
             ->ReadPipeTO(connection->interface, connection->input, connection->buffer, count,
                          transfer_timeout(timeout), timeout) == kIOReturnSuccess;
}

ssize_t g680_usb_read(G680USBConnection* connection, void* data, size_t length) {
  if (!connection || !data) {
    return -1;
  }
  unsigned timeout = remaining_ms(connection);
  if (!timeout) {
    return -1;
  }
  if (!length) {
    return 0;
  }
  if (connection->position == connection->available) {
    UInt32 count = USB_BUFFER;
    if (!read_transfer(connection, &count, timeout) || !count) {
      return -1;
    }
    connection->available = count;
    connection->position = 0;
  }
  size_t n = connection->available - connection->position;
  if (n > length) {
    n = length;
  }
  memcpy(data, connection->buffer + connection->position, n);
  connection->position += n;
  return (ssize_t)n;
}

const char* g680_usb_session(G680USBConnection* connection) { return connection ? connection->session : ""; }

int g680_usb_set_session(G680USBConnection* connection, const char* session) {
  if (!connection || !session || strlen(session) >= sizeof(connection->session)) {
    return 0;
  }
  for (const unsigned char* p = (const unsigned char*)session; *p; p++) {
    if (*p < 32 || *p > 126) {
      return 0;
    }
  }
  strcpy(connection->session, session);
  return 1;
}

#ifdef G680_USB_TEST
G680USBConnection* g680_usb_fixture(void* context, ssize_t (*read)(void*, void*, size_t),
                                    int (*write)(void*, const void*, size_t)) {
  G680USBConnection* connection = calloc(1, sizeof(*connection));
  if (connection) {
    connection->fixture = context;
    connection->fixture_read = read;
    connection->fixture_write = write;
  }
  return connection;
}
#endif
