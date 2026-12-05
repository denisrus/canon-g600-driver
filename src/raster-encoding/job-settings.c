#include "job-settings.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "filter-support.h"
#include "media-quality/print-option-compat.h"
#include "media-quality/quality-settings.h"

/* Reads a signed colour adjustment stored as P<n> or N<n>. */
static int adjustment(ppd_file_t* ppd, const char* key) {
  const char* s = g680_ppd_choice(ppd, key, "P0");
  char* end;
  if (s[0] != 'P' && s[0] != 'N') {
    g680_fail("invalid colour adjustment");
  }
  long value = strtol(s + 1, &end, 10);
  if (*end || value < 0 || value > 50) {
    g680_fail("colour adjustment is outside -50 to 50");
  }
  return s[0] == 'N' ? -(int)value : (int)value;
}

int g680_sanitize_options(ppd_file_t* ppd, int count, cups_option_t** options) {
  const char* selectedMedia = cupsGetOption("MediaType", count, *options);
  if (selectedMedia && g680_foreign_media(selectedMedia)) {
    ppd_option_t* media = ppdFindOption(ppd, "MediaType");
    const char* nativeDefault = media ? media->defchoice : "Plain";
    fprintf(stderr, "DEBUG: Ignoring foreign MediaType=%s; using native default %s.\n", selectedMedia, nativeDefault);
    count = cupsAddOption("MediaType", nativeDefault, count, options);
  }
  for (int i = 0; i < count; i++) {
    const cups_option_t* saved = &(*options)[i];
    ppd_option_t* option = ppdFindOption(ppd, saved->name);
    int isPageSize = !strcmp(saved->name, "PageSize") || !strcmp(saved->name, "PageRegion");
    int customPageSize = isPageSize && !strncmp(saved->value, "Custom", 6);
    if (option && !ppdFindChoice(option, saved->value) && !customPageSize) {
      fprintf(stderr, "DEBUG: Unsupported saved %s=%s.\n", saved->name, saved->value);
      g680_fail("Check the settings in Printer Options.");
    }
    if (!option && !strncmp(saved->name, "G680", 4)) {
      g680_fail("unknown G600 series printer option");
    }
  }
  return count;
}

/* Maps a PPD Off/Auto/On choice to the firmware's OFF/auto/ON. Disabled correction always means OFF. */
static const char* firmware_switch(const char* selection, int enabled) {
  if (!enabled || !strcmp(selection, "Off")) {
    return "OFF";
  }
  return !strcmp(selection, "On") ? "ON" : "auto";
}

static void read_quality_settings(ppd_file_t* ppd, G680JobSettings* job) {
  job->quality = g680_ppd_choice(ppd, "G680Quality", "High");
  job->qualitySelection = g680_ppd_choice(ppd, "G680QualityUI", "Auto");
  job->requestedQuality = g680_quality_number(job->quality);
  job->media = g680_find_media(g680_ppd_choice(ppd, "MediaType", "Plain"));
  if (!job->media) {
    g680_fail("unknown media selection");
  }
  // Apply media limits before checking PPD conflicts; page-specific limits follow per page.
  snprintf(job->qualityStorage, sizeof(job->qualityStorage), "%s", job->quality);
  job->quality = job->qualityStorage;
  int quality = g680_quality_resolve(job->media, 0, job->quality, job->qualitySelection);
  ppdMarkOption(ppd, "G680Quality", g680_quality_choice(quality));
}

static void read_color_settings(ppd_file_t* ppd, int optionCount, cups_option_t* options, G680JobSettings* job) {
  const char* colorCorrection = g680_ppd_choice(ppd, "G680ColorCorrection", "Auto");
  const char* matching = cupsGetOption("AP_ColorMatchingMode", optionCount, options);
  int vendorMatching = !matching || !strcmp(matching, "AP_VendorColorMatching");
  int manual = vendorMatching && strcmp(colorCorrection, "Off");
  job->intent = manual ? "correct" : "none";
  job->adjustments = (G680Adjustments){adjustment(ppd, "G680Cyan"),     adjustment(ppd, "G680Magenta"),
                                       adjustment(ppd, "G680Yellow"),   adjustment(ppd, "G680Brightness"),
                                       adjustment(ppd, "G680Contrast"), adjustment(ppd, "G680Tone")};
  job->sharpness = firmware_switch(g680_ppd_choice(ppd, "G680Sharpness", "Off"), manual);
  job->imageCorrection = firmware_switch(g680_ppd_choice(ppd, "G680ImageCorrection", "Off"), manual);
  if (!manual && !g680_adjustments_neutral(job->adjustments)) {
    fprintf(stderr, "DEBUG: ColorSync/application matching bypasses manual colour controls.\n");
    memset(&job->adjustments, 0, sizeof(job->adjustments));
  }
}

static void read_page_processing_settings(ppd_file_t* ppd, G680JobSettings* job) {
  const char* level = g680_ppd_choice(ppd, "G680BorderlessLevel", "2");
  if (strlen(level) != 1 || level[0] < '0' || level[0] > '3') {
    g680_fail("invalid borderless extension level");
  }
  job->extensionLevel = level[0] - '0';
  job->mirror = !strcmp(g680_ppd_choice(ppd, "G680Mirror", "False"), "True");
  job->stapleMargin = atoi(g680_ppd_choice(ppd, "G680StapleMargin", "0"));
  job->stapleSide = g680_ppd_choice(ppd, "G680StapleSide", "Left");
  job->gap = !strcmp(g680_ppd_choice(ppd, "G680PaperGap", "Auto"), "Wide") ? "wide" : "auto";
  job->mismatch = !strcmp(g680_ppd_choice(ppd, "G680MismatchMode", "None"), "Auto") ? "auto" : "none";
}

void g680_read_job_settings(ppd_file_t* ppd, int optionCount, cups_option_t* options, G680JobSettings* job) {
  read_quality_settings(ppd, job);
  read_color_settings(ppd, optionCount, options, job);
  read_page_processing_settings(ppd, job);
}
