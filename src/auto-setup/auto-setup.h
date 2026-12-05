/* Private to the auto-setup tool: its modules and the entry point that auto-setup-main.c
 * and the USB fixture test call. */

#ifndef G680_AUTO_SETUP_H
#define G680_AUTO_SETUP_H

#include <cups/ipp.h>
#include <cups/ppd.h>

/* What the configured PPD records about the device. Any field may be NULL. */
typedef struct {
  const char* uri;
  int system_ipp;
  const char* model;
  const char* serial;
  const char* uuid;
  const char* paper;
  const char* media;
} G600DeviceConfiguration;

/* What the printer reported about itself. */
typedef struct {
  char label[80];
  char serial[128];
} G600PrinterIdentity;

/* Validates the device URI. `*system_ipp` reports whether Apple's IPP backend serves it. */
int g600_valid_device_uri(const char* uri, int* system_ipp);

/* The single text, name, keyword or URI value of a printer attribute, or NULL. */
const char* g600_text_attribute(ipp_t* response, const char* name);

/* Returns the G600-family model named as a whole word in `text`, or NULL. */
const char* g600_model_in(const char* text);

/* Works out the G600-family model, label and serial number from the IPP response.
 * Returns 0 when the device does not identify as a Canon G600-family printer. */
int g600_identify_printer(ipp_t* response, const char* uri, G600PrinterIdentity* identity);

/* The native paper of the printer's default media, by keyword or by media-col dimensions. */
const char* g600_paper_default(ipp_t* response);

/* The native media choice of the printer's default media type, or NULL. */
const char* g600_media_default(ipp_t* response);

/* Copies the unmodified PPD source to stdout. Returns 0 on success. */
int g600_write_original_ppd(void);

/* SIGALRM handler: emits the unmodified PPD using only async-signal-safe calls. */
void g600_fallback_timeout(int signal_number);

/* Writes the configured PPD to stdout. Returns 0 on success. */
int g600_write_configured_ppd(ppd_file_t* ppd, G600DeviceConfiguration device);

/* Loads the driver's PPD source into `original`. Returns 0 on success. */
int g600_load_source_ppd(const char* path);

/* Whether the PPD is this driver's own G600 PPD. cupsFilter's spec contains the complete
 * MIME/cost/path, so check the parsed model plus our exact filter declaration in the source. */
int g600_is_native_ppd(ppd_file_t* ppd);

/* Runs the tool: argv is the device URI and the input PPD. Returns the exit status. */
int g600_auto_setup(int argc, char** argv);

/* Frees the PPD source that g600_load_source_ppd read. */
void g600_release_source_ppd(void);

#endif
