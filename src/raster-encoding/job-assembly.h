/* Wrapping encoded pages in StartJob/EndJob, with copies and collation. */

#ifndef G680_JOB_ASSEMBLY_H
#define G680_JOB_ASSEMBLY_H

#include <cups/cups.h>
#include <stddef.h>
#include <stdio.h>

#include "job-settings.h"
#include "page-encoder.h"

/* The encoded pages of a job, in raster order. */
typedef struct {
  FILE* file;
  G680PageIndex* index;
  unsigned count;
} G680PageSpool;

/* A complete job, rewound and ready for delivery. */
typedef struct {
  FILE* file;
  size_t size;
  unsigned impressions;
  char uuid[37];
} G680AssembledJob;

/* Wraps the encoded pages in StartJob/EndJob, repeating them for copies. */
G680AssembledJob g680_assemble_job(const G680PageSpool* spool, const char* jobName, const G680JobSettings* job,
                                   unsigned copies, int pdfInput, int optionCount, cups_option_t* options);

#endif
