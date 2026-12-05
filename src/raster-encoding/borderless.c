#include "borderless.h"

#include <math.h>

G680BorderlessPlan g680_borderless_plan(const G680Paper* p, int level) {
  G680BorderlessPlan g;
  g.top = g680_extension_margins[level][0];
  g.left = g680_extension_margins[level][1];
  g.bottom = g680_extension_margins[level][2];
  g.right = g680_extension_margins[level][3];
  int width = p->width - g.left - g.right;
  int height = p->height - g.top - g.bottom;
  g.scale = fmax((double)width / p->width, (double)height / p->height);
  // The PRO scanline rectangle contains only whole pixels.
  g.width = width * 600 / 2540;
  g.height = height * 600 / 2540;
  return g;
}

static int extension_crop_offset(int paperLength, int nearMargin, int farMargin, double scale, unsigned sourceLength,
                                 int outputLength) {
  // First use the excess canvas to balance unequal edge bleeds. Split
  // any remaining excess equally, then truncate once at raster precision.
  double excess = fmax(0, paperLength * scale - (paperLength - nearMargin - farMargin));
  double offset = fmin(excess, fmax(0, (excess + nearMargin - farMargin) / 2));
  int origin = (int)(offset * 600 / 2540);
  // Compatibility input can have a different aspect ratio after a cover resize.
  long canvas = lround(paperLength * scale * 600 / 2540);
  origin += ((long)sourceLength - canvas) / 2;
  return (int)fmax(0, fmin(origin, sourceLength - outputLength));
}

int g680_borderless_crop(const G680Paper* p, G680BorderlessPlan g, unsigned sourceWidth, unsigned sourceHeight,
                         int* left, int* top) {
  if (g.width < 16 || g.height < 16 || sourceWidth < (unsigned)g.width || sourceHeight < (unsigned)g.height) {
    return 0;
  }
  *left = extension_crop_offset(p->width, g.left, g.right, g.scale, sourceWidth, g.width);
  *top = extension_crop_offset(p->height, g.top, g.bottom, g.scale, sourceHeight, g.height);
  return 1;
}
