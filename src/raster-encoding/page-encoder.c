#include "page-encoder.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "filter-support.h"
#include "ivec-commands.h"
#include "media-quality/quality-settings.h"
#include "paper-geometry.h"
#include "pwg-writer.h"
#include "raster-input.h"

/* Job options provide defaults. Raster headers can select stock per page. */
static const G680Media* page_media(const cups_page_header2_t* h, const G680Media* jobMedia) {
  const G680Media* headerMedia = memchr(h->MediaType, 0, sizeof(h->MediaType)) ? g680_find_media(h->MediaType) : NULL;
  return headerMedia ? headerMedia : jobMedia;
}

/* Resolves the page's quality for its media and borderless mode, noting an unavailable request. */
static int page_quality(const G680Media* media, const G680Paper* p, const G680JobSettings* job) {
  int quality = g680_quality_resolve(media, p->borderless, job->quality, job->qualitySelection);
  int qualityWasRequested = !strcmp(job->qualitySelection, "High") ||
                            (!strcmp(job->qualitySelection, "Auto") && !strcmp(job->quality, "High"));
  if (quality != job->requestedQuality && !qualityWasRequested) {
    fprintf(stderr, "DEBUG: Quality %d is unavailable for %s%s; using %d.\n", job->requestedQuality, media->key,
            p->borderless ? " borderless" : "", quality);
  }
  return quality;
}

static int page_is_gray(ppd_file_t* ppd, const cups_page_header2_t* h) {
  int inputGray = h->cupsNumColors == 1 || h->cupsColorSpace == CUPS_CSPACE_W || h->cupsColorSpace == CUPS_CSPACE_SW;
  return inputGray || !strcmp(g680_ppd_choice(ppd, "ColorModel", "RGB"), "Gray");
}

/* Preserve RGB for firmware colour/monochrome processing. All six supported adjustments are
 * signed printer parameters, not host curves; colour balance applies to colour pages and tone
 * to monochrome pages only. */
static G680Adjustments page_adjustments(G680Adjustments adjustments, int gray) {
  if (gray) {
    adjustments.cyan = adjustments.magenta = adjustments.yellow = 0;
  } else {
    adjustments.tone = 0;
  }
  return adjustments;
}

/* Writes the SetConfiguration command that tells the printer how to print one page. */
static void emit_page_configuration(FILE* out, const G680Paper* p, int customPaper, const G680PageLayout* layout,
                                    const G680JobSettings* job, const G680Media* media, G680Adjustments adjustments,
                                    int pageQuality, int monochrome) {
  char qualityValue[2] = {(char)('0' + pageQuality), 0};
  char left[32], top[32], areaWidth[32], areaHeight[32], customWidth[32], customHeight[32];
  snprintf(left, sizeof(left), "%d", layout->left);
  snprintf(top, sizeof(top), "%d", layout->top);
  snprintf(areaWidth, sizeof(areaWidth), "%d", p->width - layout->left - layout->right);
  snprintf(areaHeight, sizeof(areaHeight), "%d", p->height - layout->top - layout->bottom);
  snprintf(customWidth, sizeof(customWidth), "%d", p->width);
  snprintf(customHeight, sizeof(customHeight), "%d", p->height);

  const int adjustmentNumbers[] = {adjustments.cyan,       adjustments.magenta,  adjustments.yellow,
                                   adjustments.brightness, adjustments.contrast, adjustments.tone};
  char adjustmentValues[6][16];
  for (int i = 0; i < 6; i++) {
    snprintf(adjustmentValues[i], sizeof(adjustmentValues[i]), "%d", adjustmentNumbers[i]);
  }
  // Always send all six values, including zeroes for disabled controls, so a previous job's
  // adjustments cannot remain active.
  const G680Field firmwareAdjustments[] = {{"cyan", adjustmentValues[0]},
                                           {"magenta", adjustmentValues[1]},
                                           {"yellow", adjustmentValues[2]},
                                           {"brightness", adjustmentValues[3]},
                                           {"contrast", adjustmentValues[4]},
                                           {"tone_x", adjustmentValues[5]},
                                           {NULL, NULL}};
    
  G680Field config[] = {{"ivec:inputbin", "inputbin_p1"},
                        {"ivec:papertype", media->keyword},
                        {"ivec:hostselected_papertype", media->keyword},
                        {"ivec:papersize", p->keyword},
                        {"ivec:printquality", qualityValue},
                        {"ivec:borderlessprint", p->borderless ? "ON" : "OFF"},
                        {"ivec:printcolormode", monochrome ? "monochrome" : "color"},
                        {"ivec:printcolormode_intent", monochrome ? "mono" : job->intent},
                        {"ivec:grayscale_through_mode", "OFF"},
                        {"ivec:printarea_left", left},
                        {"ivec:printarea_top", top},
                        {"ivec:printarea_width", areaWidth},
                        {"ivec:printarea_height", areaHeight},
                        {"ivec:duplexprint", "OFF"},
                        {"ivec:papergap", job->gap},
                        {"vcn:sharpness", job->sharpness},
                        {"vcn:imagecorrection", job->imageCorrection},
                        {customPaper ? "ivec:papersize_custom_width" : NULL, customWidth},
                        {"ivec:papersize_custom_height", customHeight},
                        {NULL, NULL}};
  g680_emit_with_adjustments(out, "SetConfiguration", config, firmwareAdjustments);
}

