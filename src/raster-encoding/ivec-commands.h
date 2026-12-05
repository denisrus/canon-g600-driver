/* Canon IVEC command framing: the XML command documents of a print job. No device access.
 * Quality and correction controls are supported by Canon's G600 capability
 * data; quality values 3/2/1 are independently observed in Windows captures. */

#ifndef G680_IVEC_COMMANDS_H
#define G680_IVEC_COMMANDS_H

#include <stddef.h>
#include <stdio.h>

typedef struct {
  const char *name, *value;
} G680Field;

/* Writes one IVEC command document for `operation` with its fields and, if given,
 * a color_adjustment list. Both lists end with a NULL name; list processing stops at the first
 * NULL name, so trailing optional fields can be dropped by giving the first of them a NULL name. */
void g680_emit_with_adjustments(FILE* out, const char* operation, const G680Field* fields,
                                const G680Field* adjustments);

/* Writes one IVEC command document without colour adjustments. */
void g680_emit(FILE* out, const char* operation, const G680Field* fields);

/* Copies exactly `count` bytes between streams. */
void g680_transfer(FILE* in, FILE* out, size_t count);

#endif
