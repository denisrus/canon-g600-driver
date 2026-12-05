/* Shared by the raster filter modules: fatal errors, job cancellation, temporary
 * files, PPD choices and the page size limits. */

#ifndef G680_FILTER_SUPPORT_H
#define G680_FILTER_SUPPORT_H

#include <cups/ppd.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>

/* Size limits. Pages are 600 dpi; paper geometry is in hundredths of a millimetre. */
#define G680_MAX_JOB_BYTES (8L * 1024 * 1024 * 1024)
#define G680_MAX_PAGES 10000
/* Largest page the printer accepts at 600 dpi, and the memory budget for one decoded page. */
#define G680_MAX_PAGE_WIDTH 6000
#define G680_MAX_PAGE_HEIGHT 30000
#define G680_MAX_PAGE_BYTES ((size_t)1024 * 1024 * 1024)
#define G680_RGB16_BYTES_PER_PIXEL 6
#define G680_MIN_OUTPUT_EDGE 16

/* Reports a CUPS ERROR line and exits. Every unrecoverable filter error ends here. */
void g680_fail(const char* message) __attribute__((noreturn));

/* Set by SIGTERM/SIGINT. Long loops check it through g680_fail_if_cancelled. */
extern volatile sig_atomic_t g680_cancelled;

/* The running Quartz renderer, which cancellation also stops; 0 when none. */
extern volatile sig_atomic_t g680_renderer_pid;

/* Signal handler: marks the job cancelled and stops the renderer. */
void g680_cancel_job(int sig);

/* Ends the filter with "job cancelled" once a cancellation signal arrived. */
void g680_fail_if_cancelled(void);

/* Opens an unlinked CUPS temporary file for reading and writing. */
FILE* g680_temporary_file(void);

/* The marked choice of PPD option `key`, or `fallback`. */
const char* g680_ppd_choice(ppd_file_t* ppd, const char* key, const char* fallback);

/* Whether either output edge is shorter than the printer accepts. */
int g680_below_minimum_edge(long width, long height);

/* Whether a page is wider, taller or larger in RGB16 than the printer and memory budget allow. */
int g680_exceeds_page_limits(long width, long height);

#endif
