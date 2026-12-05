#!/usr/bin/env python3
"""Optionally refresh or check the checked-in PPD and capability tables."""
import argparse
import json
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET
from version import VERSION

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--check', action='store_true', help='report stale files without writing them')
parser.add_argument('--capability-xml', type=Path, default=ROOT / 'resources/canon-g600-capability.xml',
                    help='capability XML input (defaults to the checked-in Canon snapshot)')
args = parser.parse_args()
root = ET.parse(args.capability_xml).getroot()
outputs = {}

def emit(path, content):
    outputs[ROOT / path] = content.encode('ascii')

def elements(name):
    return [e for e in root.iter() if e.tag.rsplit('}', 1)[-1] == name]
def value(name):
    return next(e.text for e in elements(name) if not e.attrib)
def pairs(name):
    return {e.attrib['papersize']: [int(v) for v in e.text.split(',')]
            for e in elements(name) if e.text and 'papersize' in e.attrib}

names = {
 'na_index-4x6_4x6in': ('Photo4x6', '4 x 6 in'),
 'na_5x7_5x7in': ('Photo5x7', '5 x 7 in'),
 'na_letter_8.5x11in': ('Letter', 'US Letter'),
 'iso_a5_148x210mm': ('A5', 'A5'), 'iso_a4_210x297mm': ('A4', 'A4'),
 'jis_b5_182x257mm': ('B5', 'B5 (JIS)'),
 'jpn_hagaki_100x148mm': ('Hagaki', 'Hagaki'),
 'custom_canon_89x127mm': ('L', 'L (89 x 127 mm)'),
 'custom_canon_127x178mm': ('TwoL', '2L (127 x 178 mm)'),
 'custom_canon_55x91mm': ('Card', 'Card (55 x 91 mm)'),
 'custom_canon_203x254mm': ('Photo8x10', '8 x 10 in'),
 'custom_canon_127x127mm': ('Square5', 'Square 5 in'),
 'custom_canon_89x89mm': ('Square35', 'Square 3.5 in'),
 'na_legal_8.5x14in': ('Legal', 'US Legal'),
 'na_number-10_4.125x9.5in': ('Env10', 'Envelope #10'),
 'iso_dl_110x220mm': ('EnvDL', 'Envelope DL'),
 'custom_canon_200x148mm': ('Hagaki2', 'Hagaki 2'),
 'iso_a6_105x148mm': ('A6', 'A6'),
 'custom_canon_215x345mm': ('LegalIndia', 'Legal (India)'),
 'custom_canon_216x355mm': ('BOficio', 'B-Oficio'),
 'na_oficio_8.5x13.4in': ('MOficio', 'M-Oficio'),
 'na_foolscap_8.5x13in': ('Foolscap', 'Foolscap'),
 'na_executive_7.25x10.5in': ('Executive', 'Executive'),
 'iso_c5_162x229mm': ('EnvC5', 'Envelope C5'),
 'na_monarch_3.875x7.5in': ('EnvMonarch', 'Envelope Monarch'),
 'jpn_you4_105x235mm': ('EnvYou4', 'Envelope Yougata 4'),
 'jpn_you6_98x190mm': ('EnvYou6', 'Envelope Yougata 6'),
 'jpn_chou3_120x235mm': ('EnvChou3', 'Envelope Nagagata 3'),
 'jpn_chou4_90x205mm': ('EnvChou4', 'Envelope Nagagata 4'),
 'custom_canon_7x10in': ('Photo7x10', '7 x 10 in'),
 'custom_canon_210x297mm_blank35mm': ('A4Art35', 'A4 (Art Paper Margin 35 mm)'),
 'custom_canon_8.5x11in_blank35mm': ('LetterArt35', 'Letter (Art Paper Margin 35 mm)'),
}
border, borderless = pairs('printarea_border'), pairs('printarea_borderless')
margins, overscan = pairs('margin_border'), pairs('margin_borderless')
papers = []
for keyword in value('papersize').split(','):
    if keyword == 'UserDefinitionSize': continue
    key, label = names[keyword]
    match = re.search(r'(\d+(?:\.\d+)?)x(\d+(?:\.\d+)?)(mm|in)', keyword)
    assert match, keyword
    factor = 100 if match[3] == 'mm' else 2540
    width, height = (round(float(match[i]) * factor) for i in (1, 2))
    # Canon labels these nominal inch sizes with rounded millimetres.
    if key in ('Photo8x10', 'Square35'): width = 20320 if key == 'Photo8x10' else 8890
    if key == 'Square35': height = 8890
    if key == 'MOficio': height = 34100
    entry = dict(key=key, keyword=keyword, label=label, width=width, height=height,
                 margins=margins[keyword], pixels=border[keyword], borderless=False)
    papers.append(entry)
    if keyword in borderless:
        papers.append(dict(entry, key=key+'Borderless', label=label+' (Borderless)',
                           margins=overscan[keyword], pixels=borderless[keyword], borderless=True))

