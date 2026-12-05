/* Progress of this filter's job, matched by its UUID, reported as CUPS PAGE lines. */

#include <stdio.h>
#include <strings.h>

#include "usb-status-internal.h"

/* Returns this filter's job entry in the status snapshot, matched by its UUID. */
static xmlNodePtr find_job_info(xmlNodePtr params, const char* uuid) {
  for (xmlNodePtr item = params->children; item; item = item->next) {
    char id[48];
    if (g680_xml_is_element(item, "jobinfo") &&
        g680_xml_text(g680_xml_child(item, "job_description"), id, sizeof(id)) && !strcasecmp(id, uuid)) {
      return item;
    }
  }
  return NULL;
}

static int is_active_progress(xmlNodePtr progress) {
  return g680_xml_text_equals(progress, "processing") || g680_xml_text_equals(progress, "busying") ||
         g680_xml_text_equals(progress, "stopped") || g680_xml_text_equals(progress, "canceling");
}

/* Classifies the job's progress as one of the terminal outcomes, or 0 while it is still running. */
static int terminal_outcome(const G680USBStatus* state, xmlNodePtr progress, xmlNodePtr params) {
  int allPrinted = state->printed == state->pages;
  if (g680_xml_text_equals(progress, "cancelled") || g680_xml_text_equals(progress, "canceled")) {
    return job_canceled;
  }
  if (g680_xml_text_equals(progress, "failed") || g680_xml_text_equals(progress, "aborted")) {
    return job_failed;
  }
  if (g680_xml_text_equals(progress, "ended")) {
    return allPrinted ? job_completed : job_ended;
  }
  if (allPrinted && g680_xml_text_equals(progress, "idle") &&
      g680_xml_text_equals(g680_xml_child(params, "status"), "idle")) {
    return job_completed;
  }
  return 0;
}

void g680_status_handle_job(G680USBStatus* state, xmlNodePtr params) {
  if (!state->job_uuid || state->terminal_job) {
    return;
  }
  xmlNodePtr job = find_job_info(params, state->job_uuid);
  if (!job) {
    // A missing UUID is not evidence that sheets printed.
    state->active_job = 0;
    return;
  }
  int completed;
  if (g680_xml_integer(g680_xml_child(job, "complete_impression"), state->printed + 1, state->pages, &completed)) {
    state->printed = completed;
    fprintf(stderr, "PAGE: total %d\n", completed);
  }
  xmlNodePtr progress = g680_xml_child(job, "jobprogress");
  state->active_job = is_active_progress(progress);
  state->terminal_job = terminal_outcome(state, progress, params);
}
