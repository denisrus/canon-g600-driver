#ifndef G680_PRINT_PANELS_BRIDGING_H
#define G680_PRINT_PANELS_BRIDGING_H
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <PrintCore/PDEPluginInterface.h>
#import <PrintCore/PMPrintingDialogExtensions.h>
#include <cups/ppd.h>

#include "color-processing/image-adjustments.h"
#include "media-quality/print-option-compat.h"
#include "media-quality/quality-settings.h"
// Flatten only the C array parameter for Swift; the shared processing stays in C.
static inline void g680_swift_preview_lut(G680Adjustments a, int monochrome, unsigned char* lut) {
  g680_preview_lut(a, monochrome, (unsigned char (*)[256])lut);
}
// Swift marks the legacy PPD API unavailable; the PDE host contract still uses it.
static inline ppd_option_t* g680_ppd_find_option(ppd_file_t* p, const char* k) {
  return p ? ppdFindOption(p, k) : NULL;
}
static inline ppd_choice_t* g680_ppd_find_marked_choice(ppd_file_t* p, const char* k) {
  return p ? ppdFindMarkedChoice(p, k) : NULL;
}
static inline ppd_choice_t* g680_ppd_find_choice(ppd_option_t* o, const char* v) { return ppdFindChoice(o, v); }
static inline void g680_ppd_mark_option(ppd_file_t* p, const char* k, const char* v) { ppdMarkOption(p, k, v); }
static inline CFStringRef g680_color_matching_key(void) CF_RETURNS_NOT_RETAINED { return kPMColorMatchingModeKey; }
static inline CFStringRef g680_vendor_matching(void) CF_RETURNS_NOT_RETAINED { return kPMVendorColorMatching; }

#pragma clang diagnostic pop

#endif