# The protocol identifiers are preserved. Unverified friendly names are not guessed.
labels = {
 'stationery': ('Plain', 'Plain Paper'), 'photographic': ('Photo', 'Photo Paper'),
 'custom-media-type-canon-3': ('GlossyII', 'Photo Paper Plus Glossy II'),
 'custom-media-type-canon-6': ('SemiGloss', 'Photo Paper Plus Semi-gloss'),
 'custom-media-type-canon-9': ('HighRes', 'High Resolution Paper'),
 'custom-media-type-canon-11': ('IJHagaki', 'Ink Jet Hagaki'),
 'custom-media-type-canon-12': ('Hagaki', 'Hagaki'),
 'custom-media-type-canon-13': ('HagakiK', 'Hagaki K'),
 'custom-media-type-canon-14': ('Glossy', 'Glossy Photo Paper'),
 'custom-media-type-canon-15': ('Matte', 'Matte Photo Paper'),
 'custom-media-type-canon-17': ('Luster', 'Photo Paper Pro Luster'),
 'custom-media-type-canon-18': ('Envelope', 'Envelope'),
 'custom-media-type-canon-45': ('Greeting', 'Inkjet Greeting Card'),
 'custom-media-type-canon-49': ('CardStock', 'Card Stock'),
 'custom-media-type-canon-54': ('FineArtRough', 'Premium Fine Art Rough'),
 'custom-media-type-canon-56': ('LightFabric', 'Light Fabric Iron-on Transfers'),
 'custom-media-type-canon-57': ('DarkFabric', 'Dark Fabric Iron-on Transfers'),
 'custom-media-type-canon-62': ('OtherPhoto', 'Photo Paper (Other Brands)'),
}
border_by_media = {e.attrib['papertype']: 'ON' in (e.text or '').split(',')
                   for e in elements('borderlessprint') if 'papertype' in e.attrib}
media = []
quality_rules = {m['key']: m for m in json.loads((ROOT / 'src/media-quality/g600-quality.json').read_text())['media']}
firmware_quality = json.loads((ROOT / 'src/media-quality/g600-firmware-quality.json').read_text())
for override in firmware_quality['media']:
    quality_rules[override['key']].update(override)
    # Parser acceptance alone does not establish a usable rendering mode.
    disabled = set(override.get('disabled_levels', []))
    for field in ('levels', 'borderless_levels'):
        levels = [q for q in override[field] if q not in disabled]
        assert levels, (override['key'], field, 'no usable quality levels')
        quality_rules[override['key']][field] = levels
for keyword in value('papertype').split(','):
    key, label = labels.get(keyword, ('Canon'+keyword.rsplit('-',1)[-1],
                                     'Canon Media '+keyword.rsplit('-',1)[-1]))
    media.append(dict(key=key, label=label, keyword=keyword,
                      borderless=border_by_media[keyword],
                      quality=quality_rules[key]['levels'],
                      borderless_quality=quality_rules[key]['borderless_levels']))
manifest = {'papers': papers, 'media': media, 'custom_min': [5500, 8900],
            'custom_max': [21600, 120000], 'unverified_media_labels':
            [m['keyword'] for m in media if m['keyword'] not in labels]}
emit('resources/capabilities.json', json.dumps(manifest, indent=2))
def cstring(s): return json.dumps(s, ensure_ascii=True)
header = ['/* Generated from Canon G600 capability data. */',
          '#ifndef G680_CAPABILITIES_H', '#define G680_CAPABILITIES_H',
          'typedef struct {',
          '    const char *key, *keyword;',
          '    int width,height,top,left,bottom,right,pw,ph,borderless;',
          '} G680Paper;', '',
          'typedef struct {',
          '    const char *key,*keyword;',
          '    int borderless,minQuality,maxQuality,borderlessMinQuality,borderlessMaxQuality;',
          '} G680Media;', '',
          'static const G680Paper g680_papers[] = {']
