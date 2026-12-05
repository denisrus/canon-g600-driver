/* Encoding one raster page as its IVEC SetConfiguration and SendData commands. */

#ifndef G680_PAGE_ENCODER_H
#define G680_PAGE_ENCODER_H

#include <cups/ppd.h>
#include <cups/raster.h>
#include <stdio.h>

#include "job-settings.h"

/* Where one page's commands sit inside the page spool: the configuration comes first so that
 * repeated or reordered impressions can re-send the page without re-encoding it. */
typedef struct {
  long offset, configBytes, totalBytes;
} G680PageIndex;

/* Reads one raster page and appends its SetConfiguration and SendData commands to `pages`. */
void g680_encode_page(cups_raster_t* r, cups_page_header2_t* h, ppd_file_t* ppd, const G680JobSettings* job,
                      int pdfInput, FILE* pages, G680PageIndex* index);

#endif
