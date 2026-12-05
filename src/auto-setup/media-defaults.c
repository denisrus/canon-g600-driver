/* Mapping the printer's default paper and media type to native PPD choices. */

#include <string.h>

#include "auto-setup.h"
#include "media-quality/g680-capabilities.h"

static const char* paper_for_keyword(const char* keyword) {
  if (!keyword) {
    return NULL;
  }

  for (const G680Paper* paper = g680_papers; paper->key; paper++) {
    if (!paper->borderless && !strcmp(keyword, paper->keyword)) {
      return paper->key;
    }
  }

  return NULL;
}

static const char* paper_for_dimensions(int width, int height) {
  for (const G680Paper* paper = g680_papers; paper->key; paper++) {
    if (!paper->borderless && paper->width == width && paper->height == height) {
      return paper->key;
    }
  }
  return NULL;
}

/* Returns the single collection value of `name` inside `collection`, or NULL. */
static ipp_t* single_collection(ipp_t* collection, const char* name) {
  ipp_attribute_t* attr = ippFindAttribute(collection, name, IPP_TAG_BEGIN_COLLECTION);
  return attr && ippGetCount(attr) == 1 ? ippGetCollection(attr, 0) : NULL;
}

const char* g600_paper_default(ipp_t* response) {
  const char* paper = paper_for_keyword(g600_text_attribute(response, "media-default"));
  if (paper) {
    return paper;
  }
  ipp_attribute_t* attr = ippFindAttribute(response, "media-col-default", IPP_TAG_BEGIN_COLLECTION);
  if (!attr || ippGetGroupTag(attr) != IPP_TAG_PRINTER || ippGetCount(attr) != 1) {
    return NULL;
  }
  ipp_t* size = single_collection(ippGetCollection(attr, 0), "media-size");
  if (!size) {
    return NULL;
  }
  ipp_attribute_t* x = ippFindAttribute(size, "x-dimension", IPP_TAG_INTEGER);
  ipp_attribute_t* y = ippFindAttribute(size, "y-dimension", IPP_TAG_INTEGER);
  if (!x || !y || ippGetCount(x) != 1 || ippGetCount(y) != 1) {
    return NULL;
  }
  return paper_for_dimensions(ippGetInteger(x, 0), ippGetInteger(y, 0));
}

/* The printer's default media-type keyword, from media-type-default or media-col-default. */
static const char* media_type_keyword(ipp_t* response) {
  const char* keyword = g600_text_attribute(response, "media-type-default");
  if (keyword) {
    return keyword;
  }
  ipp_t* media = single_collection(response, "media-col-default");
  ipp_attribute_t* type = media ? ippFindAttribute(media, "media-type", IPP_TAG_KEYWORD) : NULL;
  return type && ippGetCount(type) == 1 ? ippGetString(type, 0, NULL) : NULL;
}

/* Maps an IPP media-type keyword, including Canon's AirPrint names, to a native media choice. */
static const char* media_for_keyword(const char* keyword) {
  for (const G680Media* media = g680_media; media->key; media++) {
    if (!strcmp(keyword, media->keyword)) {
      return media->key;
    }
  }
  static const char* aliases[][2] = {{"com.canon.mtgr", "GlossyII"},       {"com.canon.mtsemisuper", "SemiGloss"},
                                     {"com.canon.mtluster", "Luster"},     {"com.canon.mtmat", "Matte"},
                                     {"com.canon.mtglossy", "Glossy"},     {"com.canon.mthires", "HighRes"},
                                     {"com.canon.mtgreeting", "Greeting"}, {"com.canon.mtcardstock", "CardStock"}};
  for (size_t i = 0; i < sizeof(aliases) / sizeof(aliases[0]); i++) {
    if (!strcmp(keyword, aliases[i][0])) {
      return aliases[i][1];
    }
  }
  return NULL;
}

const char* g600_media_default(ipp_t* response) {
  const char* keyword = media_type_keyword(response);
  return keyword ? media_for_keyword(keyword) : NULL;
}
