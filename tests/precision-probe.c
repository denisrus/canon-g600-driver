/* Test access to the production reader and PWG writer and reference transforms. */
#include <cups/raster.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "canon-processing.h"
#include "raster-encoding/filter-support.h"
#include "raster-encoding/pwg-writer.h"
#include "raster-encoding/raster-input.h"
#include "raster-encoding/rgb16-resample.h"

void precision_fixture(const char* path, unsigned width, unsigned height, unsigned bits, unsigned gray,
                       unsigned padding, unsigned pwg, const uint16_t* samples) {
  FILE* f = fopen(path, "wb");
  if (!f) {
    g680_fail("fixture file");
  }
  cups_raster_t* r = cupsRasterOpen(fileno(f), pwg ? CUPS_RASTER_WRITE_PWG : CUPS_RASTER_WRITE);
  cups_page_header2_t h = {0};
  unsigned channels = gray ? 1 : 3;
  h.HWResolution[0] = h.HWResolution[1] = 600;
  h.cupsWidth = width;
  h.cupsHeight = height;
  h.cupsNumColors = channels;
  h.cupsBitsPerColor = bits;
  h.cupsBitsPerPixel = channels * bits;
  h.cupsBytesPerLine = width * channels * (bits / 8) + padding;
  h.cupsColorSpace = gray ? (pwg ? CUPS_CSPACE_SW : CUPS_CSPACE_W) : (pwg ? CUPS_CSPACE_SRGB : CUPS_CSPACE_RGB);
  h.cupsColorOrder = CUPS_ORDER_CHUNKED;
  h.NumCopies = 1;
  strcpy(h.cupsPageSizeName, "Photo4x6Borderless");
  if (!r || !cupsRasterWriteHeader2(r, &h)) {
    g680_fail("fixture header");
  }
  unsigned char* row = malloc(h.cupsBytesPerLine);
  if (!row) {
    g680_fail("fixture memory");
  }
  for (unsigned y = 0; y < height; y++) {
    memset(row, 0xa5, h.cupsBytesPerLine);
    for (unsigned i = 0; i < width * channels; i++) {
      uint16_t value = samples[(size_t)y * width * channels + i];
      if (bits == 16) {
        ((uint16_t*)row)[i] = value;
      } else {
        row[i] = (unsigned char)value;
      }
    }
    if (cupsRasterWritePixels(r, row, h.cupsBytesPerLine) != h.cupsBytesPerLine) {
      g680_fail("fixture pixels");
    }
  }
  free(row);
  cupsRasterClose(r);
  fclose(f);
}
void precision_read(const char* path, uint16_t* output, size_t count) {
  FILE* f = fopen(path, "rb");
  if (!f) {
    g680_fail("probe file");
  }
  cups_raster_t* r = cupsRasterOpen(fileno(f), CUPS_RASTER_READ);
  cups_page_header2_t h;
  if (!r || !cupsRasterReadHeader2(r, &h)) {
    g680_fail("probe header");
  }
  if (count != (size_t)h.cupsWidth * h.cupsHeight * 3) {
    g680_fail("probe dimensions");
  }
  uint16_t* pixels = g680_read_rgb16(r, &h);
  memcpy(output, pixels, count * sizeof(uint16_t));
  free(pixels);
  cupsRasterClose(r);
  fclose(f);
}
void precision_adjust(uint16_t* pixels, size_t count, const int* settings, unsigned gray, unsigned mirror,
                      unsigned width, unsigned height) {
  G680Adjustments a = {settings[0], settings[1], settings[2], settings[3], settings[4], settings[5]};
  if (gray) {
    g680_gray_pixels16(pixels, count);
  }
  if (!g680_adjust_pixels16(pixels, count, a)) {
    g680_fail("probe adjustment memory");
  }
  if (mirror) {
    g680_mirror_pixels16(pixels, width, height);
  }
}
void precision_resample(uint16_t* input, uint16_t* output, unsigned width, unsigned height, unsigned outWidth,
                        unsigned outHeight) {
  cups_page_header2_t h = {0};
  h.cupsWidth = width;
  h.cupsHeight = height;
  uint16_t* scaled = g680_resample_rgb16(input, h, outWidth, outHeight);
  memcpy(output, scaled, (size_t)outWidth * outHeight * 3 * sizeof(uint16_t));
  if (scaled != input) {
    free(scaled);
  }
}
void precision_pwg(const char* path, uint16_t* input, unsigned width, unsigned height, unsigned outWidth,
                   unsigned outHeight) {
  cups_page_header2_t h = {0};
  h.cupsWidth = width;
  h.cupsHeight = height;
  h.HWResolution[0] = h.HWResolution[1] = 600;
  FILE* f = fopen(path, "w+b");
  if (!f) {
    g680_fail("probe output file");
  }
  g680_write_pwg_page(f, h, input, outWidth, outHeight);
  fclose(f);
}
