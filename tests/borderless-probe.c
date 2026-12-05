/* Test-only ABI for the production geometry and crop writer. */
#include <cups/raster.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "raster-encoding/borderless.h"
#include "raster-encoding/filter-support.h"
#include "raster-encoding/paper-geometry.h"
#include "raster-encoding/pwg-writer.h"
int borderless_plan(const char* name, int level, double* values) {
  const G680Paper* p = g680_find_paper(name);
  if (!p || !p->borderless || level < 0 || level > 3) {
    return 0;
  }
  G680BorderlessPlan g = g680_borderless_plan(p, level);
  double result[] = {g.top,
                     g.left,
                     g.bottom,
                     g.right,
                     g.width,
                     g.height,
                     g.scale,
                     lround(p->width * 600.0 / 2540 * g.scale),
                     lround(p->height * 600.0 / 2540 * g.scale)};
  memcpy(values, result, sizeof(result));
  return 1;
}
int borderless_crop(const char* name, int level, unsigned width, unsigned height, int* values) {
  const G680Paper* p = g680_find_paper(name);
  if (!p || !p->borderless || level < 0 || level > 3) {
    return 0;
  }
  return g680_borderless_crop(p, g680_borderless_plan(p, level), width, height, values, values + 1);
}
void borderless_write(const char* path, const uint16_t* pixels, unsigned width, unsigned height, int x, int y,
                      int outWidth, int outHeight) {
  FILE* f = fopen(path, "w+b");
  if (!f) {
    g680_fail("test crop file");
  }
  cups_page_header2_t h = {0};
  h.HWResolution[0] = h.HWResolution[1] = 600;
  g680_write_pwg_region(f, h, pixels, width, height, x, y, outWidth, outHeight);
  fclose(f);
}