for p in papers:
    nums = [p['width'], p['height'], *p['margins'], *p['pixels'], int(p['borderless'])]
    header.append(' {'+','.join([cstring(p['key']),cstring(p['keyword']),*map(str,nums)])+'},')
header += [' {0}};', '', 'static const G680Media g680_media[] = {']
for m in media: header.append(' {'+','.join([cstring(m['key']),cstring(m['keyword']),str(int(m['borderless'])),
    str(min(m['quality'])),str(max(m['quality'])),str(min(m['borderless_quality'])),str(max(m['borderless_quality']))])+'},')
header += [' {0}};', '']
extension_margins={int(e.attrib['borderlessextension']):[int(v) for v in e.text.split(',')]
                   for e in elements('margin_borderlessextension')}
assert set(extension_margins)=={0,1,2,3}
header.append('static const int g680_extension_margins[4][4] = {')
for level in range(4):header.append(' {'+','.join(map(str,extension_margins[level]))+'},')
header.append('};')
header.append('#endif')
emit('src/media-quality/g680-capabilities.h', '\n'.join(header)+'\n')

ppd = ['*PPD-Adobe: "4.3"', '*FormatVersion: "4.3"', f'*FileVersion: "{VERSION}"',
 '*LanguageVersion: English', '*LanguageEncoding: ISOLatin1', '*PCFileName: "G600N.PPD"',
 '*Manufacturer: "Canon"', '*Product: "(Canon G600 series)"',
 '*ModelName: "Canon G600 series"', '*ShortNickName: "Canon G600 series"',
 f'*NickName: "Canon G600 series {VERSION} (Native)"',
 '*PSVersion: "(3010.000) 0"', '*LanguageLevel: "3"', '*FileSystem: False',
 '*ColorDevice: True', '*DefaultColorSpace: RGB', '*LandscapeOrientation: Plus90',
 '*cupsVersion: 2.0', '*cupsManualCopies: True', '*cupsModelNumber: 680',
 '*cupsFilter: "application/pdf 0 /Library/Printers/G680Native/filter/g680-raster"',
 '*cupsFilter: "application/vnd.cups-pdf 0 /Library/Printers/G680Native/filter/g680-raster"',
 '*cupsFilter: "application/vnd.cups-raster 0 /Library/Printers/G680Native/filter/g680-raster"',
 '*cupsFilter: "application/vnd.cups-command 0 /Library/Printers/G680Native/filter/g680-command"',
 '*cupsCommands: "ReportLevels"', '*cupsSNMPSupplies: False', '*cupsIPPSupplies: True',
 '*cupsIPPReason com.g600.attention-required/Printer needs attention: ""',
 '*cupsIPPReason com.g600.monitor-unavailable/Printer monitoring unavailable: ""',
 '*cupsIPPReason com.g600.delivery-unknown/Printer completion is unconfirmed: ""',
 '*APDialogExtension: "/Library/Printers/G680Native/PDEs/G680PrintPanels.bundle"',
 '*APPrinterUtilityPath: "/Library/Printers/G680Native/Utilities/G600 Series Printer Utility.app"',
 '*APAutoSetupTool: "/Library/Printers/G680Native/Utilities/G600 Series Auto Setup.app/Contents/MacOS/g680-autosetup"',
 '*APSupportsCustomColorMatching: true', '*APDefaultCustomColorMatchingProfile: sRGB',
 '*APCustomColorMatchingName name/Canon Color Controls: ""',
 '*cupsICCProfile RGB../sRGB Fallback: "/System/Library/ColorSync/Profiles/sRGB Profile.icc"',
 '*cupsICCProfile Gray../sRGB for Host Monochrome: "/System/Library/ColorSync/Profiles/sRGB Profile.icc"',
 '*OpenUI *Resolution/Resolution: PickOne', '*OrderDependency: 10 AnySetup *Resolution',
 '*DefaultResolution: 600dpi', '*Resolution 600dpi/600 dpi: "<</HWResolution[600 600]>>setpagedevice"',
 '*CloseUI: *Resolution',
 '*OpenUI *ColorModel/Color Mode: PickOne', '*OrderDependency: 10 AnySetup *ColorModel',
 '*DefaultColorModel: RGB',
 '*ColorModel RGB/Color: "<</cupsColorSpace 1/cupsColorOrder 0/cupsBitsPerColor 16>>setpagedevice"',
 '*ColorModel Gray/Grayscale: "<</cupsColorSpace 1/cupsColorOrder 0/cupsBitsPerColor 16>>setpagedevice"',
 '*CloseUI: *ColorModel', '*VariablePaperSize: True',
 '*HWMargins: 9.638 14.173 9.638 8.504', '*MaxMediaWidth: "612.284"', '*MaxMediaHeight: "3401.575"',
 '*ParamCustomPageSize Width: 1 points 155.906 612.284',
 '*ParamCustomPageSize Height: 2 points 252.284 3401.575',
 '*ParamCustomPageSize WidthOffset: 3 points 0 0', '*ParamCustomPageSize HeightOffset: 4 points 0 0',
 '*ParamCustomPageSize Orientation: 5 int 0 3',
 '*CustomPageSize True: "pop pop pop <</PageSize[5 -2 roll]/ImagingBBox null/cupsBorderlessScalingFactor 1>>setpagedevice"']
