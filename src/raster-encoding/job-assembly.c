#include "job-assembly.h"

#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <uuid/uuid.h>

#include "filter-support.h"
#include "ivec-commands.h"

static void emit_job_start(FILE* output, const char* jobName, const G680JobSettings* job, const char* uuid) {
  G680Field start[] = {{"ivec:bidi", "0"},
                       {"vcn:forcepmdetection", "OFF"},
                       {"ivec:jobname", jobName},
                       {"ivec:username", ""},
                       {"ivec:computername", ""},
                       {"ivec:job_description", uuid},
                       {"vcn:host_environment", "mac"},
                       {NULL, NULL}};
  time_t now = time(NULL);
  struct tm local;
  char datetime[15];
  if (!localtime_r(&now, &local) || !strftime(datetime, sizeof(datetime), "%Y%m%d%H%M%S", &local)) {
    g680_fail("cannot format job time");
  }
  g680_emit(output, "StartJob", start);
  G680Field jobConfiguration[] = {{"ivec:mismatch_mode", job->mismatch}, {"ivec:datetime", datetime}, {NULL, NULL}};
  g680_emit(output, "SetJobConfiguration", jobConfiguration);
}

/* Quartz expands PDF copies, including raster passed on by an upstream PDF filter. Original raster
 * documents have no such rendering stage, so their copies are repeated here. */
static unsigned copy_repeats(int pdfInput, unsigned copies) {
  const char* sourceType = getenv("CONTENT_TYPE");
  return !pdfInput && sourceType && !strcmp(sourceType, "application/vnd.cups-raster") ? copies : 1;
}

static int uncollated_copies(int optionCount, cups_option_t* options) {
  const char* collate = cupsGetOption("Collate", optionCount, options);
  if (collate) {
    return !strcasecmp(collate, "false");
  }
  const char* handling = cupsGetOption("multiple-document-handling", optionCount, options);
  return handling && !strcmp(handling, "separate-documents-uncollated-copies");
}

/* Copies one spooled page to `output`, inserting the page-sequencing command after its configuration. */
static void emit_impression(FILE* output, FILE* pages, const G680PageIndex* page, int hasNextPage) {
  if (fseek(pages, page->offset, SEEK_SET)) {
    g680_fail("cannot rewind job");
  }
  g680_transfer(pages, output, page->configBytes);
  G680Field pageSettings[] = {
      {"vcn:ijoperation", "SetPageConfiguration"}, {"vcn:nextpage", hasNextPage ? "ON" : "OFF"}, {NULL, NULL}};
  g680_emit(output, "VendorCmd", pageSettings);
  g680_transfer(pages, output, page->totalBytes - page->configBytes);
}

static void emit_job_end(FILE* output, unsigned impressions) {
  char count[32];
  snprintf(count, sizeof(count), "%u", impressions);
  G680Field endFields[] = {{"ivec:impression_num", count}, {NULL, NULL}};
  g680_emit(output, "EndJob", endFields);
}

/* Rewinds the finished job and records its size. */
static void finish_job(G680AssembledJob* job) {
  if (fflush(job->file)) {
    g680_fail("cannot finish job spool");
  }
  long total = ftell(job->file);
  if (total > G680_MAX_JOB_BYTES) {
    g680_fail("complete job exceeds spool limit");
  }
  if (total < 0 || fseek(job->file, 0, SEEK_SET)) {
    g680_fail("cannot rewind complete job");
  }
  job->size = (size_t)total;
}

G680AssembledJob g680_assemble_job(const G680PageSpool* spool, const char* jobName, const G680JobSettings* job,
                                   unsigned copies, int pdfInput, int optionCount, cups_option_t* options) {
  if (fflush(spool->file)) {
    g680_fail("cannot finish page spool");
  }
  long pageBytes = ftell(spool->file);
  G680AssembledJob result = {.file = g680_temporary_file()};
  uuid_t id;
  uuid_generate_random(id);
  uuid_unparse_lower(id, result.uuid);
  emit_job_start(result.file, jobName, job, result.uuid);

  unsigned repeats = copy_repeats(pdfInput, copies);
  unsigned impressions = spool->count * repeats;
  if (impressions > G680_MAX_PAGES || pageBytes < 0 || pageBytes > G680_MAX_JOB_BYTES / repeats) {
    g680_fail("expanded job exceeds spool limit");
  }
  int uncollated = uncollated_copies(optionCount, options);
  for (unsigned impression = 0; impression < impressions; impression++) {
    unsigned page = uncollated ? impression / repeats : impression % spool->count;
    g680_fail_if_cancelled();
    emit_impression(result.file, spool->file, &spool->index[page], impression + 1 < impressions);
    fprintf(stderr, "DEBUG: Prepared page %u; printer monitoring owns completion accounting.\n", impression + 1);
  }
  emit_job_end(result.file, impressions);
  finish_job(&result);
  result.impressions = impressions;
  return result;
}
