/* Uniform Quartz overscan and crop geometry for borderless papers. Paper and margins use 0.01 mm. */

#ifndef G680_BORDERLESS_H
#define G680_BORDERLESS_H

#include "media-quality/g680-capabilities.h"

typedef struct {
  int top, left, bottom, right, width, height;
  double scale;
} G680BorderlessPlan;

/* The printable rectangle and uniform overscan factor for extension level 0-3. */
G680BorderlessPlan g680_borderless_plan(const G680Paper* p, int level);

/* Where the printable rectangle sits in a uniformly overscanned source. Returns 0 when it does not fit. */
int g680_borderless_crop(const G680Paper* p, G680BorderlessPlan g, unsigned sourceWidth, unsigned sourceHeight,
                         int* left, int* top);

#endif
