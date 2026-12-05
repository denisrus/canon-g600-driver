#include "quartz-render.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "borderless.h"
#include "filter-support.h"
#include "paper-geometry.h"
#include "raster-input.h"

extern char** environ;

#define G680_QUARTZ_RENDERER "/usr/libexec/cups/filter/cgpdftoraster"

#define G680_MAX_PDF_BYTES (8ULL * 1024 * 1024 * 1024)

static char g680_job_ppd[1024];

static void g680_remove_job_ppd(void) {
  if (g680_job_ppd[0]) {
    unlink(g680_job_ppd);
    g680_job_ppd[0] = 0;
  }
}

/* Returns the paper a *PageSize or *PageRegion PPD line declares, or NULL for any other line. */
static const G680Paper* g680_ppd_line_paper(const char* line) {
  const char* start = !strncmp(line, "*PageSize ", 10)     ? line + 10
                      : !strncmp(line, "*PageRegion ", 12) ? line + 12
                                                           : NULL;
  if (!start) {
    return NULL;
  }
  size_t length = strcspn(start, "/: \t\r\n");
  char key[PPD_MAX_NAME];
  if (!length || length >= sizeof(key)) {
    return NULL;
  }
  memcpy(key, start, length);
  key[length] = 0;
  return g680_find_paper(key);
}

/* Writes the PPD line with its page device code replaced by the native paper size and, for
 * borderless papers, the uniform overscan factor of the extension level. */
static void g680_write_page_device(FILE* output, const char* line, const char* code, const G680Paper* p, int level) {
  double scale = p->borderless ? g680_borderless_plan(p, level).scale : 1;
  fprintf(output,
          "%.*s\"<</PageSize[%.3f %.3f]/ImagingBBox "
          "null/cupsBorderlessScalingFactor %.10f>>setpagedevice\"\n",
          (int)(code + 2 - line), line, p->width * 72.0 / 2540, p->height * 72.0 / 2540, scale);
}

/* Copies the queue PPD to a temporary job PPD that gives Quartz the native page geometry. */
static void g680_make_job_ppd(const char* source, int level) {
  int fd = cupsTempFd(g680_job_ppd, sizeof(g680_job_ppd));
  if (fd < 0) {
    g680_fail("cannot create rendering PPD");
  }
  atexit(g680_remove_job_ppd);
  FILE *output = fdopen(fd, "w"), *input = fopen(source, "r");
  if (!output || !input) {
    g680_fail("cannot open rendering PPD");
  }
  char* line = NULL;
  size_t capacity = 0;
  while (getline(&line, &capacity, input) >= 0) {
    const G680Paper* p = g680_ppd_line_paper(line);
    char* code = p ? strstr(line, ": \"") : NULL;
    if (code) {
      g680_write_page_device(output, line, code, p, level);
    } else if (fputs(line, output) == EOF) {
      g680_fail("cannot write rendering PPD");
    }
  }
  if (ferror(input)) {
    g680_fail("cannot read rendering PPD");
  }
  if (ferror(output)) {
    g680_fail("cannot write rendering PPD");
  }
  free(line);
  fclose(input);
  if (fclose(output)) {
    g680_fail("cannot finish rendering PPD");
  }
}

/* Appends `name="value" ` with quotes and backslashes escaped. Returns the new end of `out`. */
static char* g680_append_option(char* out, const cups_option_t* option) {
  size_t length = strlen(option->name);
  memcpy(out, option->name, length);
  out += length;
  *out++ = '=';
  *out++ = '"';
  for (const char* value = option->value; *value; value++) {
    if (*value == '"' || *value == '\\') {
      *out++ = '\\';
    }
    *out++ = *value;
  }
  *out++ = '"';
  *out++ = ' ';
  return out;
}

/* Serializes the job options for cgpdftoraster. The caller frees the result. */
static char* g680_quartz_options(int count, cups_option_t* options) {
  size_t bytes = 1;
  for (int i = 0; i < count; i++) {
    bytes += strlen(options[i].name) + 2 * strlen(options[i].value) + 6;
  }
  if (bytes > 1024 * 1024) {
    g680_fail("rendering options exceed limit");
  }
  char* result = malloc(bytes);
  if (!result) {
    g680_fail("out of memory for rendering options");
  }
  char* out = result;
  for (int i = 0; i < count; i++) {
    // Per-page factors come from our job PPD, including mixed-size PDFs.
    // An inherited global factor must not override that geometry.
    if (strcmp(options[i].name, "cupsBorderlessScalingFactor")) {
      out = g680_append_option(out, &options[i]);
    }
  }
  *out = 0;
  return result;
}

/* Returns this process's environment with PPD pointing at the job PPD. The array borrows the
 * strings in `environ`; the caller frees the array and `*ppdEntry`. */
