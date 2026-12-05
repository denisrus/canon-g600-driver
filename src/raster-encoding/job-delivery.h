/* Streaming the complete job to the CUPS backend while polling USB status. */

#ifndef G680_JOB_DELIVERY_H
#define G680_JOB_DELIVERY_H

#include <stddef.h>
#include <stdio.h>

#include "supplies-status/usb-status.h"

/* Streams the complete job to the backend. */
void g680_deliver_job(FILE* spool, size_t remaining, G680USBStatus* status, const char* uri);

#endif
