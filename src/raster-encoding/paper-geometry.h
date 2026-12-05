/* Each page's paper, margins and borderless crop, including user-defined sizes. */

#ifndef G680_PAPER_GEOMETRY_H
#define G680_PAPER_GEOMETRY_H

#include <cups/ppd.h>
#include <cups/raster.h>
#include <stdint.h>

#include "borderless.h"
#include "job-settings.h"

/* Where a page's content lands on the sheet, in hundredths of a millimetre, plus the source crop. */
typedef struct {
  int top, left, bottom, right;
  int width, height; /* Printable area in 600 dpi pixels. */
  int cropX, cropY;
} G680PageLayout;

/* The native paper whose PPD key is `name`, or NULL. */
const G680Paper* g680_find_paper(const char* name);

/* Resolves the page's paper from its raster header. `custom` provides storage for user-defined sizes. */
const G680Paper* g680_page_paper(ppd_file_t* ppd, const cups_page_header2_t* h, const G680Media* media,
                                 G680Paper* custom);

/* Discards the extra columns Quartz renders outside the printer's centred 8-inch imageable area. */
void g680_trim_custom_columns(const G680Paper* p, cups_page_header2_t* h, uint16_t* pixels);

/* The paper's own margins and printable area, used for every page that is not borderless. */
G680PageLayout g680_standard_layout(const G680Paper* p);

/* Plans the borderless overscan and crop, rescaling legacy rasters that were not rendered for it.
 * May replace `*pixels` and updates the header's dimensions. */
G680PageLayout g680_plan_borderless(const G680Paper* p, const G680JobSettings* job, cups_page_header2_t* h,
                                    uint16_t** pixels, int pdfInput);

#endif
