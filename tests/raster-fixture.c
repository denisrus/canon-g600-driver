#include <cups/raster.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { WIDTH = 16, HEIGHT = 12, STRIDE = WIDTH * 3 };
static void check(int ok, const char* message) {
  if (!ok) {
    fprintf(stderr, "fixture: %s\n", message);
    exit(1);
  }
}
static void pixels(unsigned char* row, unsigned y, unsigned page) {
  for (unsigned x = 0; x < WIDTH; x++) {
    row[x * 3] = x * 13 + page;
    row[x * 3 + 1] = y * 19;
    row[x * 3 + 2] = 255 - x * 11;
  }
}
int main(int argc, char** argv) {
  check(argc == 3 || argc == 4, "usage: raster-fixture generate|verify PAGE_COUNT [FIRST_PAGE]");
  unsigned count = (unsigned)atoi(argv[2]);
  check(count > 0 && count < 10, "invalid page count");
  int generate = !strcmp(argv[1], "generate");
  check(generate || !strcmp(argv[1], "verify"), "invalid operation");
  cups_raster_t* r = cupsRasterOpen(generate ? 1 : 0, generate ? CUPS_RASTER_WRITE : CUPS_RASTER_READ);
  check(r != NULL, "cannot open raster");
  cups_page_header2_t h;
  unsigned char row[STRIDE], expected[STRIDE];
  for (unsigned page = 0; page < count; page++) {
    memset(&h, 0, sizeof(h));
    if (generate) {
      h.HWResolution[0] = h.HWResolution[1] = 600;
      h.cupsWidth = WIDTH;
      h.cupsHeight = HEIGHT;
      h.cupsBitsPerColor = 8;
      h.cupsBitsPerPixel = 24;
      h.cupsNumColors = 3;
      h.cupsBytesPerLine = STRIDE;
      h.cupsColorSpace = CUPS_CSPACE_RGB;
      h.cupsColorOrder = CUPS_ORDER_CHUNKED;
      h.NumCopies = 1;
      check(cupsRasterWriteHeader2(r, &h), "header write failed");
    } else {
      check(cupsRasterReadHeader2(r, &h), "header read failed");
      check(h.cupsWidth == WIDTH && h.cupsHeight == HEIGHT, "dimensions changed");
      check(h.cupsBitsPerColor == 8 && h.cupsBitsPerPixel == 24 && h.cupsBytesPerLine == STRIDE,
            "pixel layout changed");
      check(h.cupsColorSpace == CUPS_CSPACE_RGB || h.cupsColorSpace == CUPS_CSPACE_SRGB, "unexpected colour space");
      check(h.HWResolution[0] == 600 && h.HWResolution[1] == 600, "resolution changed");
    }
    for (unsigned y = 0; y < HEIGHT; y++) {
      pixels(expected, y, page + (argc == 4 ? (unsigned)atoi(argv[3]) : 0));
      if (generate) {
        check(cupsRasterWritePixels(r, expected, STRIDE) == STRIDE, "pixel write failed");
      } else {
        check(cupsRasterReadPixels(r, row, STRIDE) == STRIDE, "pixel read failed");
        for (unsigned i = 0; i < STRIDE; i++) {
          check(abs((int)row[i] - expected[i]) <= 1, "pixel values changed");
        }
      }
    }
  }
  if (!generate) {
    check(!cupsRasterReadHeader2(r, &h), "unexpected extra page");
  }
  cupsRasterClose(r);
  return 0;
}
