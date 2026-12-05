/* The driver's PPD source and the device-configured copy written to stdout. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "auto-setup.h"

/* The driver's PPD source, copied to stdout unchanged when the printer cannot be configured. */
static char* original;

static size_t original_length;

int g600_write_original_ppd(void) { return fwrite(original, 1, original_length, stdout) != original_length; }

void g600_fallback_timeout(int signal_number) {
  (void)signal_number;
  const char message[] = "WARNING: Auto-setup timed out; using the native G600 defaults.\n";
  write(STDERR_FILENO, message, sizeof(message) - 1);
  size_t offset = 0;
  while (offset < original_length) {
    ssize_t n = write(STDOUT_FILENO, original + offset, original_length - offset);
    if (n <= 0) {
      _exit(1);
    }
    offset += (size_t)n;
  }
  _exit(0);
}

/* Whether `value` can be embedded in a quoted PPD string. */
static int safe_value(const char* value, size_t maximum) {
  if (!value || !*value || strlen(value) > maximum) {
    return 0;
  }
  for (const unsigned char* p = (const unsigned char*)value; *p; p++) {
    if (*p < 32 || *p > 126 || *p == '"' || *p == '\\' || *p == '<' || *p == '>') {
      return 0;
    }
  }
  return 1;
}

/* Whether the `length`-byte line is the `*key:` main keyword line. */
static int begins(const char* line, size_t length, const char* key) {
  size_t n = strlen(key);
  return length > n + 1 && *line == '*' && !memcmp(line + 1, key, n) && line[n + 1] == ':';
}

static int is_metadata_line(const char* line, size_t n) {
  return begins(line, n, "G600AutoSetupVersion") || begins(line, n, "G600DeviceURI") ||
         begins(line, n, "G600ReportedModel") || begins(line, n, "G600PrinterSerialNumber") ||
         begins(line, n, "G600PrinterUUID");
}

static int is_default_paper_line(const char* line, size_t n) {
  return begins(line, n, "DefaultPageSize") || begins(line, n, "DefaultPageRegion") ||
         begins(line, n, "DefaultImageableArea") || begins(line, n, "DefaultPaperDimension");
}

/* Keeps a reported default only when the PPD offers it as a choice of `option`. */
static const char* offered_choice(ppd_file_t* ppd, const char* option, const char* choice) {
  ppd_option_t* found = choice ? ppdFindOption(ppd, option) : NULL;
  return found && ppdFindChoice(found, choice) ? choice : NULL;
}

/* Writes one source line, replacing the lines that carry device identity, transport and defaults.
 * The previous metadata lines are dropped; append_metadata writes their replacements. */
static void write_ppd_line(FILE* file, ppd_file_t* ppd, const char* line, size_t n,
                           const G600DeviceConfiguration* device) {
  if (begins(line, n, "cupsIPPSupplies")) {
    fprintf(file, "*cupsIPPSupplies: %s\n", device->system_ipp ? "True" : "False");
  } else if (device->model && begins(line, n, "ShortNickName")) {
    fprintf(file, "*ShortNickName: \"%s\"\n", device->model);
  } else if (device->model && begins(line, n, "NickName")) {
    ppd_attr_t* version = ppdFindAttr(ppd, "FileVersion", NULL);
    fprintf(file, "*NickName: \"%s %s (Native)\"\n", device->model,
            version && safe_value(version->value, 32) ? version->value : "");
  } else if (is_metadata_line(line, n)) {
    return;
  } else if (device->paper && is_default_paper_line(line, n)) {
    const char* colon = memchr(line, ':', n);
    fprintf(file, "%.*s: %s\n", (int)(colon - line), line, device->paper);
  } else if (device->media && begins(line, n, "DefaultMediaType")) {
    fprintf(file, "*DefaultMediaType: %s\n", device->media);
  } else {
    fwrite(line, 1, n, file);
    fputc('\n', file);
  }
}

static void append_metadata(FILE* file, const G600DeviceConfiguration* device) {
  fprintf(file, "*G600AutoSetupVersion: \"1\"\n");
  /* Metadata is optional when a URI exceeds a conservative PPD line limit. */
  if (safe_value(device->uri, 220)) {
    fprintf(file, "*G600DeviceURI: \"%s\"\n", device->uri);
  }
  if (safe_value(device->model, 80)) {
    fprintf(file, "*G600ReportedModel: \"%s\"\n", device->model);
  }
  if (safe_value(device->serial, 64)) {
    fprintf(file, "*G600PrinterSerialNumber: \"%s\"\n", device->serial);
  }
  if (safe_value(device->uuid, 128)) {
    fprintf(file, "*G600PrinterUUID: \"%s\"\n", device->uuid);
  }
}

int g600_write_configured_ppd(ppd_file_t* ppd, G600DeviceConfiguration device) {
  char* output = NULL;
  size_t length = 0;
  FILE* file = open_memstream(&output, &length);
  if (!file) {
    return 1;
  }
  /* A PPD already configured by this hook may contain user-edited defaults.
   * Refresh identity/transport metadata without resetting those preferences. */
  if (ppdFindAttr(ppd, "G600AutoSetupVersion", NULL)) {
    device.paper = device.media = NULL;
  }
  device.paper = offered_choice(ppd, "PageSize", device.paper);
  device.media = offered_choice(ppd, "MediaType", device.media);
  for (const char* line = original; *line;) {
    const char* end = strchr(line, '\n');
    if (!end) {
      end = line + strlen(line);
    }
    write_ppd_line(file, ppd, line, (size_t)(end - line), &device);
    line = *end ? end + 1 : end;
  }
  append_metadata(file, &device);
  int failed = ferror(file);
  if (fclose(file)) {
    failed = 1;
  }
  if (!failed && fwrite(output, 1, length, stdout) != length) {
    failed = 1;
  }
  free(output);
  return failed || fflush(stdout) ? 1 : 0;
}

int g600_load_source_ppd(const char* path) {
  FILE* input = fopen(path, "rb");
  struct stat info;
  if (!input || fstat(fileno(input), &info) || !S_ISREG(info.st_mode) || info.st_size < 1 ||
      info.st_size > 1024 * 1024) {
    if (input) {
      fclose(input);
    }
    fputs("ERROR: Cannot read the native driver PPD.\n", stderr);
    return 1;
  }
  original_length = (size_t)info.st_size;
  original = calloc(original_length + 1, 1);
  if (!original || fread(original, 1, original_length, input) != original_length ||
      memchr(original, 0, original_length)) {
    fclose(input);
    free(original);
    original = NULL;
    return 1;
  }
  fclose(input);
  return 0;
}

int g600_is_native_ppd(ppd_file_t* ppd) {
  return ppd && ppd->modelname && !strcmp(ppd->modelname, "Canon G600 series") &&
         strstr(original,
                "*cupsFilter: \"application/pdf 0 "
                "/Library/Printers/G680Native/filter/g680-raster\"");
}

void g600_release_source_ppd(void) {
  free(original);
  original = NULL;
  original_length = 0;
}