pt = lambda n: f'{n * 72 / 2540:.3f}'
def default_borderless_scale(p):
    if not p['borderless']: return 1.0
    t,l,b,r = extension_margins[2]
    return max((p['width']-l-r)/p['width'], (p['height']-t-b)/p['height'])
for keyword in ('PageSize', 'PageRegion'):
    ppd += [f'*OpenUI *{keyword}/Paper Size: PickOne',f'*OrderDependency: 10 AnySetup *{keyword}',f'*Default{keyword}: A4']
    for p in papers:
        ppd.append(f'*{keyword} {p["key"]}/{p["label"]}: "<</PageSize[{pt(p["width"])} {pt(p["height"])}]/ImagingBBox null/cupsBorderlessScalingFactor {default_borderless_scale(p):.10f}>>setpagedevice"')
    ppd.append(f'*CloseUI: *{keyword}')
ppd += ['*DefaultImageableArea: A4', '*DefaultPaperDimension: A4']
for p in papers:
    t,l,b,r = p['margins'] if not p['borderless'] else [0,0,0,0]
    ppd += [f'*PaperDimension {p["key"]}: "{pt(p["width"])} {pt(p["height"])}"',
            f'*ImageableArea {p["key"]}: "{pt(l)} {pt(b)} {pt(p["width"]-r)} {pt(p["height"]-t)}"']
ppd += ['*OpenGroup: G680Options/Printer Options', '*OpenUI *MediaType/Media Type: PickOne',
        '*OrderDependency: 20 AnySetup *MediaType', '*DefaultMediaType: Plain']
for m in media:
    ppd.append(f'*MediaType {m["key"]}/{m["label"]}: "<</MediaType({m["key"]})>>setpagedevice"')
    ppd.append(f'*G680MediaKeyword {m["key"]}: "{m["keyword"]}"')
