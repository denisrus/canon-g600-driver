#include <CommonCrypto/CommonDigest.h>
#include <cups/raster.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char** argv) {
  int pixels = argc == 2 && !strcmp(argv[1], "--pixels");
  cups_raster_t* r = cupsRasterOpen(0, CUPS_RASTER_READ);
  cups_page_header2_t h;
  if (!r || !cupsRasterReadHeader2(r, &h) || !h.cupsWidth || !h.cupsHeight || h.cupsBytesPerLine > 32 * 1024 * 1024) {
    return 1;
  }
  unsigned char* row = malloc(h.cupsBytesPerLine);
  if (!row) {
    return 1;
  }
  CC_SHA256_CTX digest;
  CC_SHA256_Init(&digest);
  for (unsigned y = 0; y < h.cupsHeight; y++) {
    if (cupsRasterReadPixels(r, row, h.cupsBytesPerLine) != h.cupsBytesPerLine) {
      return 1;
    }
    if (pixels && fwrite(row, 1, h.cupsBytesPerLine, stdout) != h.cupsBytesPerLine) {
      return 1;
    }
    CC_SHA256_Update(&digest, row, h.cupsBytesPerLine);
  }
  unsigned char hash[32];
  CC_SHA256_Final(hash, &digest);
  if (pixels) {
    free(row);
    cupsRasterClose(r);
    return 0;
  }
  printf(
      "{\"width\":%u,\"height\":%u,\"dpi\":%u,\"space\":%u,\"bits\":%u,"
      "\"borderless_scale\":%.10g,\"page_points\":[%.6g,%.6g],\"pixel_sha256\":"
      "\"",
      h.cupsWidth, h.cupsHeight, h.HWResolution[0], h.cupsColorSpace, h.cupsBitsPerColor, h.cupsBorderlessScalingFactor,
      h.cupsPageSize[0], h.cupsPageSize[1]);
  for (int i = 0; i < 32; i++) {
    printf("%02x", hash[i]);
  }
  puts("\"}");
  free(row);
  cupsRasterClose(r);
  return 0;
}
