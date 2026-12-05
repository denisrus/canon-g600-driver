#include "job-delivery.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <string.h>
#include <unistd.h>

#include "filter-support.h"

static int is_ipp_backend(const char* uri) {
  return uri && (!strncmp(uri, "dnssd://", 8) || !strncmp(uri, "ipp://", 6) || !strncmp(uri, "ipps://", 7));
}

/* Writes `count` bytes to the non-blocking output pipe, polling USB status while the pipe is full.
 * Returns 0 when the IPP backend closed the pipe, which ends delivery without an error. */
static int write_to_backend(const unsigned char* data, size_t count, G680USBStatus* status, int ippBackend) {
  for (size_t offset = 0; offset < count && !g680_cancelled;) {
    ssize_t n = write(STDOUT_FILENO, data + offset, count - offset);
    if (n > 0) {
      offset += (size_t)n;
      continue;
    }
    if (n < 0 && errno == EPIPE && ippBackend) {
      // The IPP backend can close the pipe after a printer-side cancel.
      // CUPS uses the backend's exit status for the transport outcome.
      fputs("DEBUG: IPP backend closed the print data pipe.\n", stderr);
      return 0;
    }
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      g680_usb_status_poll(status, 0);
      struct pollfd ready = {.fd = STDOUT_FILENO, .events = POLLOUT};
      if (poll(&ready, 1, 100) < 0 && errno != EINTR) {
        g680_fail("output pipe failed");
      }
      continue;
    }
    if (n == 0 || errno != EINTR) {
      g680_fail("output pipe failed");
    }
  }
  return 1;
}

void g680_deliver_job(FILE* spool, size_t remaining, G680USBStatus* status, const char* uri) {
  const int ippBackend = is_ipp_backend(uri);
  int flags = fcntl(STDOUT_FILENO, F_GETFL);
  if (flags < 0 || fcntl(STDOUT_FILENO, F_SETFL, flags | O_NONBLOCK) < 0) {
    g680_fail("cannot configure output pipe");
  }
  unsigned char buffer[65536];
  int backendOpen = 1;
  while (remaining && !g680_cancelled && backendOpen) {
    g680_usb_status_poll(status, 0);
    size_t count = remaining < sizeof(buffer) ? remaining : sizeof(buffer);
    if (fread(buffer, 1, count, spool) != count) {
      g680_fail("cannot read complete job");
    }
    backendOpen = write_to_backend(buffer, count, status, ippBackend);
    remaining -= count;
  }
  fcntl(STDOUT_FILENO, F_SETFL, flags);
  g680_fail_if_cancelled();
}
