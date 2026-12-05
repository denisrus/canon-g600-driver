/* Native macOS CUPS raster filter. The system Quartz renderer handles
 * ColorSync. This filter never opens a network connection and emits a complete
 * spool job.
 *
 * Pipeline, one module per stage:
 *   job-settings    options -> job settings
 *   quartz-render   PDF -> Quartz raster (other input is already raster)
 *   raster-input    raster pages -> RGB16
 *   page-encoder    paper geometry, PWG encoding and page commands
 *   job-assembly    StartJob/EndJob, copies and collation
 *   job-delivery    streaming to the backend while reporting USB status
 */

#include <cups/cups.h>
#include <cups/ppd.h>
#include <cups/raster.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "filter-support.h"
#include "job-assembly.h"
#include "job-delivery.h"
#include "job-settings.h"
#include "page-encoder.h"
#include "quartz-render.h"
#include "raster-input.h"
#include "supplies-status/usb-status.h"

static void install_signal_handlers(void) {
  signal(SIGTERM, g680_cancel_job);
  signal(SIGINT, g680_cancel_job);
  signal(SIGPIPE, SIG_IGN);
}

static unsigned parse_copies(const char* text) {
  char* end;
  long copies = strtol(text, &end, 10);
  if (*end || copies < 1 || copies > 999) {
    g680_fail("invalid copy count");
  }
  return (unsigned)copies;
}

/* Opens the queue's PPD and marks its defaults and the validated job options. */
static ppd_file_t* open_job_ppd(const char* path, const char* optionText, int* optionCount, cups_option_t** options) {
  ppd_file_t* ppd = path ? ppdOpenFile(path) : NULL;
  if (!ppd) {
    g680_fail("cannot load installed G600 series PPD");
  }
  ppdMarkDefaults(ppd);
  *options = NULL;
  *optionCount = cupsParseOptions(optionText, 0, options);
  *optionCount = g680_sanitize_options(ppd, *optionCount, options);
  cupsMarkOptions(ppd, *optionCount, *options);
  return ppd;
}

/* Reads every raster page into a page spool. */
static G680PageSpool encode_pages(G680RasterInput* input, ppd_file_t* ppd, const G680JobSettings* job, int pdfInput) {
  cups_raster_t* r = cupsRasterOpenIO(g680_raster_read, input, CUPS_RASTER_READ);
  if (!r) {
    g680_fail("cannot open raster decoder");
  }
  G680PageSpool spool = {.file = g680_temporary_file(), .index = calloc(G680_MAX_PAGES, sizeof(G680PageIndex))};
  if (!spool.index) {
    g680_fail("out of memory for page index");
  }
  cups_page_header2_t header;
  while (cupsRasterReadHeader2(r, &header)) {
    if (spool.count >= G680_MAX_PAGES) {
      g680_fail("too many pages");
    }
    g680_encode_page(r, &header, ppd, job, pdfInput, spool.file, &spool.index[spool.count]);
    spool.count++;
  }
  const char* error = cupsRasterErrorString();
  if (error && *error) {
    g680_fail(error);
  }
  if (!spool.count || g680_cancelled) {
    g680_fail("empty or cancelled job");
  }
  cupsRasterClose(r);
  return spool;
}

int main(int argc, char** argv) {
  if (argc != 6 && argc != 7) {
    fprintf(stderr, "Usage: g680-raster job user title copies options [file]\n");
    return 1;
  }
  install_signal_handlers();
  unsigned copies = parse_copies(argv[4]);

  const char* ppdPath = getenv("PPD");
  int optionCount;
  cups_option_t* options;
  ppd_file_t* ppd = open_job_ppd(ppdPath, argv[5], &optionCount, &options);
  G680JobSettings job;
  g680_read_job_settings(ppd, optionCount, options, &job);

  int fd = argc == 7 ? open(argv[6], O_RDONLY) : STDIN_FILENO;
  if (fd < 0) {
    g680_fail("cannot open input raster");
  }
  G680RasterInput input = {.fd = fd};
  g680_input_prefix(fd, input.prefix);
  int pdfInput = !memcmp(input.prefix, "%PDF", 4);
  if (pdfInput) {
    if (ppdConflicts(ppd)) {
      g680_fail("paper and media selections conflict");
    }
    input.fd = g680_render_pdf(fd, input.prefix, ppdPath, job.extensionLevel, optionCount, options, argv);
    g680_input_prefix(input.fd, input.prefix);
  }

  G680PageSpool pages = encode_pages(&input, ppd, &job, pdfInput);
  if (pdfInput) {
    g680_finish_renderer(input.fd);
  }
  if (argc == 7) {
    close(fd);
  }

  G680AssembledJob output = g680_assemble_job(&pages, argv[3], &job, copies, pdfInput, optionCount, options);
  fprintf(stderr, "DEBUG: Sending data to printer.\n");
  G680USBStatus usb_status = {.job_uuid = output.uuid, .pages = (int)output.impressions};
  const char* uri = getenv("DEVICE_URI");
  g680_usb_status_open(&usb_status, uri);
  g680_deliver_job(output.file, output.size, &usb_status, uri);
  fclose(output.file);
  fclose(pages.file);
  int jobFailed = g680_usb_status_wait_for_job(&usb_status, &g680_cancelled);
  free(pages.index);
  cupsFreeOptions(optionCount, options);
  ppdClose(ppd);
  return g680_cancelled || jobFailed ? 1 : 0;
}
