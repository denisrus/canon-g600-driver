/* ReportLevels for the CUPS command filter. */
#include <ctype.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "usb-status.h"

static int valid_command(FILE* input) {
  char data[8193];
  size_t length = fread(data, 1, sizeof(data) - 1, input);
  if (ferror(input) || !feof(input) || memchr(data, 0, length)) {
    return 0;
  }
  data[length] = 0;
  char *save, *line = strtok_r(data, "\n", &save);
  if (!line) {
    return 0;
  }
  line[strcspn(line, "\r")] = 0;
  if (strcmp(line, "#CUPS-COMMAND")) {
    return 0;
  }
  int count = 0;
  while ((line = strtok_r(NULL, "\n", &save))) {
    while (isspace((unsigned char)*line)) {
      line++;
    }
    size_t n = strlen(line);
    while (n && isspace((unsigned char)line[n - 1])) {
      line[--n] = 0;
    }
    if (!n || *line == '#') {
      continue;
    }
    if (strcasecmp(line, "ReportLevels") || ++count != 1) {
      return 0;
    }
  }
  return count == 1;
}

static void unavailable(void) {
  /* The observed G600 exposes six inks and one maintenance cartridge. Never
   * keep displaying the last successful percentages after a failed refresh. */
  fputs(
      "ATTR: marker-levels=-1,-1,-1,-1,-1,-1,-1\n"
      "ATTR: marker-message='Supply information unavailable. Check the printer "
      "connection.'\n"
      "WARNING: Supply information unavailable. Check the printer "
      "connection.\n",
      stderr);
}

static int read_command(int argc, char** argv) {
  if (argc != 6 && argc != 7) {
    return 0;
  }
  FILE* input = argc == 7 ? fopen(argv[6], "rb") : stdin;
  int valid = input && valid_command(input);
  if (input && input != stdin) {
    fclose(input);
  }
  if (!valid) {
    fputs(
        "DEBUG: Only a CUPS ReportLevels command is supported.\n"
        "ERROR: Unable to read supply information.\n",
        stderr);
  }
  return valid;
}

static volatile sig_atomic_t canceled;
static void stop(int sig) {
  (void)sig;
  canceled = 1;
}

int main(int argc, char** argv) {
  signal(SIGPIPE, SIG_IGN);
  signal(SIGTERM, stop);
  signal(SIGINT, stop);
  if (argc == 2 && !strcmp(argv[1], "--help")) {
    puts("G600 series CUPS ReportLevels command filter.");
    return 0;
  }
  if (!read_command(argc, argv)) {
    return 1;
  }
  const char* device = getenv("DEVICE_URI");
  if (device && (!strncmp(device, "dnssd://", 8) || !strncmp(device, "ipp://", 6) || !strncmp(device, "ipps://", 7) ||
                 !strncmp(device, "ippusb://", 9))) {
    /* As in Canon's PRO-200S driver, a NUL-only document lets Apple's IPP
     * backend poll marker attributes when cupsIPPSupplies is enabled. */
    fputs(
        "ATTR: marker-levels=-1,-1,-1,-1,-1,-1,-1\n"
        "INFO: Reading supply information.\n",
        stderr);
    return fputc(0, stdout) == EOF || fflush(stdout) ? 1 : 0;
  }
  G680USBStatus status = {0};
  if (g680_usb_status_open(&status, device)) {
    g680_usb_status_wait_for_supply(&status, &canceled);
  }
  if (canceled) {
    return 1;
  }
  // A queue without an IPP backend cannot use the IPP refresh document.
  if (!status.supplies_known) {
    unavailable();
  }
  return 0;
}