ppd += ['*CloseUI: *MediaType', '*OpenUI *G680Quality/Print Quality: PickOne',
        '*OrderDependency: 20 AnySetup *G680Quality', '*DefaultG680Quality: High',
        '*G680Quality Standard/Standard (Custom 3): ""', '*G680Quality High/High (Custom 2): ""',
        '*G680Quality Maximum/Maximum (Custom 1): ""', '*CloseUI: *G680Quality',
        '*OpenUI *G680QualityUI/Quality Selection: PickOne',
        '*OrderDependency: 20 AnySetup *G680QualityUI', '*DefaultG680QualityUI: Auto',
        '*G680QualityUI Auto/Automatic: ""', '*G680QualityUI Standard/Standard: ""',
        '*G680QualityUI High/High: ""', '*G680QualityUI CustomQuality/Custom: ""', '*CloseUI: *G680QualityUI',
        '*OpenUI *G680ColorCorrection/Rendering Intent: PickOne',
        '*OrderDependency: 20 AnySetup *G680ColorCorrection', '*DefaultG680ColorCorrection: Auto',
        '*G680ColorCorrection Auto/Perceptual (Photo): ""',
        '*G680ColorCorrection Off/No Color Correction: ""',
        '*CloseUI: *G680ColorCorrection',
        '*OpenUI *G680BorderlessLevel/Borderless Extension Level: PickOne',
        '*OrderDependency: 20 AnySetup *G680BorderlessLevel', '*DefaultG680BorderlessLevel: 2',
        '*G680BorderlessLevel 0/Minimum (0): ""', '*G680BorderlessLevel 1/Small (1): ""',
        '*G680BorderlessLevel 2/Medium (2): ""', '*G680BorderlessLevel 3/Large (3): ""',
        '*CloseUI: *G680BorderlessLevel',
        '*OpenUI *G680PaperGap/Print Head Height: PickOne',
        '*OrderDependency: 20 AnySetup *G680PaperGap', '*DefaultG680PaperGap: Auto',
        '*G680PaperGap Auto/Printer Default: ""', '*G680PaperGap Wide/Avoid Paper Abrasion: ""',
        '*CloseUI: *G680PaperGap',
        '*OpenUI *G680MismatchMode/Paper Setting Mismatch: PickOne',
        '*OrderDependency: 20 AnySetup *G680MismatchMode', '*DefaultG680MismatchMode: None',
        '*G680MismatchMode None/Do Not Detect: ""', '*G680MismatchMode Auto/Follow Printer Setting: ""',
        '*CloseUI: *G680MismatchMode',
        '*OpenUI *G680Mirror/Mirror Print: Boolean',
        '*OrderDependency: 20 AnySetup *G680Mirror', '*DefaultG680Mirror: False',
        '*G680Mirror False/Off: ""', '*G680Mirror True/On: ""', '*CloseUI: *G680Mirror',
        '*OpenUI *G680PreviewPattern/Preview Color Pattern: Boolean',
        '*OrderDependency: 20 AnySetup *G680PreviewPattern', '*DefaultG680PreviewPattern: False',
        '*G680PreviewPattern False/Off: ""', '*G680PreviewPattern True/On: ""',
        '*CloseUI: *G680PreviewPattern']
for key,label,default,choices in [
        ('G680StapleMargin','Stapling Margin','0', [(str(n),f'{n} mm') for n in range(31)]),
        ('G680StapleSide','Stapling Side','Left', [
            ('Left','Long-side stapling (Left)'),('Right','Long-side stapling (Right)'),
            ('Top','Short-side stapling (Top)'),('Bottom','Short-side stapling (Bottom)')]),
        ('G680Sharpness','Printer Sharpening','Off', [('Off','Off'),('Auto','Automatic'),('On','On')]),
        ('G680ImageCorrection','Printer Image Correction','Off', [('Off','Off'),('Auto','Automatic'),('On','On')])]:
    ppd += [f'*OpenUI *{key}/{label}: PickOne', f'*OrderDependency: 20 AnySetup *{key}', f'*Default{key}: {default}']
    ppd += [f'*{key} {value}/{text}: ""' for value,text in choices]
    ppd.append(f'*CloseUI: *{key}')
for name,label in [('Cyan','Cyan'),('Magenta','Magenta'),('Yellow','Yellow'),
                   ('Brightness','Brightness'),('Contrast','Contrast'),('Tone','Monochrome Tone')]:
    key='G680'+name
    ppd += [f'*OpenUI *{key}/{label}: PickOne', f'*OrderDependency: 20 AnySetup *{key}',
            f'*Default{key}: P0']
    for number in range(-50,51):
        encoded=('N'+str(-number)) if number<0 else ('P'+str(number))
        ppd.append(f'*{key} {encoded}/{number}: ""')
    ppd.append(f'*CloseUI: *{key}')
ppd.append('*CloseGroup: G680Options')
for m in media:
    # The PDE and raster filter resolve quality against the shared media table.
    # PPD quality conflicts invoke macOS's Cancel/Continue alert before the PDE
    # can normalize a new paper choice. Canon instead updates quality silently.
    if not m['borderless']:
        for p in papers:
            if p['borderless']: ppd.append(f'*UIConstraints: *PageSize {p["key"]} *MediaType {m["key"]}')
emit('resources/G680Native.ppd', '\n'.join(ppd)+'\n')
stale = [path for path, data in outputs.items() if not path.exists() or path.read_bytes() != data]
if args.check:
    if stale:
        for path in stale:
            print(f'Stale: {path.relative_to(ROOT)}', file=sys.stderr)
        print('Run python3 scripts/generate_driver.py to refresh these files.', file=sys.stderr)
        raise SystemExit(1)
    print('PASS: checked-in PPD and capability tables match their inputs')
else:
    for path in stale:
        path.write_bytes(outputs[path])
    print(f'Refreshed {len(stale)} files: {len(papers)} named paper choices, {len(media)} media and custom sizes')
