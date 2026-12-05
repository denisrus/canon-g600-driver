/* Reading the job input: cancellable reads, and decoding CUPS raster pages to RGB16. */

#ifndef G680_RASTER_INPUT_H
#define G680_RASTER_INPUT_H

#include <cups/raster.h>
#include <stdint.h>
#include <sys/types.h>

/* The job input, with the first four bytes already consumed to detect PDF. */
typedef struct {
  int fd;
  unsigned char prefix[4];
  unsigned position;
} G680RasterInput;

/* read(2) that wakes every 100 ms to honour cancellation. */
ssize_t g680_read_input(int fd, void* buffer, size_t length);

/* libcups raster read callback: replays the consumed prefix, then reads the descriptor. */
ssize_t g680_raster_read(void* context, unsigned char* buffer, size_t length);

/* Reads the first four input bytes, which identify PDF input. */
void g680_input_prefix(int fd, unsigned char prefix[4]);

/* Decodes the current page into a newly allocated RGB16 buffer. */
uint16_t* g680_read_rgb16(cups_raster_t* r, cups_page_header2_t* h);

#endif
