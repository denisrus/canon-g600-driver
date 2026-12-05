/* macOS can carry the active print ticket across a printer switch. Foreign
 * media settings are discarded in favor of this queue's own default, never
 * translated into a native photo-paper selection. Native presets stay native.
 */
#ifndef G680_PRINT_OPTION_COMPAT_H
#define G680_PRINT_OPTION_COMPAT_H
#include <string.h>

static inline int g680_foreign_media(const char* value) {
  return !strncmp(value, "com.canon.", 10) || !strcmp(value, "stationery") || !strcmp(value, "photographic") ||
         !strcmp(value, "envelope") || !strcmp(value, "auto");
}
#endif
