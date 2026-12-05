#include "rgb16-resample.h"

#include <Accelerate/Accelerate.h>
#include <stdlib.h>

#include "filter-support.h"

uint16_t* g680_resample_rgb16(uint16_t* pixels, cups_page_header2_t h, int width, int height) {
  if ((unsigned)width == h.cupsWidth && (unsigned)height == h.cupsHeight) {
    return pixels;
  }
  uint16_t* scaled = malloc((size_t)width * height * 3 * sizeof(uint16_t));
  if (!scaled) {
    g680_fail("out of memory while scaling");
  }
  size_t inCount = (size_t)h.cupsWidth * h.cupsHeight;
  size_t outCount = (size_t)width * height;
  uint16_t* inPlane = malloc(inCount * sizeof(uint16_t));
  uint16_t* outPlane = malloc(outCount * sizeof(uint16_t));
  if (!inPlane || !outPlane) {
    g680_fail("out of memory for resampling");
  }
  vImage_Buffer src = {inPlane, h.cupsHeight, h.cupsWidth, h.cupsWidth * sizeof(uint16_t)};
  vImage_Buffer dst = {outPlane, (vImagePixelCount)height, (vImagePixelCount)width, (size_t)width * sizeof(uint16_t)};
  for (int channel = 0; channel < 3; channel++) {
    g680_fail_if_cancelled();
    for (size_t i = 0; i < inCount; i++) {
      inPlane[i] = pixels[i * 3 + channel];
    }
    if (vImageScale_Planar16U(&src, &dst, NULL, kvImageHighQualityResampling) != kvImageNoError) {
      g680_fail("high-quality raster scaling failed");
    }
    for (size_t i = 0; i < outCount; i++) {
      scaled[i * 3 + channel] = outPlane[i];
    }
  }
  free(inPlane);
  free(outPlane);
  return scaled;
}