/* Encodes the laid-out page as PWG into a temporary file. Returns the file rewound, with its size. */
static FILE* encode_page_image(const G680Paper* p, const G680PageLayout* layout, const G680JobSettings* job,
                               const cups_page_header2_t* h, uint16_t* pixels, long* length) {
  FILE* image = g680_temporary_file();
  if (p->borderless) {
    g680_write_pwg_region(image, *h, pixels, h->cupsWidth, h->cupsHeight, layout->cropX, layout->cropY, layout->width,
                          layout->height);
  } else {
    g680_write_stapled_pwg_page(image, *h, pixels, layout->width, layout->height, job->stapleMargin, job->stapleSide);
  }
  *length = lseek(fileno(image), 0, SEEK_END);
  if (*length < 1800 || fseek(image, 0, SEEK_SET)) {
    g680_fail("cannot rewind encoded page");
  }
  return image;
}

/* Appends the SendData command followed by the encoded page bytes. */
static void append_send_data(FILE* pages, FILE* image, long length) {
  char bytes[32];
  snprintf(bytes, sizeof(bytes), "%ld", length);
  G680Field send[] = {{"ivec:format", "PWGRaster"}, {"ivec:datasize", bytes}, {NULL, NULL}};
  g680_emit(pages, "SendData", send);
  long position = ftell(pages);
  if (position < 0 || length > G680_MAX_JOB_BYTES - position) {
    g680_fail("job spool exceeds size limit");
  }
  g680_transfer(image, pages, (size_t)length);
}

void g680_encode_page(cups_raster_t* r, cups_page_header2_t* h, ppd_file_t* ppd, const G680JobSettings* job,
                      int pdfInput, FILE* pages, G680PageIndex* index) {
  index->offset = ftell(pages);
  const G680Media* media = page_media(h, job->media);
  G680Paper custom = {0};
  const G680Paper* p = g680_page_paper(ppd, h, media, &custom);
  int isCustom = p == &custom;
  int quality = page_quality(media, p, job);

  uint16_t* pixels = g680_read_rgb16(r, h);
  int gray = page_is_gray(ppd, h);
  // The custom PPD gives Quartz fixed side margins.
  if (isCustom) {
    g680_trim_custom_columns(p, h, pixels);
  }
  if (job->mirror) {
    g680_mirror_pixels16(pixels, h->cupsWidth, h->cupsHeight);
  }
  G680PageLayout layout = p->borderless ? g680_plan_borderless(p, job, h, &pixels, pdfInput) : g680_standard_layout(p);
  emit_page_configuration(pages, p, isCustom, &layout, job, media, page_adjustments(job->adjustments, gray), quality,
                          gray);
  index->configBytes = ftell(pages) - index->offset;

  long length;
  FILE* image = encode_page_image(p, &layout, job, h, pixels, &length);
  free(pixels);
  append_send_data(pages, image, length);
  fclose(image);
  index->totalBytes = ftell(pages) - index->offset;
}
