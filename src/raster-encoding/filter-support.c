#include "filter-support.h"

#include <cups/cups.h>
#include <stdlib.h>
#include <unistd.h>

void g680_fail(const char* message) {
  fprintf(stderr, "ERROR: %s\n", message);
  exit(1);
}

volatile sig_atomic_t g680_cancelled;

volatile sig_atomic_t g680_renderer_pid;

void g680_cancel_job(int sig) {
  (void)sig;
  g680_cancelled = 1;
  if (g680_renderer_pid > 0) {
    kill(g680_renderer_pid, SIGTERM);
  }
}

void g680_fail_if_cancelled(void) {
  if (g680_cancelled) {
    g680_fail("job cancelled");
  }
}

FILE* g680_temporary_file(void) {
  char path[1024];
  int fd = cupsTempFd(path, sizeof(path));
  if (fd < 0) {
    g680_fail("cannot create CUPS temporary file");
  }
  unlink(path);
  FILE* f = fdopen(fd, "w+b");
  if (!f) {
    close(fd);
    g680_fail("cannot open temporary stream");
  }
  return f;
}

const char* g680_ppd_choice(ppd_file_t* ppd, const char* key, const char* fallback) {
  ppd_choice_t* c = ppdFindMarkedChoice(ppd, key);
  return c ? c->choice : fallback;
}

int g680_below_minimum_edge(long width, long height) {
  return width < G680_MIN_OUTPUT_EDGE || height < G680_MIN_OUTPUT_EDGE;
}

int g680_exceeds_page_limits(long width, long height) {
  return width > G680_MAX_PAGE_WIDTH || height > G680_MAX_PAGE_HEIGHT ||
         (size_t)width * height * G680_RGB16_BYTES_PER_PIXEL > G680_MAX_PAGE_BYTES;
}
