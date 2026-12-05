/* High-quality 16-bit resampling of interleaved RGB16 pages with vImage. */

#ifndef G680_RGB16_RESAMPLE_H
#define G680_RGB16_RESAMPLE_H

#include <cups/raster.h>
#include <stdint.h>

/* Returns `pixels` scaled to width x height with high-quality resampling, one channel at a time.
 * Returns `pixels` itself when the size is unchanged; otherwise the caller frees the result. */
uint16_t* g680_resample_rgb16(uint16_t* pixels, cups_page_header2_t h, int width, int height);

#endif
