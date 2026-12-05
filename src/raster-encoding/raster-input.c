#include "raster-input.h"

#include <errno.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "filter-support.h"

ssize_t g680_read_input(int fd, void* buffer, size_t length) {
  struct pollfd ready = {.fd = fd, .events = POLLIN};
  while (!g680_cancelled) {
    int status = poll(&ready, 1, 100);
    if (!status || (status < 0 && errno == EINTR)) {
      continue;
    }
    if (status < 0 || g680_cancelled) {
      break;
    }
    ssize_t count = read(fd, buffer, length);
    if (count >= 0 || errno != EINTR) {
      return count;
    }
  }
  if (g680_cancelled) {
    errno = EINTR;
  }
  return -1;
}

ssize_t g680_raster_read(void* context, unsigned char* buffer, size_t length) {
  G680RasterInput* input = context;
  if (input->position >= 4) {
    return g680_read_input(input->fd, buffer, length);
  }
  size_t count = 4 - input->position;
  if (count > length) {
    count = length;
  }
  memcpy(buffer, input->prefix + input->position, count);
  input->position += (unsigned)count;
  return (ssize_t)count;
}

void g680_input_prefix(int fd, unsigned char prefix[4]) {
  unsigned done = 0;
  while (done < 4) {
    ssize_t count = g680_read_input(fd, prefix + done, 4 - done);
    if (count <= 0 || g680_cancelled) {
      g680_fail("truncated or cancelled input");
    }
    done += (unsigned)count;
  }
}

/* Validates the page header and returns its colour component count: 3 for RGB, 1 for gray. */
static unsigned raster_components(const cups_page_header2_t* h) {
  if (!h->cupsWidth || !h->cupsHeight || h->cupsWidth > G680_MAX_PAGE_WIDTH || h->cupsHeight > G680_MAX_PAGE_HEIGHT ||
      h->HWResolution[0] != 600 || h->HWResolution[1] != 600 ||
      (h->cupsBitsPerColor != 8 && h->cupsBitsPerColor != 16) || h->cupsColorOrder != CUPS_ORDER_CHUNKED ||
      h->cupsBytesPerLine > 32 * 1024 * 1024) {
    g680_fail("unsupported raster geometry or depth");
  }
  int rgb = h->cupsColorSpace == CUPS_CSPACE_RGB || h->cupsColorSpace == CUPS_CSPACE_SRGB;
  int gray = h->cupsColorSpace == CUPS_CSPACE_W || h->cupsColorSpace == CUPS_CSPACE_SW;
  unsigned components = rgb ? 3 : gray ? 1 : 0;
  unsigned bytes = h->cupsBitsPerColor / 8;
  if (!components || h->cupsBitsPerPixel != components * h->cupsBitsPerColor ||
      (h->cupsNumColors && h->cupsNumColors != components) || h->cupsBytesPerLine < h->cupsWidth * components * bytes) {
    g680_fail("unsupported raster colour space");
  }
  return components;
}

/* Widens one decoded row to interleaved RGB16. libcups already normalizes 16-bit samples to
 * native byte order. */
static void expand_row(const unsigned char* row, unsigned width, unsigned components, unsigned bytesPerSample,
                       uint16_t* dst) {
  if (components == 3 && bytesPerSample == 2) {
    memcpy(dst, row, (size_t)width * 6);
    return;
  }
  if (components == 3) {
    for (unsigned i = 0; i < width * 3; i++) {
      dst[i] = row[i] * 257u;
    }
    return;
  }
  for (unsigned x = 0; x < width; x++) {
    uint16_t value = bytesPerSample == 2 ? ((const uint16_t*)row)[x] : row[x] * 257u;
    dst[x * 3] = dst[x * 3 + 1] = dst[x * 3 + 2] = value;
  }
}

uint16_t* g680_read_rgb16(cups_raster_t* r, cups_page_header2_t* h) {
  unsigned components = raster_components(h);
  size_t size = (size_t)h->cupsWidth * h->cupsHeight * 3 * sizeof(uint16_t);
  // Preserve the former maximum pixel count; RGB16 needs twice the storage.
  if (size > G680_MAX_PAGE_BYTES || (size_t)h->cupsBytesPerLine * h->cupsHeight > G680_MAX_PAGE_BYTES) {
    g680_fail("raster page exceeds memory limit");
  }
  uint16_t* pixels = malloc(size);
  unsigned char* row = malloc(h->cupsBytesPerLine);
  if (!pixels || !row) {
    g680_fail("out of memory");
  }
  for (unsigned y = 0; y < h->cupsHeight; y++) {
    g680_fail_if_cancelled();
    if (cupsRasterReadPixels(r, row, h->cupsBytesPerLine) != h->cupsBytesPerLine) {
      g680_fail("truncated raster pixels");
    }
    expand_row(row, h->cupsWidth, components, h->cupsBitsPerColor / 8, pixels + (size_t)y * h->cupsWidth * 3);
  }
  free(row);
  return pixels;
}
