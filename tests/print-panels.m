/* Load the actual built PDE and verify print-setting persistence without a job. */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <PrintCore/PDEPluginInterface.h>
#import <PrintCore/PMPrintingDialogExtensions.h>
#include <assert.h>
#include <cups/cups.h>
#include <cups/ppd.h>

@interface TestHost : NSObject <PDEPlugInCallbackProtocol>
@property PMPrintSettings settings;
@property ppd_file_t *ppd;
@property NSUInteger validationCalls;
@property NSString *rejectOption;
@end
@implementation TestHost
- (PMPrintSettings)printSettings {
  return self.settings;
}
- (ppd_file_t *)ppdFile {
  return self.ppd;
}
- (PMPrintSession)printSession {
  return NULL;
}
- (PMPageFormat)pageFormat {
  return NULL;
}
- (PMPrinter)PMPrinter {
  return NULL;
}
- (BOOL)willChangePPDOptionKeyValue:(NSString *)option ppdChoice:(NSString *)choice {
  self.validationCalls++;
  if ([option isEqual:self.rejectOption]) {
    return NO;
  }
  ppd_option_t *o = ppdFindOption(self.ppd, option.UTF8String);
  return o && ppdFindChoice(o, choice.UTF8String);
}
@end

// Test-only access to the control action methods on the loaded bundle.
@interface NSObject (G680TestActions)
- (void)stapleMarginChanged:(id)sender;
- (void)stapleSideChanged:(id)sender;
- (NSBitmapImageRep *)previewBitmap;
@end
static NSControl *control(id panel, NSString *key) { return [panel valueForKey:@"controls"][key]; }
static void menu(id panel, NSString *key, NSString *value) {
  NSPopUpButton *popup = (id)control(panel, key);
  assert(popup);
  NSInteger index = [popup indexOfItemWithRepresentedObject:value];
  assert(index >= 0 && [popup itemAtIndex:index].enabled);
  [popup.menu performActionForItemAtIndex:index];
}
static void slider(id panel, NSString *key, int value) {
  NSSlider *s = (id)control(panel, key);
  assert(s);
  s.integerValue = value;
  assert(s.target == panel && [s sendAction:s.action to:s.target]);
}
static void setCheckbox(id panel, NSString *key, NSControlStateValue state) {
  NSButton *b = (id)control(panel, key);
  assert(b);
  b.state = state;
  assert(b.target == panel && [b sendAction:b.action to:b.target]);
}
static void editNumber(NSTextField *field, NSInteger value) {
  assert([field.delegate respondsToSelector:@selector(controlTextDidEndEditing:)]);
  field.integerValue = value;
  [field.delegate controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification
                                                                         object:field]];
}
static NSString *get(TestHost *host, NSString *key) {
  CFTypeRef value = NULL;
  assert(PMPrintSettingsGetValue(host.settings, (__bridge CFStringRef)key, &value) == noErr);
  return (__bridge NSString *)value;
}
static void snapshot(id<PDEPanel> panel, NSString *path) {
  NSView *view = panel.panelView;
  NSWindow *window = [[NSWindow alloc] initWithContentRect:view.bounds
                                                 styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
  window.contentView = view;
  window.backgroundColor = NSColor.whiteColor;
  window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  [window makeKeyAndOrderFront:nil];
  [window display];
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
  [view display];
  NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef canvas = CGBitmapContextCreate(NULL, bitmap.pixelsWide, bitmap.pixelsHigh, 8, 0, space,
                                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGRect rect = CGRectMake(0, 0, bitmap.pixelsWide, bitmap.pixelsHigh);
  CGContextSetRGBFillColor(canvas, 1, 1, 1, 1);
  CGContextFillRect(canvas, rect);
  CGContextDrawImage(canvas, rect, bitmap.CGImage);
  CGImageRef image = CGBitmapContextCreateImage(canvas);
  NSBitmapImageRep *opaque = [[NSBitmapImageRep alloc] initWithCGImage:image];
  CGImageRelease(image);
  CGContextRelease(canvas);
  CGColorSpaceRelease(space);
  assert([[opaque representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES]);
  [window orderOut:nil];
  window.contentView = nil;
}

static NSData *previewPixels(NSView *preview) {
  NSBitmapImageRep *bitmap = [(id)preview previewBitmap];
  assert(bitmap && bitmap.pixelsWide == 288 && bitmap.pixelsHigh == 360);
  return [NSData dataWithBytes:bitmap.bitmapData length:bitmap.bytesPerRow * bitmap.pixelsHigh];
}

static void testColorPreview(id<PDEPlugIn> factory, PMPrintSession session, const char *ppdPath, NSString *build) {
  TestHost *host = [TestHost new];
  host.ppd = ppdOpenFile(ppdPath);
  assert(host.ppd);
  ppdMarkDefaults(host.ppd);
  PMPrintSettings settings = NULL;
  assert(PMCreatePrintSettings(&settings) == noErr);
  host.settings = settings;
  assert(PMSessionDefaultPrintSettings(session, host.settings) == noErr);
  NSArray<id<PDEPanel>> *panels = [factory PDEPanelsForType:(__bridge NSString *)kPrinterModuleTypeIDStr
                                               withHostInfo:host];
  id<PDEPanel> color = panels[1];
  NSView *preview = nil;
  for (NSView *view in color.panelView.subviews) {
    if ([view respondsToSelector:@selector(previewBitmap)]) {
      preview = view;
    }
  }
  assert(preview);
  NSButton *pattern = (id)control(color, @"G680PreviewPattern");
  assert(pattern.enabled && pattern.state == NSControlStateValueOff);
  NSData *sample = previewPixels(preview);
  snapshot(color, [build stringByAppendingPathComponent:@"color-preview-sample.png"]);
  // Exercise the actual checkbox target/action, including switching back.
  [pattern performClick:nil];
  assert(pattern.state == NSControlStateValueOn);
  NSData *chart = previewPixels(preview);
  assert(![sample isEqual:chart]);
  const unsigned char *pixels = chart.bytes;
  // Checked displays the spectrum, gray ramp and detail pattern, not brown swatches.
  assert(pixels[0] > pixels[1] * 4 && pixels[0] > pixels[2] * 4);
  NSUInteger gray = (270 * 288 + 144) * 4;
  assert(pixels[gray] == pixels[gray + 1] && pixels[gray + 1] == pixels[gray + 2]);
  snapshot(color, [build stringByAppendingPathComponent:@"color-preview-pattern.png"]);
  [pattern performClick:nil];
  assert(pattern.state == NSControlStateValueOff && [sample isEqual:previewPixels(preview)]);
  slider(color, @"G680Cyan", 30);
  assert(![sample isEqual:previewPixels(preview)]);
  slider(color, @"G680Cyan", 0);
  slider(color, @"G680Brightness", 30);
  assert(![sample isEqual:previewPixels(preview)]);
  slider(color, @"G680Brightness", 0);
  [pattern performClick:nil];
  slider(color, @"G680Contrast", 30);
  assert(![chart isEqual:previewPixels(preview)]);
  slider(color, @"G680Contrast", 0);
  NSError *error = nil;
  assert([color saveValuesAndReturnError:&error]);
  assert([get(host, @"G680PreviewPattern") isEqual:@"True"]);
  [pattern performClick:nil];
  assert([color restoreValuesAndReturnError:&error]);
  assert(pattern.state == NSControlStateValueOn && [chart isEqual:previewPixels(preview)]);
  assert(PMPrintSettingsSetValue(host.settings, CFSTR("ColorModel"), CFSTR("Gray"), false) == noErr);
  for (int i = 0; i < 2; i++) {
    [color willShow];
    NSData *mono = previewPixels(preview);
    const unsigned char *data = mono.bytes;
    // The Windows tone LUT truncates between stages, even at neutral tone.
    for (NSUInteger offset = 0; offset < mono.length; offset += 4) {
      assert(abs(data[offset] - data[offset + 1]) <= 1 && abs(data[offset + 1] - data[offset + 2]) <= 1);
    }
    slider(color, @"G680Tone", 30);
    assert(![mono isEqual:previewPixels(preview)]);
    slider(color, @"G680Tone", 0);
    snapshot(color, [build stringByAppendingPathComponent:i == 0 ? @"color-preview-pattern-gray.png"
                                                                 : @"color-preview-sample-gray.png"]);
    [pattern performClick:nil];
  }
  PMRelease(host.settings);
  ppdClose(host.ppd);
  puts("PASS: checkbox switches sample/pattern, restores presets, and both images reflect "
       "colour, brightness, contrast and monochrome tone");
}
int main(int argc, const char **argv) {
  @autoreleasepool {
    assert(argc == 3);
    [NSApplication sharedApplication];
    TestHost *host = [TestHost new];
    host.ppd = ppdOpenFile(argv[2]);
    assert(host.ppd);
    ppdMarkDefaults(host.ppd);
    PMPrintSession session = NULL;
    assert(PMCreateSession(&session) == noErr);
    PMPrintSettings settings = NULL;
    assert(PMCreatePrintSettings(&settings) == noErr);
    host.settings = settings;
    assert(PMSessionDefaultPrintSettings(session, host.settings) == noErr);
    NSBundle *bundle = [NSBundle bundleWithPath:@(argv[1])];
    NSError *error = nil;
    assert([bundle loadAndReturnError:&error]);
    id<PDEPlugIn> factory = [[bundle.principalClass alloc] initWithBundle:bundle];
    assert(factory);
    // Loading can precede availability of the host's printer PPD. Keep panels
    // registered and read their options when the real host becomes available.
    TestHost *delayed = [TestHost new];
    delayed.settings = settings;
    NSArray *pending = [factory PDEPanelsForType:[(__bridge NSString *)kGeneralPrintDialogTypeIDStr lowercaseString]
                                    withHostInfo:delayed];
    assert(pending.count == 4);
    id<PDEPanel> delayedQuality = pending[0];
    assert(delayedQuality.panelView);
    delayed.ppd = host.ppd;
    for (id<PDEPanel> p in pending) {
      assert([p restoreValuesAndReturnError:&error]);
    }
    [delayedQuality willShow];
    NSPopUpButton *delayedMedia = (id)control(delayedQuality, @"MediaType");
    NSUInteger delayedChoices = 0;
    for (NSMenuItem *group in delayedMedia.itemArray) {
      if (group.representedObject) {
        delayedChoices++;
      }
    }
    assert(delayedChoices == 18);
    // APDialogExtension is requested as a printer module by Preview's real
    // RemotePDEService, not as the general print-dialog type.
    NSArray<id<PDEPanel>> *panels = [factory PDEPanelsForType:(__bridge NSString *)kPrinterModuleTypeIDStr
                                                 withHostInfo:host];
    assert(panels.count == 4);
    assert([[factory PDEPanelsForType:(__bridge NSString *)kGeneralPrintDialogTypeIDStr withHostInfo:host] count] == 4);
    assert([[factory PDEPanelsForType:(__bridge NSString *)kGeneralPageSetupDialogTypeIDStr
                         withHostInfo:host] count] == 0);
    NSArray *names = @[ @"Quality & Media", @"Color Options", @"Advanced Paper Settings", @"Page Processing" ];
    NSArray *kinds = @[ @"quality", @"color", @"paper", @"page" ];
    for (int i = 0; i < 4; i++) {
      assert([panels[i].panelName isEqual:names[i]]);
      assert([panels[i].panelKind isEqual:[@"org.g680native.print." stringByAppendingString:kinds[i]]]);
      assert([[(id)panels[i] valueForKey:@"controls"] count] == 0);
      NSView *view = panels[i].panelView;
      assert(view && panels[i].panelView == view);
    }
    id<PDEPanel> quality = panels[0], color = panels[1], paper = panels[2], page = panels[3];
    NSPopUpButton *mediaMenu = (id)control(quality, @"MediaType");
    assert(mediaMenu.itemArray[0].hidden);
    NSUInteger paperCount = 0;
    for (NSMenuItem *item in mediaMenu.itemArray) {
      assert(!item.hasSubmenu);
      if (item.representedObject) {
        assert(item.enabled);
        paperCount++;
      } else {
        assert(!item.enabled);
      }
    }
    assert(paperCount == 18 && [mediaMenu.itemArray[1].title isEqual:@"Plain Papers"]);
    NSPopUpButton *intent = (id)control(quality, @"G680ColorCorrection");
    assert(intent.numberOfItems == 2 && [intent.itemArray[0].title isEqual:@"Perceptual (Photo)"] &&
           [intent.itemArray[1].title isEqual:@"No Color Correction"]);
    menu(quality, @"MediaType", @"GlossyII");
    menu(quality, @"G680QualityUI", @"CustomQuality");
    assert([mediaMenu.title isEqual:@"Photo Paper Plus Glossy II"]);
    NSUInteger validationBefore = host.validationCalls;
    host.rejectOption = @"MediaType";
    menu(quality, @"MediaType", @"SemiGloss");
    assert(host.validationCalls > validationBefore);
    assert([mediaMenu.title isEqual:@"Photo Paper Plus Glossy II"]);
    host.rejectOption = nil;
    menu(quality, @"MediaType", @"SemiGloss");
    assert([mediaMenu.title isEqual:@"Photo Paper Plus Semi-gloss"]);
    menu(quality, @"MediaType", @"GlossyII");
    puts("PASS: original menu actions validate changes with the host and preserve a rejected "
         "choice");
    NSSlider *qualitySlider = (id)control(quality, @"QualitySlider");
    assert(!qualitySlider.continuous && qualitySlider.enabled);
    assert(qualitySlider.numberOfTickMarks == 5 && qualitySlider.minValue == 1 && qualitySlider.maxValue == 5);
    slider(quality, @"QualitySlider", 5);
    setCheckbox(quality, @"ColorModel", NSControlStateValueOn);
    // No save means no write to the print settings (inner-panel Cancel).
    CFTypeRef absent = NULL;
    PMPrintSettingsGetValue(host.settings, CFSTR("G680Quality"), &absent);
    assert(!absent);
    if (![quality saveValuesAndReturnError:&error]) {
      fprintf(stderr, "Quality save failed: %s\n", error.localizedDescription.UTF8String);
      abort();
    }
    assert([get(host, @"G680Quality") isEqual:@"Maximum"] && [get(host, @"ColorModel") isEqual:@"Gray"]);
    NSString *build = [@(argv[2]) stringByDeletingLastPathComponent];
    testColorPreview(factory, session, argv[2], build);
    snapshot(quality, [build stringByAppendingPathComponent:@"quality-glossyii.png"]);
    // Retain the full track while restricting native tracking to selectable ticks.
    NSRect fullTrack = qualitySlider.frame;
    assert(NSWidth(fullTrack) == 270);
    for (NSString *media in
         @[ @"Plain", @"GlossyII", @"Photo", @"Luster", @"SemiGloss", @"FineArtRough", @"LightFabric" ]) {
      menu(quality, @"MediaType", media);
      int low = [@[ @"GlossyII", @"Photo" ] containsObject:media] ? 1 : 2;
      int high = [@[ @"FineArtRough", @"LightFabric" ] containsObject:media] ? 2 : 3;
      assert(NSEqualRects(qualitySlider.frame, fullTrack) && qualitySlider.numberOfTickMarks == 5);
      if (low < high) {
        assert(qualitySlider.enabled);
        assert([qualitySlider.cell closestTickMarkValueToValue:5] == 6 - low);
        assert([qualitySlider.cell closestTickMarkValueToValue:1] == 6 - high);
        qualitySlider.integerValue = 5;
        assert(qualitySlider.integerValue == 6 - low);
        qualitySlider.integerValue = 1;
        assert(qualitySlider.integerValue == 6 - high);
      }
      for (int pos = 1; pos <= 5; pos++) {
        slider(quality, @"QualitySlider", pos);
        int number = MAX(low, MIN(high, 6 - pos));
        assert(qualitySlider.integerValue == 6 - number);
        assert([quality saveValuesAndReturnError:&error]);
        assert([get(host, @"G680Quality") isEqual:(number == 1 ? @"Maximum" : number == 2 ? @"High" : @"Standard")]);
      }
      if ([media isEqual:@"FineArtRough"]) {
        assert(!qualitySlider.enabled && qualitySlider.integerValue == 4);
        snapshot(quality, [build stringByAppendingPathComponent:@"quality-fineart.png"]);
      }
      if ([media isEqual:@"LightFabric"]) {
        menu(quality, @"G680QualityUI", @"CustomQuality");
        assert(!qualitySlider.enabled);
        NSPopUpButton *popup = (id)control(quality, @"G680QualityUI");
        assert(!popup.itemArray[0].enabled && popup.itemArray[1].enabled);
        assert([popup.selectedItem.representedObject isEqual:@"CustomQuality"] && !qualitySlider.hidden);
      }
    }
    menu(quality, @"MediaType", @"Plain");
    ppdMarkOption(host.ppd, "PageSize", "Photo4x6Borderless");
    [quality willShow];
    assert(!qualitySlider.enabled && qualitySlider.integerValue == 3);
    ppdMarkOption(host.ppd, "PageSize", "A4");
    [quality willShow];
    assert(qualitySlider.enabled);
    menu(quality, @"MediaType", @"GlossyII");
    slider(quality, @"QualitySlider", 5);
    assert([quality saveValuesAndReturnError:&error]);
    puts("PASS: native slider bounds enforce paper limits during tracking, disable unavailable presets, and "
         "follow borderless changes");
    menu(quality, @"G680QualityUI", @"High");
    for (NSString *media in @[ @"GlossyII", @"Photo", @"SemiGloss", @"FineArtRough", @"GlossyII" ]) {
      menu(quality, @"MediaType", media);
      assert([quality saveValuesAndReturnError:&error]);
      assert([get(host, @"G680QualityUI") isEqual:@"High"]);
      assert([get(host, @"G680Quality")
          isEqual:([@[ @"GlossyII", @"Photo" ] containsObject:media] ? @"Maximum" : @"High")]);
      assert(qualitySlider.hidden);
    }
    assert([quality restoreValuesAndReturnError:&error]);
    assert([get(host, @"G680QualityUI") isEqual:@"High"]);
    menu(quality, @"MediaType", @"Plain");
    ppdMarkOption(host.ppd, "PageSize", "Photo4x6Borderless");
    [quality willShow];
    assert([quality saveValuesAndReturnError:&error]);
    assert([get(host, @"G680QualityUI") isEqual:@"High"] && [get(host, @"G680Quality") isEqual:@"Standard"]);
    assert(((NSPopUpButton *)control(quality, @"G680QualityUI")).itemArray[1].enabled);
    ppdMarkOption(host.ppd, "PageSize", "A4");
    menu(quality, @"MediaType", @"GlossyII");
    menu(quality, @"G680QualityUI", @"CustomQuality");
    slider(quality, @"QualitySlider", 4);
    menu(quality, @"MediaType", @"SemiGloss");
    menu(quality, @"MediaType", @"GlossyII");
    assert([quality saveValuesAndReturnError:&error]);
    assert([get(host, @"G680Quality") isEqual:@"High"] && [get(host, @"G680QualityUI") isEqual:@"CustomQuality"]);
    puts("PASS: High follows the finest paper/borderless quality across changes and restore; "
         "Custom 2 remains explicit");
    menu(quality, @"MediaType", @"Plain");
    menu(quality, @"G680QualityUI", @"Standard");
    for (NSString *rejected in @[ @"G680Quality", @"G680QualityUI" ]) {
      host.rejectOption = rejected;
      menu(quality, @"G680QualityUI", @"High");
      assert([quality saveValuesAndReturnError:&error]);
      assert([get(host, @"G680Quality") isEqual:@"Standard"]);
      assert([get(host, @"G680QualityUI") isEqual:@"Standard"]);
    }
    host.rejectOption = nil;
    assert([control(page, @"G680BorderlessLevel").accessibilityLabel isEqual:@"Borderless Extension"]);
    [page willShow];
    assert(control(page, @"G680BorderlessLevel").integerValue == 2);
    assert([control(color, @"G680Tone").accessibilityLabel isEqual:@"Tone"]);
    puts("PASS: either quality veto preserves the preset and effective quality, and sliders have readable labels");
    // No macOS quality-conflict alert may precede our silent normalization.
    ppdMarkOption(host.ppd, "MediaType", "SemiGloss");
    ppdMarkOption(host.ppd, "G680Quality", "Maximum");
    assert(ppdConflicts(host.ppd) == 0);
    ppdMarkOption(host.ppd, "MediaType", "GlossyII");
    menu(quality, @"G680ColorCorrection", @"Off");
    assert([quality saveValuesAndReturnError:&error]);
    assert([get(host, @"G680ColorCorrection") isEqual:@"Off"]);
    [color willShow];
    assert(!control(color, @"G680Brightness").enabled);
    menu(quality, @"G680ColorCorrection", @"Auto");
    assert([quality saveValuesAndReturnError:&error]);
    setCheckbox(paper, @"G680MismatchMode", NSControlStateValueOff);
    assert([paper saveValuesAndReturnError:&error] && [get(host, @"G680MismatchMode") isEqual:@"Auto"]);
    setCheckbox(paper, @"G680MismatchMode", NSControlStateValueOn);
    assert([paper saveValuesAndReturnError:&error] && [get(host, @"G680MismatchMode") isEqual:@"None"]);
    puts("PASS: 18 categorized media choices, two rendering intents, silent quality normalization "
         "and mismatch options persist");
    [color willShow];
    assert(!control(color, @"G680Cyan").enabled && control(color, @"G680Brightness").enabled);
    NSTextField *brightness = [(id)color valueForKey:@"numberFields"][@"G680Brightness"];
    editNumber(brightness, -60);
    assert([color saveValuesAndReturnError:&error] && [get(host, @"G680Brightness") isEqual:@"N50"]);
    slider(color, @"G680Brightness", 15);
    menu(color, @"ToneMenu", @"P30");
    assert([color saveValuesAndReturnError:&error]);
    assert([get(host, @"G680Brightness") isEqual:@"P15"] && [get(host, @"G680Tone") isEqual:@"P30"]);
    menu(color, @"ToneMenu", @"N30");
    assert([color saveValuesAndReturnError:&error] && [get(host, @"G680Tone") isEqual:@"N30"]);
    // The previous warm preset was +20. Keep its numeric value as custom
    // instead of silently changing a saved print ticket to the new +30.
    slider(color, @"G680Tone", 20);
    assert([color saveValuesAndReturnError:&error]);
    assert([color restoreValuesAndReturnError:&error] && [get(host, @"G680Tone") isEqual:@"P20"]);
    assert([((NSPopUpButton *)control(color, @"ToneMenu")).selectedItem.representedObject isEqual:@"Custom"]);
    menu(color, @"ToneMenu", @"P30");
    assert([color saveValuesAndReturnError:&error]);
    assert(!control(color, @"G680ColorProcessing") && !ppdFindOption(host.ppd, "G680ColorProcessing"));
    assert(![color.supportedPPDOptionKeys containsObject:@"G680ColorProcessing"]);
    menu(color, @"G680Sharpness", @"On");
    menu(color, @"G680ImageCorrection", @"Auto");
    assert([get(host, @"G680Sharpness") isEqual:@"Off"]);  // Unsaved draft is local.
    assert(control(color, @"G680Tone").enabled && control(color, @"G680PreviewPattern").enabled);
    assert([((NSPopUpButton *)control(color, @"ToneMenu")).itemArray[2].title isEqual:@"Warm Tone"]);
    assert([color saveValuesAndReturnError:&error]);
    assert([get(host, @"G680Sharpness") isEqual:@"On"] && [get(host, @"G680ImageCorrection") isEqual:@"Auto"]);
    snapshot(color, [build stringByAppendingPathComponent:@"mac-color-options.png"]);
    puts("PASS: colour controls restore presets with printer tone/preview enabled; sharpening and "
         "image correction persist only on save");
    menu(paper, @"G680PaperGap", @"Wide");
    assert([paper saveValuesAndReturnError:&error]);
    snapshot(paper, [build stringByAppendingPathComponent:@"advanced-paper-settings.png"]);
    [page willShow];
    NSStepper *margin = (id)control(page, @"G680StapleMargin");
    NSTextField *marginField = [(id)page valueForKey:@"numberFields"][@"G680StapleMargin"];
    assert(margin.enabled && marginField.enabled && margin.minValue == 0 && margin.maxValue == 30);
    assert(margin.integerValue == 0 &&
           ((NSButton *)control(page, @"G680StapleSide.Left")).state == NSControlStateValueOn);
    snapshot(page, [build stringByAppendingPathComponent:@"page-processing-default.png"]);
    ppdMarkOption(host.ppd, "PageSize", "Photo4x6Borderless");
    [page willShow];
    snapshot(page, [build stringByAppendingPathComponent:@"page-processing-default-borderless.png"]);
    ppdMarkOption(host.ppd, "PageSize", "A4");
    [page willShow];
    margin.integerValue = 10;
    [(id)page stapleMarginChanged:margin];
    assert(marginField.integerValue == 10);
    editNumber(marginField, -1);
    assert(margin.integerValue == 0);
    editNumber(marginField, 31);
    assert(margin.integerValue == 30);
    for (NSString *side in @[ @"Left", @"Right", @"Top", @"Bottom" ]) {
      NSButton *radio = (id)control(page, [@"G680StapleSide." stringByAppendingString:side]);
      [(id)page stapleSideChanged:radio];
      assert(radio.state == NSControlStateValueOn);
      assert([page saveValuesAndReturnError:&error]);
      assert([get(host, @"G680StapleSide") isEqual:side] && [get(host, @"G680StapleMargin") isEqual:@"30"]);
      assert([[page summaryInfo][@"Stapling Margin"] isEqual:@"30 mm"]);
    }
    host.rejectOption = @"G680StapleMargin";
    margin.integerValue = 5;
    [(id)page stapleMarginChanged:margin];
    assert(margin.integerValue == 30 && marginField.integerValue == 30);
    host.rejectOption = nil;
    host.rejectOption = @"G680StapleSide";
    [(id)page stapleSideChanged:control(page, @"G680StapleSide.Left")];
    assert(((NSButton *)control(page, @"G680StapleSide.Bottom")).state == NSControlStateValueOn);
    host.rejectOption = nil;
    // An unsaved edit is discarded by the same restore path as panel Cancel.
    margin.integerValue = 5;
    [(id)page stapleMarginChanged:margin];
    assert([get(host, @"G680StapleMargin") isEqual:@"30"]);
    assert([page restoreValuesAndReturnError:&error] && margin.integerValue == 30);
    snapshot(page, [build stringByAppendingPathComponent:@"page-processing-stapling.png"]);
    ppdMarkOption(host.ppd, "PageSize", "Photo4x6Borderless");
    [page willShow];
    assert(!margin.enabled && !marginField.enabled && !control(page, @"G680StapleSide.Left").enabled);
    assert([page saveValuesAndReturnError:&error] && [get(host, @"G680StapleMargin") isEqual:@"30"]);
    puts("PASS: 0–30 mm field/stepper and four radio choices validate, save, summarize, cancel, "
         "and disable for borderless without losing presets");
    assert([get(host, @"G680BorderlessLevel") isEqual:@"2"]);
    assert(control(page, @"G680BorderlessLevel").enabled);
    for (int level = 0; level <= 3; level++) {
      slider(page, @"G680BorderlessLevel", level);
      assert([page saveValuesAndReturnError:&error]);
      assert([get(host, @"G680BorderlessLevel") isEqual:[@(level) stringValue]]);
      slider(page, @"G680BorderlessLevel", (level + 1) % 4);
      assert([page restoreValuesAndReturnError:&error]);
      assert(control(page, @"G680BorderlessLevel").integerValue == level);
    }
    puts("PASS: borderless extension defaults to 2 and all four numeric levels save and restore");
    slider(page, @"G680BorderlessLevel", 2);
    setCheckbox(page, @"G680Mirror", NSControlStateValueOn);
    assert([page saveValuesAndReturnError:&error]);
    assert([get(host, @"G680BorderlessLevel") isEqual:@"2"] && [get(host, @"G680Mirror") isEqual:@"True"]);
    snapshot(page, [build stringByAppendingPathComponent:@"page-processing.png"]);
    char *options = NULL;
    assert(PMPrintSettingsToOptions(host.settings, &options) == noErr && options);
    cups_option_t *parsed = NULL;
    int count = cupsParseOptions(options, 0, &parsed);
    for (NSString *key in @[
           @"MediaType", @"ColorModel", @"G680Quality", @"G680Brightness", @"G680Tone", @"G680PaperGap",
           @"G680BorderlessLevel", @"G680Mirror", @"G680Sharpness", @"G680ImageCorrection", @"G680StapleMargin",
           @"G680StapleSide"
         ]) {
      assert(cupsGetOption(key.UTF8String, count, parsed));
    }
    puts("PASS: actual PDE bundle loads four native panels and saves controls into real Core "
         "Printing / CUPS options");
    PMPrintSettings copy = NULL;
    assert(PMCreatePrintSettings(&copy) == noErr);
    assert(PMCopyPrintSettings(host.settings, copy) == noErr);
    PMRelease(host.settings);
    host.settings = copy;
    for (id<PDEPanel> panel in panels) {
      assert([panel restoreValuesAndReturnError:&error]);
    }
    assert(control(color, @"G680Brightness").integerValue == 15);
    assert(!control(color, @"G680ColorProcessing") && control(color, @"G680PreviewPattern").enabled);
    assert([((NSPopUpButton *)control(color, @"G680Sharpness")).selectedItem.representedObject isEqual:@"On"]);
    assert([((NSPopUpButton *)control(color, @"G680ImageCorrection")).selectedItem.representedObject isEqual:@"Auto"]);
    assert(control(page, @"G680BorderlessLevel").integerValue == 2);
    assert(PMPrintSettingsSetValue(copy, kPMColorMatchingModeKey, kPMApplicationColorMatching, false) == noErr);
    [color willShow];
    [quality willShow];
    assert(!control(color, @"G680Brightness").enabled && !control(color, @"G680Tone").enabled);
    assert(!control(color, @"G680Sharpness").enabled && !control(color, @"G680ImageCorrection").enabled);
    assert(!control(quality, @"G680ColorCorrection").enabled);
    assert(PMPrintSettingsSetValue(copy, CFSTR("ColorModel"), CFSTR("RGB"), false) == noErr);
    [color willShow];
    assert(!control(color, @"G680Tone").enabled);
    ppdMarkOption(host.ppd, "PageSize", "A4");
    [page willShow];
    assert(!control(page, @"G680BorderlessLevel").enabled);
    assert(margin.enabled && marginField.enabled && margin.integerValue == 30 && marginField.integerValue == 30);
    assert(((NSButton *)control(page, @"G680StapleSide.Bottom")).state == NSControlStateValueOn);
    puts("PASS: settings restore, ColorSync disables manual controls, and borderless controls "
         "follow paper selection");
    // Preview's Last Used Settings can retain a media key from AirPrint while
    // the native PPD marks Plain. Discard it; use this queue's own media default.
    assert(PMPrintSettingsSetValue(copy, CFSTR("MediaType"), CFSTR("com.canon.mtgr"), false) == noErr);
    assert(PMPrintSettingsSetValue(copy, CFSTR("G680QualityUI"), CFSTR("CustomQuality"), false) == noErr);
    NSArray<id<PDEPanel>> *restored = [factory PDEPanelsForType:(__bridge NSString *)kPrinterModuleTypeIDStr
                                                   withHostInfo:host];
    id<PDEPanel> imported = restored[0];
    [imported willShow];
    assert([((NSPopUpButton *)control(imported, @"MediaType")).selectedItem.representedObject isEqual:@"Plain"]);
    assert([((NSPopUpButton *)control(imported, @"G680QualityUI")).selectedItem.representedObject
        isEqual:@"CustomQuality"]);
    assert([imported saveValuesAndReturnError:&error]);
    assert([get(host, @"MediaType") isEqual:@"Plain"] && [get(host, @"G680QualityUI") isEqual:@"CustomQuality"]);
    menu(imported, @"MediaType", @"GlossyII");
    assert([imported saveValuesAndReturnError:&error]);
    assert([imported restoreValuesAndReturnError:&error]);
    assert([((NSPopUpButton *)control(imported, @"MediaType")).selectedItem.representedObject isEqual:@"GlossyII"]);
    assert(PMPrintSettingsSetValue(copy, CFSTR("MediaType"), CFSTR("UnknownStock"), false) == noErr);
    assert([imported restoreValuesAndReturnError:&error]);
    assert([((NSPopUpButton *)control(imported, @"MediaType")).title containsString:@"Unsupported saved setting"]);
    error = nil;
    assert(![imported saveValuesAndReturnError:&error] && error);
    menu(imported, @"MediaType", @"Plain");
    assert([imported saveValuesAndReturnError:&error]);
    for (NSArray<NSString *> *choices in @[
           @[ @"MediaType", @"PhotoPaper", @"Photo" ], @[ @"G680QualityUI", @"Custom", @"CustomQuality" ],
           @[ @"G680ColorCorrection", @"On", @"Auto" ]
         ]) {
      NSString *key = choices[0];
      assert(PMPrintSettingsSetValue(copy, (__bridge CFStringRef)key, (__bridge CFStringRef)choices[1], false) ==
             noErr);
      assert([imported restoreValuesAndReturnError:&error]);
      error = nil;
      assert(![imported saveValuesAndReturnError:&error] && error);
      menu(imported, key, choices[2]);
      assert([imported saveValuesAndReturnError:&error] && [get(host, key) isEqual:choices[2]]);
    }
    puts("PASS: retired choices require a current media, quality or rendering-intent selection");
    puts("PASS: AirPrint media is discarded, native media persists, CustomQuality restores; "
         "unknown native media cannot be silently saved");
    free(options);
    cupsFreeOptions(count, parsed);
    PMRelease(copy);
    PMRelease(session);
    ppdClose(host.ppd);
    return 0;
  }
}
