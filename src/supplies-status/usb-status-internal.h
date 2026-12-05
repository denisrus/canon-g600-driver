/* Private to the USB status modules: the back channel, job outcomes, XML accessors
 * and the handlers for each part of a status snapshot. */

#ifndef G680_USB_STATUS_INTERNAL_H
#define G680_USB_STATUS_INTERNAL_H

#include <libxml/tree.h>
#include <stddef.h>

#include "usb-status.h"

/* CUPS passes the backend back channel on file descriptor 3. */
enum { backchannel = 3 };

/* Values of G680USBStatus.terminal_job; zero while the job is still running. */
enum { job_completed = 1, job_ended, job_canceled, job_failed };

/* Whether `node` is the Canon-namespace element `name`. */
int g680_xml_is_element(xmlNodePtr node, const char* name);

/* The first Canon-namespace child element called `name`, or NULL. `node` may be NULL. */
xmlNodePtr g680_xml_child(xmlNodePtr node, const char* name);

/* Copies a text-only element's value into `buffer`. Fails for mixed content or truncation. */
int g680_xml_text(xmlNodePtr node, char* buffer, size_t size);

/* Whether a text-only element holds exactly `expected`. */
int g680_xml_text_equals(xmlNodePtr node, const char* expected);

/* Reads a decimal element value that lies within [min, max]. */
int g680_xml_integer(xmlNodePtr node, int min, int max, int* result);

/* Reports the supply levels when they are complete and have changed. */
void g680_status_handle_supplies(G680USBStatus* state, xmlNodePtr params);

/* Updates printed pages and the job outcome from the snapshot's matching job entry. */
void g680_status_handle_job(G680USBStatus* state, xmlNodePtr params);

/* Reports changed attention conditions and the current status message. */
void g680_status_handle_device(G680USBStatus* state, xmlNodePtr params);

#endif