static char** g680_quartz_environment(char** ppdEntry) {
  size_t envCount = 0;
  while (environ[envCount]) {
    envCount++;
  }
  char** environment = calloc(envCount + 2, sizeof(char*));
  *ppdEntry = malloc(strlen(g680_job_ppd) + 5);
  if (!environment || !*ppdEntry) {
    g680_fail("out of memory for Quartz environment");
  }
  sprintf(*ppdEntry, "PPD=%s", g680_job_ppd);
  size_t at = 0;
  for (size_t i = 0; i < envCount; i++) {
    if (strncmp(environ[i], "PPD=", 4)) {
      environment[at++] = environ[i];
    }
  }
  environment[at] = *ppdEntry;
  return environment;
}

/* Copies the whole PDF document, including the consumed prefix, to a rewound temporary file. */
static FILE* g680_spool_pdf(int fd, const unsigned char prefix[4]) {
  FILE* pdf = g680_temporary_file();
  if (fwrite(prefix, 1, 4, pdf) != 4) {
    g680_fail("cannot spool PDF");
  }
  unsigned char buffer[65536];
  uint64_t bytes = 4;
  for (;;) {
    g680_fail_if_cancelled();
    ssize_t size = g680_read_input(fd, buffer, sizeof(buffer));
    if (size < 0) {
      g680_fail(g680_cancelled ? "job cancelled" : "cannot read PDF");
    }
    if (!size) {
      break;
    }
    bytes += (uint64_t)size;
    if (bytes > G680_MAX_PDF_BYTES) {
      g680_fail("PDF exceeds spool limit");
    }
    if (fwrite(buffer, 1, (size_t)size, pdf) != (size_t)size) {
      g680_fail("cannot spool PDF");
    }
  }
  if (fflush(pdf) || fseek(pdf, 0, SEEK_SET)) {
    g680_fail("cannot rewind PDF");
  }
  return pdf;
}

static void g680_stop_renderer(void) {
  if (g680_renderer_pid > 0) {
    kill(g680_renderer_pid, SIGKILL);
    while (waitpid(g680_renderer_pid, NULL, 0) < 0 && errno == EINTR) {
    }
    g680_renderer_pid = 0;
  }
}

/* Starts the Quartz renderer reading `pdf` and returns the read end of its raster output. */
static int g680_spawn_quartz(FILE* pdf, char* const arguments[], char* const environment[]) {
  int stream[2];
  if (pipe(stream)) {
    g680_fail("cannot create Quartz raster pipe");
  }
  fcntl(stream[0], F_SETFD, FD_CLOEXEC);
  fcntl(stream[1], F_SETFD, FD_CLOEXEC);
  posix_spawn_file_actions_t actions;
  if (posix_spawn_file_actions_init(&actions) ||
      posix_spawn_file_actions_adddup2(&actions, fileno(pdf), STDIN_FILENO) ||
      posix_spawn_file_actions_adddup2(&actions, stream[1], STDOUT_FILENO)) {
    g680_fail("cannot prepare Quartz renderer");
  }
  fprintf(stderr, "DEBUG: Preparing to print.\n");
  fprintf(stderr, "DEBUG: Rendering PDF with Quartz using native uniform page geometry.\n");
  pid_t child;
  int status = posix_spawn(&child, arguments[0], &actions, NULL, arguments, environment);
  posix_spawn_file_actions_destroy(&actions);
  if (status) {
    g680_fail("cannot start Quartz PDF renderer");
  }
  close(stream[1]);
  g680_renderer_pid = child;
  atexit(g680_stop_renderer);
  return stream[0];
}

int g680_render_pdf(int fd, const unsigned char prefix[4], const char* ppdpath, int level, int count,
                    cups_option_t* options, char** argv) {
  FILE* pdf = g680_spool_pdf(fd, prefix);
  g680_make_job_ppd(ppdpath, level);
  char* optionString = g680_quartz_options(count, options);
  char* arguments[] = {G680_QUARTZ_RENDERER, argv[1], argv[2], argv[3], argv[4], optionString, NULL};
  char* ppdEntry;
  char** environment = g680_quartz_environment(&ppdEntry);
  int stream = g680_spawn_quartz(pdf, arguments, environment);
  free(environment);
  free(ppdEntry);
  free(optionString);
  fclose(pdf);
  g680_fail_if_cancelled();
  return stream;
}

void g680_finish_renderer(int stream) {
  close(stream);
  int status;
  pid_t result;
  do {
    result = waitpid(g680_renderer_pid, &status, 0);
  } while (result < 0 && errno == EINTR);
  g680_renderer_pid = 0;
  g680_remove_job_ppd();
  if (result < 0 || g680_cancelled || !WIFEXITED(status) || WEXITSTATUS(status)) {
    g680_fail("Quartz PDF rendering failed or was cancelled");
  }
}
