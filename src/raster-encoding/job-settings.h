/* Job-wide settings read from the queue PPD and the print options. */

#ifndef G680_JOB_SETTINGS_H
#define G680_JOB_SETTINGS_H

#include <cups/ppd.h>

#include "color-processing/image-adjustments.h"
#include "media-quality/g680-capabilities.h"

/* Job-wide settings read from the PPD and print options. */
typedef struct {
  const G680Media* media;
  char qualityStorage[PPD_MAX_NAME]; /* ppdMarkOption can change marked choices, so keep a copy. */
  const char* quality;
  const char* qualitySelection;
  int requestedQuality;
  G680Adjustments adjustments;
  const char* intent;
  const char* sharpness;
  const char* imageCorrection;
  const char* gap;
  const char* mismatch;
  const char* stapleSide;
  int stapleMargin;
  int extensionLevel;
  int mirror;
} G680JobSettings;

/* Replaces macOS AirPrint media carried over from another queue, then validates the options against the PPD.
 * Returns the new option count; `*options` may be reallocated. */
int g680_sanitize_options(ppd_file_t* ppd, int count, cups_option_t** options);

/* The PPD must already have the job options marked. `job` must stay at a fixed address because
 * `job->quality` points into it. */
void g680_read_job_settings(ppd_file_t* ppd, int optionCount, cups_option_t* options, G680JobSettings* job);

#endif
