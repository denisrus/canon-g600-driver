/* Adjustment values and the print dialog preview. */
#ifndef G680_IMAGE_ADJUSTMENTS_H
#define G680_IMAGE_ADJUSTMENTS_H
#include <math.h>
#include <stddef.h>
#include <stdint.h>

/* Canon's cnmui truncates pi to eight decimals; keep it to match the Windows preview exactly. */
#define G680_PREVIEW_PI 3.14159265

static inline int g680_canon_setting(int setting) { return setting < -50 ? -50 : setting > 50 ? 50 : setting; }

typedef struct {
  int cyan, magenta, yellow, brightness, contrast, tone;
} G680Adjustments;

static inline int g680_adjustments_neutral(G680Adjustments a) {
  return !(a.cyan || a.magenta || a.yellow || a.brightness || a.contrast || a.tone);
}

static inline unsigned char g680_byte(double v) { return (unsigned char)lround(fmax(0, fmin(1, v)) * 255); }

/* G600 Windows cnmui sample preview (model property 0x107d = 2):
 * contrast -> sine brightness -> CMY, truncating to RGB8 after each stage.
 * These display curves are not a simulation of the printer's colour pipeline.
 */
static inline double g680_preview_exponent(int setting, double scale) {
  double p = g680_canon_setting(setting) * scale;
  p = setting < 0 ? 1.0 / (1.0 - p) : 1.0 + p;
  return (int)(p * 1000.0) / 1000.0;
}

static inline unsigned char g680_preview_gray(unsigned char r, unsigned char g, unsigned char b) {
#pragma clang fp contract(off)
  return (unsigned char)(g * 0.6 + r * 0.3 + b * 0.1);
}

static inline void g680_preview_lut(G680Adjustments a, int monochrome, unsigned char lut[3][256]) {
#pragma clang fp contract(off)
  int balance[3] = {a.cyan, a.magenta, a.yellow};
  double contrast = g680_preview_exponent(a.contrast, 0.02);
  double brightness = (g680_canon_setting(a.brightness) / 60.0) / G680_PREVIEW_PI;
  double t = g680_canon_setting(a.tone) * 0.004;
  double tone = t < 0 ? 1.0 / (1.0 - t) : 1.0 + t;
  for (int c = 0; c < 3; c++) {
    double exponent = g680_preview_exponent(monochrome ? 0 : balance[c], 0.01);
    for (int i = 0; i < 256; i++) {
      unsigned char v = i;
      if (monochrome) {
        unsigned char blue = (int)(pow(i / 255.0, tone) * 255.0);
        v = c == 2 ? blue : (int)((i - blue * 0.1) / 0.9);
      }
      double x = v;
      v = (int)(x > 127.5 ? 255.0 - pow((255.0 - x) / 127.5, contrast) * 127.5 : pow(x / 127.5, contrast) * 127.5);
      x = v;
      v = (int)(sin((x / 255.0) * G680_PREVIEW_PI) * brightness * 255.0 + x);
      lut[c][i] = (int)(pow(v / 255.0, exponent) * 255.0);
    }
  }
}

static inline void swap_pixels(size_t left, size_t right, uint16_t *pixels) {
    uint16_t v = pixels[left];
    pixels[left] = pixels[right];
    pixels[right] = v;
}

static inline void g680_mirror_pixels16(uint16_t* pixels, unsigned width, unsigned height) {
  for (unsigned y = 0; y < height; y++) {
    for (unsigned x = 0; x < width / 2; x++) {
      for (int c = 0; c < 3; c++) {
          size_t left = ((size_t)y * width + x) * 3 + c, right = ((size_t)y * width + width - 1 - x) * 3 + c;
          swap_pixels(left, right, pixels);
      }
    }
  }
}

static inline unsigned char g680_quantize16(uint16_t value) { return (value + 128u) / 257u; }
#endif
