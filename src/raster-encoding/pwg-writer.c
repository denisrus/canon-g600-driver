#include "pwg-writer.h"

#include <arpa/inet.h>
#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "color-processing/image-adjustments.h"
#include "filter-support.h"
#include "rgb16-resample.h"

/* Turns the source header into the header of an 8-bit sRGB PWG page of the given size. */
static void prepare_pwg_header(cups_page_header2_t* h, int width, int height) {
  h->cupsWidth = width;
  h->cupsHeight = height;
  h->cupsNumColors = 3;
  h->cupsBitsPerColor = 8;
  h->cupsBitsPerPixel = 24;
  h->cupsBytesPerLine = width * 3;
  h->cupsColorSpace = CUPS_CSPACE_SRGB;
  h->cupsColorOrder = CUPS_ORDER_CHUNKED;
  h->NumCopies = 1;
  h->Duplex = 0;
  h->Tumble = 0;
  strcpy(h->MediaClass, "PwgRaster");
}

/* Writes the width x height rectangle at (x, y) of an RGB16 source as 8-bit rows. */
static void write_pwg_rows(cups_raster_t* r, const uint16_t* pixels, unsigned sourceWidth, int x, int y, int width,
                           int height) {
  unsigned char* row = malloc((size_t)width * 3);
  if (!row) {
    g680_fail("out of memory for output row");
  }
    
  for (int rowIndex = 0; rowIndex < height; rowIndex++) {
    g680_fail_if_cancelled();
    const uint16_t* source = pixels + ((size_t)(y + rowIndex) * sourceWidth + x) * 3;
    // The only reduction to 8-bit samples in the print processing path.
    for (int i = 0; i < width * 3; i++) {
      row[i] = g680_quantize16(source[i]);
    }
    if (cupsRasterWritePixels(r, row, width * 3) != (unsigned)width * 3) {
      g680_fail("cannot encode PWG pixels");
    }
  }
  free(row);
}

/* Mirrors Canon's reference PWG writer, which uses points*dpi in the four image box fields
 * rather than the PWG specification's points*dpi/72 convention. libcups rewrites them when
 * writing the header, so patch the wire bytes afterwards. */
static void patch_canon_image_box(FILE* out, const cups_page_header2_t* h) {
  uint32_t imageBox[4];
  for (int i = 0; i < 4; i++) {
    imageBox[i] = htonl((uint32_t)(h->cupsImagingBBox[i] * h->HWResolution[i & 1]));
  }
  off_t offset = 4 + offsetof(cups_page_header2_t, cupsInteger) + 3 * sizeof(uint32_t);
  if (pwrite(fileno(out), imageBox, sizeof(imageBox), offset) != sizeof(imageBox)) {
    g680_fail("cannot write Canon PWG image box");
  }
}

void g680_write_pwg_region(FILE* out, cups_page_header2_t h, const uint16_t* pixels, unsigned sourceWidth,
                           unsigned sourceHeight, int x, int y, int width, int height) {
  if (g680_below_minimum_edge(width, height) || g680_exceeds_page_limits(width, height)) {
    g680_fail("output raster geometry exceeds limits");
  }
  if (x < 0 || y < 0 || (unsigned)(x + width) > sourceWidth || (unsigned)(y + height) > sourceHeight) {
    g680_fail("output crop exceeds source raster");
  }
  prepare_pwg_header(&h, width, height);
  cups_raster_t* r = cupsRasterOpen(fileno(out), CUPS_RASTER_WRITE_PWG);
  if (!r || !cupsRasterWriteHeader2(r, &h)) {
    g680_fail("cannot encode PWG page header");
  }
  write_pwg_rows(r, pixels, sourceWidth, x, y, width, height);
  cupsRasterClose(r);
  patch_canon_image_box(out, &h);
}

void g680_write_pwg_page(FILE* out, cups_page_header2_t h, uint16_t* pixels, int width, int height) {
  if (g680_below_minimum_edge(width, height) || g680_exceeds_page_limits(width, height)) {
    g680_fail("output raster geometry exceeds limits");
  }
    
  uint16_t* scaled = g680_resample_rgb16(pixels, h, width, height);
  g680_write_pwg_region(out, h, scaled, width, height, 0, 0, width, height);
    
  if (scaled != pixels) {
    free(scaled);
  }
}

/* A rectangle in 600 dpi output pixels. */
typedef struct {
  int x, y, width, height;
} PixelRect;

/* Where the page image goes once a binding margin of `margin` millimetres is reserved on `side`.
 * Native policy: fit uniformly and centre along the other axis. This is not a pixel-identical
 * reproduction of the PRO-200S raster filter. */
static PixelRect binding_area(int width, int height, int margin, const char* side) {
  int inset = (int)lround(margin * 600.0 / 25.4);
  int horizontal = !strcmp(side, "Left") || !strcmp(side, "Right");
  double scale = 1 - inset / (double)(horizontal ? width : height);
  PixelRect area = {.width = (int)lround(width * scale), .height = (int)lround(height * scale)};
  if (g680_below_minimum_edge(area.width, area.height) || g680_exceeds_page_limits(width, height)) {
    g680_fail("stapling margin exceeds printable area");
  }
  if (horizontal) {
    area.x = !strcmp(side, "Left") ? inset : 0;
    area.y = (height - area.height) / 2;
  } else {
    area.x = (width - area.width) / 2;
    area.y = !strcmp(side, "Top") ? inset : 0;
  }
  return area;
}

/* Returns a new white width x height RGB16 canvas with `image` copied into `area`. */
static uint16_t* white_canvas_with(const uint16_t* image, PixelRect area, int width, int height) {
  size_t bytes = (size_t)width * height * G680_RGB16_BYTES_PER_PIXEL;
  uint16_t* canvas = malloc(bytes);
  if (!canvas) {
    g680_fail("out of memory for stapling margin");
  }
  memset(canvas, 255, bytes);
  for (int row = 0; row < area.height; row++) {
    g680_fail_if_cancelled();
    memcpy(canvas + ((size_t)(area.y + row) * width + area.x) * 3, image + (size_t)row * area.width * 3,
           (size_t)area.width * G680_RGB16_BYTES_PER_PIXEL);
  }
  return canvas;
}

void g680_write_stapled_pwg_page(FILE* out, cups_page_header2_t h, uint16_t* pixels, int width, int height, int margin,
                                 const char* side) {
  if (!margin) {
    g680_write_pwg_page(out, h, pixels, width, height);
    return;
  }
  // Reserve the additional binding margin inside the hardware printable area.
  PixelRect area = binding_area(width, height, margin, side);
  uint16_t* scaled = g680_resample_rgb16(pixels, h, area.width, area.height);
  uint16_t* canvas = white_canvas_with(scaled, area, width, height);
  g680_write_pwg_region(out, h, canvas, width, height, 0, 0, width, height);
  free(canvas);
  if (scaled != pixels) {
    free(scaled);
  }
}
