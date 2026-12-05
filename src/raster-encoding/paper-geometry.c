#include "paper-geometry.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "filter-support.h"
#include "rgb16-resample.h"

const G680Paper* g680_find_paper(const char* name) {
  for (const G680Paper* p = g680_papers; p->key; p++) {
    if (!strcmp(p->key, name)) {
      return p;
    }
  }
  return NULL;
}

/* Builds a paper description for a user-defined size, using the raster header's page size. */
static const G680Paper* custom_paper(const cups_page_header2_t* h, const G680Media* media, G680Paper* custom) {
  custom->key = "Custom";
  custom->keyword = "UserDefinitionSize";
  custom->width = lround(h->cupsPageSize[0] * 2540 / 72);
  custom->height = lround(h->cupsPageSize[1] * 2540 / 72);
  if (!custom->width || !custom->height) {
    custom->width = lround(h->PageSize[0] * 2540.0 / 72);
    custom->height = lround(h->PageSize[1] * 2540.0 / 72);
  }
  if (custom->width < 5500 || custom->width > 21600 || custom->height < 8900 || custom->height > 120000) {
    g680_fail("custom paper is outside printer limits");
  }
  if (custom->height > 67600 && strcmp(media->key, "Plain")) {
    g680_fail("custom paper over 676 mm requires Plain Paper");
  }
  custom->top = 300;
  custom->left = 340;
  custom->bottom = 500;
  custom->right = 340;
  int printable = custom->width - 680;
  if (printable > 20320) {
    custom->left = custom->right = (custom->width - 20320) / 2;
    printable = 20320;
  }
  custom->pw = lround(printable * 600.0 / 2540);
  custom->ph = lround((custom->height - 800) * 600.0 / 2540);
  return custom;
}

const G680Paper* g680_page_paper(ppd_file_t* ppd, const cups_page_header2_t* h, const G680Media* media,
                                 G680Paper* custom) {
  const char* name = h->cupsPageSizeName[0] ? h->cupsPageSizeName : g680_ppd_choice(ppd, "PageSize", "A4");
  const G680Paper* p = g680_find_paper(name);
  if (!p && (!strncmp(name, "Custom", 6) || !strcmp(g680_ppd_choice(ppd, "PageSize", "A4"), "Custom"))) {
    p = custom_paper(h, media, custom);
  }
  if (!p) {
    g680_fail("unknown page size in raster header");
  }
  if (p->borderless && !media->borderless) {
    g680_fail("selected media does not support borderless printing");
  }
  return p;
}

void g680_trim_custom_columns(const G680Paper* p, cups_page_header2_t* h, uint16_t* pixels) {
  if (p->width <= 21000 || h->cupsWidth <= (unsigned)p->pw) {
    return;
  }
  unsigned left = (h->cupsWidth - p->pw) / 2;
  for (unsigned y = 0; y < h->cupsHeight; y++) {
    memmove(pixels + (size_t)y * p->pw * 3, pixels + ((size_t)y * h->cupsWidth + left) * 3,
            (size_t)p->pw * 3 * sizeof(*pixels));
  }
  h->cupsWidth = p->pw;
  h->cupsImagingBBox[0] = p->left * 72.0 / 2540;
  h->cupsImagingBBox[2] = (p->width - p->right) * 72.0 / 2540;
}

G680PageLayout g680_standard_layout(const G680Paper* p) {
  return (G680PageLayout){
      .top = p->top, .left = p->left, .bottom = p->bottom, .right = p->right, .width = p->pw, .height = p->ph};
}

/* Old raster producers cannot be asked to render again. Covers the overscan canvas uniformly at
 * 16-bit so it can be cropped; never distorts the two axes. May replace `*pixels`. */
static void cover_legacy_raster(cups_page_header2_t* h, uint16_t** pixels, int canvasWidth, int canvasHeight) {
  double scale = fmax(canvasWidth / (double)h->cupsWidth, canvasHeight / (double)h->cupsHeight);
  int sw = lround(h->cupsWidth * scale), sh = lround(h->cupsHeight * scale);
  if (g680_exceeds_page_limits(sw, sh)) {
    g680_fail("legacy raster overscan exceeds limits");
  }
  uint16_t* scaled = g680_resample_rgb16(*pixels, *h, sw, sh);
  if (scaled != *pixels) {
    free(*pixels);
    *pixels = scaled;
  }
  h->cupsWidth = sw;
  h->cupsHeight = sh;
  fprintf(stderr, "DEBUG: Uniform 16-bit borderless compatibility scaling for legacy raster input.\n");
}

G680PageLayout g680_plan_borderless(const G680Paper* p, const G680JobSettings* job, cups_page_header2_t* h,
                                    uint16_t** pixels, int pdfInput) {
  G680BorderlessPlan plan = g680_borderless_plan(p, job->extensionLevel);
  G680PageLayout layout = {.top = plan.top,
                           .left = plan.left,
                           .bottom = plan.bottom,
                           .right = plan.right,
                           .width = plan.width,
                           .height = plan.height};
  int canvasWidth = lround(p->width * 600.0 / 2540 * plan.scale);
  int canvasHeight = lround(p->height * 600.0 / 2540 * plan.scale);
  if (labs((long)h->cupsWidth - canvasWidth) > 1 || labs((long)h->cupsHeight - canvasHeight) > 1) {
    if (pdfInput) {
      g680_fail("Quartz borderless raster does not match native overscan geometry");
    }
    cover_legacy_raster(h, pixels, canvasWidth, canvasHeight);
  }
  if (!g680_borderless_crop(p, plan, h->cupsWidth, h->cupsHeight, &layout.cropX, &layout.cropY)) {
    g680_fail("borderless crop exceeds uniformly rendered raster");
  }
  // Mirroring the retained rectangle must not change which source pixels it contains when odd
  // rounding puts one extra pixel on a side.
  if (job->mirror) {
    layout.cropX = (int)h->cupsWidth - layout.cropX - layout.width;
  }
  fprintf(stderr, "DEBUG: Borderless RGB16 crop %ux%u +%d+%d -> %dx%d.\n", h->cupsWidth, h->cupsHeight, layout.cropX,
          layout.cropY, layout.width, layout.height);
  h->cupsBorderlessScalingFactor = 1;
  h->PageSize[0] = (unsigned)h->cupsPageSize[0];
  h->PageSize[1] = (unsigned)h->cupsPageSize[1];
  return layout;
}
