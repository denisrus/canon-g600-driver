#ifndef G680_USB_STATUS_H
#define G680_USB_STATUS_H
#include <signal.h>
#include <stddef.h>

typedef struct {
  char frame[32768];
  size_t length;
  const char* job_uuid;
  int pages, printed, active_job, terminal_job;
  int connected, supplies_known, reasons, levels[7]; /* levels: six inks, then maintenance cartridge. */
  double last_snapshot;
  char message[128];
} G680USBStatus;

/* CUPS owns the raw USB device. Status uses only its side and back channels. */
int g680_usb_status_open(G680USBStatus* status, const char* uri);
void g680_usb_status_poll(G680USBStatus* status, int wait_ms);
void g680_usb_status_wait_for_supply(G680USBStatus* status, const volatile sig_atomic_t* canceled);
/* Returns nonzero for a confirmed failed, canceled or incomplete job; unavailable status is not a failure. */
int g680_usb_status_wait_for_job(G680USBStatus* status, const volatile sig_atomic_t* canceled);
#endif
