/* Encoding RGB16 pages as 8-bit sRGB PWG raster, the only quantization in the pipeline. */

#ifndef G680_PWG_WRITER_H
#define G680_PWG_WRITER_H

#include <cups/raster.h>
#include <stdint.h>
#include <stdio.h>

/* Encodes the width x height rectangle at (x, y) of an RGB16 source as a one-page PWG raster. */
void g680_write_pwg_region(FILE* out, cups_page_header2_t h, const uint16_t* pixels, unsigned sourceWidth,
                           unsigned sourceHeight, int x, int y, int width, int height);

/* Encodes the whole page, scaled to width x height. */
void g680_write_pwg_page(FILE* out, cups_page_header2_t h, uint16_t* pixels, int width, int height);

/* Encodes the page with an optional binding margin, in millimetres, reserved on `side`. */
void g680_write_stapled_pwg_page(FILE* out, cups_page_header2_t h, uint16_t* pixels, int width, int height, int margin,
                                 const char* side);

#endif
