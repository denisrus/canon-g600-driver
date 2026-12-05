/* Canon quality numbers run from 1 (finest) to 5 (fastest). G600 media
 * support a subset. The tables are shared by the PDE and raster filter. */
#ifndef G680_QUALITY_SETTINGS_H
#define G680_QUALITY_SETTINGS_H
#include <string.h>

#include "g680-capabilities.h"

static inline const G680Media* g680_find_media(const char* key) {
  for (const G680Media* m = g680_media; m->key; m++) {
    if (!strcmp(m->key, key)) {
      return m;
    }
  }
  return NULL;
}

static inline const G680Media* g680_quality_media(const char* key) {
  const G680Media* media = g680_find_media(key);
  return media ? media : g680_media;
}

static inline int g680_quality_number(const char* key) {
  return !strcmp(key, "Maximum") ? 1 : !strcmp(key, "Standard") ? 3 : 2;
}

static inline const char* g680_quality_choice(int q) { return q == 1 ? "Maximum" : q == 3 ? "Standard" : "High"; }

static inline int g680_quality_clamp(const G680Media* m, int borderless, int q) {
  int lo = borderless ? m->borderlessMinQuality : m->minQuality;
  int hi = borderless ? m->borderlessMaxQuality : m->maxQuality;
  return q < lo ? lo : q > hi ? hi : q;
}

static inline int g680_quality_resolve(const G680Media* m, int borderless, const char* quality, const char* selection) {
  int q = g680_quality_number(quality);
  if (!strcmp(selection, "High") || (!strcmp(selection, "Auto") && !strcmp(quality, "High"))) {
    q = 1;
  } else if (!strcmp(selection, "Standard")) {
    q = 3;
  }
  return g680_quality_clamp(m, borderless, q);
}
#endif
