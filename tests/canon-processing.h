/* Offline reference implementations of generic operations inspected in BJEssential2. */
#ifndef G680_CANON_PROCESSING_H
#define G680_CANON_PROCESSING_H
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

#include "../src/color-processing/image-adjustments.h"

static inline double g680_canon_exponent(int setting, double divisor) {
  return setting < 0 ? 1.0 / (1.0 - setting / divisor) : 1.0 + setting / divisor;
}
static inline double g680_canon_balance(double value, int setting) {
  setting = g680_canon_setting(setting);
  return setting ? pow(value, g680_canon_exponent(setting, 100.0)) : value;
}
static inline double g680_canon_contrast(double value, int setting) {
  setting = g680_canon_setting(setting);
  if (!setting) {
    return value;
  }
  double exponent = g680_canon_exponent(setting, 50.0);
  return value <= .5 ? .5 * pow(2 * value, exponent) : 1 - .5 * pow(2 * (1 - value), exponent);
}
static inline double g680_canon_density(double value, int setting) {
  setting = g680_canon_setting(setting);
  if (!setting) {
    return value;
  }
  if (setting < -25) {
    double lift = -(setting + 25) / 100.0;
    return lift + (1 - lift) * pow(value, 2.0 / 3.0);
  }
  return pow(value, g680_canon_exponent(setting, 50.0));
}
/* Host adjustment and grayscale reference transforms for offline probes. */
static inline double g680_adjustment_value(double value, int channel, G680Adjustments a) {
  int balance[3] = {a.cyan, a.magenta, a.yellow};
  double weight = 4 * value * (1 - value);
  value = g680_canon_balance(value, balance[channel]);
  value = g680_canon_contrast(value, a.contrast);
  value = g680_canon_density(value, -g680_canon_setting(a.brightness));
  if (channel == 0) {
    value += a.tone * .0016 * weight;
  }
  if (channel == 2) {
    value -= a.tone * .0016 * weight;
  }
  return value;
}
static inline int g680_adjust_pixels16(uint16_t* pixels, size_t count, G680Adjustments a) {
  if (g680_adjustments_neutral(a)) {
    return 1;
  }
  uint16_t (*lut)[65536] = malloc(3 * 65536 * sizeof(uint16_t));
  if (!lut) {
    return 0;
  }
  for (int c = 0; c < 3; c++) {
    for (unsigned i = 0; i < 65536; i++) {
      double value = g680_adjustment_value(i / 65535.0, c, a);
      lut[c][i] = (uint16_t)lround(fmax(0, fmin(1, value)) * 65535);
    }
  }
  for (size_t i = 0; i < count; i++) {
    for (int c = 0; c < 3; c++) {
      pixels[i * 3 + c] = lut[c][pixels[i * 3 + c]];
    }
  }
  free(lut);
  return 1;
}
static inline void g680_gray_pixels16(uint16_t* pixels, size_t count) {
  for (size_t i = 0; i < count; i++) {
    uint16_t* p = pixels + i * 3;
    uint16_t gray = (77u * p[0] + 151u * p[1] + 28u * p[2] + 128u) >> 8;
    p[0] = p[1] = p[2] = gray;
  }
}
#endif
