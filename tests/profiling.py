#!/usr/bin/env python3
"""Measure chart RGB preservation through real Quartz and native PWG output.

No CUPS jobs are submitted and no printer/backend is contacted. Results and
synthetic input charts are retained under build/profiling-<version>/.
"""
import hashlib
from array import array
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
sys.path.insert(0, str(ROOT / 'scripts'))
from prn_inspect import COMMON, fields, parse
from version import VERSION

OUT = BUILD / f'profiling-{VERSION}'
OUT.mkdir(exist_ok=True)
PROFILES = Path('/System/Library/ColorSync/Profiles')
COLORS = [(r, g, b) for r in range(0, 256, 17)
          for g in range(0, 256, 17) for b in range(0, 256, 17)]
COLORS += [(v, v, v) for v in range(256)]
COLORS += [(v, (73*v+19) % 256, (151*v+97) % 256) for v in range(256)]
COLS, ROWS = 64, 72
assert len(COLORS) == COLS * ROWS == 4608


def pdf(name, profile=None, vector=False):
    """Exact 8-bit chart values, isolated from image editors and PDF generators."""
    objects = [b'<< /Type /Catalog /Pages 2 0 R >>',
               b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>']
    space = b'/DeviceRGB' if profile is None else b'[/ICCBased 6 0 R]'
    if vector:
        commands = []
        for i, (r, g, b) in enumerate(COLORS):
            x = 24 + (i % COLS) * 240 / COLS
            y = 408 - (i // COLS + 1) * 384 / ROWS
            commands.append(f'{r/255:.9f} {g/255:.9f} {b/255:.9f} rg '
                            f'{x:.9f} {y:.9f} {240/COLS:.9f} {384/ROWS:.9f} re f\n')
        content = ''.join(commands).encode()
        resources = b'<< >>'
    else:
        content = b'q 240 0 0 384 24 24 cm /I Do Q'
        resources = b'<< /XObject << /I 5 0 R >> >>'
    objects += [b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 288 432] '
                b'/Resources ' + resources + b' /Contents 4 0 R >>',
                f'<< /Length {len(content)} >>\nstream\n'.encode() + content + b'\nendstream']
    if not vector:
        # Give each patch a real interior in the source image. A one-pixel
        # patch has no interior when Quartz interpolates during enlargement,
        # even when the PDF /Interpolate preference is false.
        tile = 16
        rows = [b''.join(bytes(color) * tile for color in COLORS[y*COLS:(y+1)*COLS])
                for y in range(ROWS)]
        pixels = zlib.compress(b''.join(row * tile for row in rows))
        objects.append(f'<< /Type /XObject /Subtype /Image /Width {COLS*tile} /Height {ROWS*tile} '
                       f'/BitsPerComponent 8 /Interpolate false /Filter /FlateDecode '
                       f'/Length {len(pixels)} /ColorSpace '.encode() + space +
                       b' >>\nstream\n' + pixels + b'\nendstream')
    if profile is not None:
        data = zlib.compress(profile.read_bytes())
        objects.append(f'<< /N 3 /Alternate /DeviceRGB /Filter /FlateDecode /Length {len(data)} >>\nstream\n'.encode()
                       + data + b'\nendstream')
    result = bytearray(b'%PDF-1.5\n')
    offsets = [0]
    for i, obj in enumerate(objects, 1):
        offsets.append(len(result))
        result.extend(f'{i} 0 obj\n'.encode() + obj + b'\nendobj\n')
    xref = len(result)
    result.extend(f'xref\n0 {len(objects)+1}\n0000000000 65535 f \n'.encode())
    for offset in offsets[1:]:
        result.extend(f'{offset:010d} 00000 n \n'.encode())
    result.extend(f'trailer\n<< /Size {len(objects)+1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode())
    path = OUT / name
    path.write_bytes(result)
    return path


def run(command, **kwargs):
    process = subprocess.run([str(v) for v in command], capture_output=True, **kwargs)
    assert process.returncode == 0, process.stderr.decode(errors='replace')
    return process


def inspect(job):
    records = parse(job)
    config = next(fields(r) for r, _ in records
                  if r.find(f'.//{{{COMMON}}}operation').text == 'SetConfiguration')
    payload, = [p for _, p in records if p]
    meta = json.loads(run([BUILD / 'pwg-info'], input=payload).stdout)
    raw = run([BUILD / 'pwg-info', '--pixels'], input=payload).stdout
    assert meta['bits'] == 8 and meta['space'] == 19
    assert (meta['width'], meta['height']) == (2239, 3411), meta
    errors, examples = [], []
    changed_patches = 0
    # Bordered 4x6 geometry: top 3 mm, left 3.4 mm, at 600 dpi.
    # Check a 5x5 area far from each patch edge. Edge interpolation is not a
    # color transform, and is deliberately not counted as a patch-value error.
    for i, expected in enumerate(COLORS):
        x = round((24 + (i % COLS + .5) * 240 / COLS) * 600 / 72 - 340 * 600 / 2540)
        y = round((24 + (i // COLS + .5) * 384 / ROWS) * 600 / 72 - 300 * 600 / 2540)
        changed = False
        for dy in range(-2, 3):
            for dx in range(-2, 3):
                offset = ((y+dy) * meta['width'] + x+dx) * 3
                actual = tuple(raw[offset:offset+3])
                delta = max(abs(a-b) for a, b in zip(actual, expected))
                errors.append(delta)
                changed |= bool(delta)
                if delta and len(examples) < 5 and not (dx or dy):
                    examples.append({'index': i, 'expected': expected, 'actual': actual})
        changed_patches += changed
    return {'patches': len(COLORS), 'checked_pixels': len(errors),
            'changed_patches': changed_patches, 'maximum_channel_error': max(errors),
            'examples': examples, 'width': meta['width'], 'height': meta['height'],
            'pixel_sha256': meta['pixel_sha256'],
            'intent': config[f'{{{COMMON}}}printcolormode_intent'],
            'color_mode': config[f'{{{COMMON}}}printcolormode'],
            'sharpness': config['{http://www.canon.com/ns/cmd/2008/07/canon/}sharpness'],
            'image_correction': config['{http://www.canon.com/ns/cmd/2008/07/canon/}imagecorrection']}


def main():
    charts = {
        'device-rgb-image': pdf('device-rgb-image.pdf'),
        'device-rgb-vector': pdf('device-rgb-vector.pdf', vector=True),
        'srgb-image': pdf('srgb-image.pdf', PROFILES / 'sRGB Profile.icc'),
        'adobe-rgb-image': pdf('adobe-rgb-image.pdf', PROFILES / 'AdobeRGB1998.icc'),
    }
    binaries = {'built': (BUILD / 'g680-raster', BUILD / 'G680Native.ppd')}
    installed = Path('/Library/Printers/G680Native/filter/g680-raster')
    ppds = list(Path('/etc/cups/ppd').glob('G680_Native_*.ppd'))
    if installed.exists() and len(ppds) == 1:
        binaries['installed'] = installed, ppds[0]
    base = ('PageSize=Photo4x6 MediaType=GlossyII ColorModel=RGB '
            'G680QualityUI=High G680Quality=High G680Mirror=False ')
    modes = {
        'no-correction': 'AP_ColorMatchingMode=AP_VendorColorMatching G680ColorCorrection=Off',
        'no-correction-stale-effects': ('AP_ColorMatchingMode=AP_VendorColorMatching G680ColorCorrection=Off '
                                       'G680Cyan=P50 G680Magenta=N50 G680Yellow=P25 '
                                       'G680Brightness=P30 G680Contrast=N30 G680Tone=P20 '
                                       'G680Sharpness=On G680ImageCorrection=On'),
        'colorsync': 'AP_ColorMatchingMode=AP_ColorSyncColorMatching G680ColorCorrection=Off',
    }
    report = {'version': VERSION,
              'system': run(['/usr/bin/sw_vers']).stdout.decode(),
              'charts': {}, 'binaries': {}, 'cases': {}, 'raster_passthrough': {}}
    for name, path in charts.items():
        report['charts'][name] = {'path': str(path.relative_to(ROOT)),
                                  'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
    for binary_name, (binary, ppd) in binaries.items():
        report['binaries'][binary_name] = {'path': str(binary), 'ppd': str(ppd),
                                           'sha256': hashlib.sha256(binary.read_bytes()).hexdigest()}
        env = dict(os.environ, PPD=str(ppd))
        for chart_name, chart in charts.items():
            for mode_name, mode in modes.items():
                key = f'{binary_name}/{chart_name}/{mode_name}'
                process = run([binary, '1', 'test', 'Profiling RGB verification', '1', base+mode, chart], env=env)
                (OUT / (key.replace('/', '-') + '.log')).write_bytes(process.stderr)
                result = inspect(process.stdout)
                report['cases'][key] = result
                assert result['intent'] == 'none' and result['color_mode'] == 'color'
                assert result['sharpness'] == result['image_correction'] == 'OFF'
                print(f'{key}: {result["changed_patches"]}/{result["patches"]} changed, '
                      f'max channel error {result["maximum_channel_error"]}', flush=True)
                (OUT / 'results.json').write_text(json.dumps(report, indent=2)+'\n')
        # Check every channel of every pixel at the Quartz -> PWG boundary,
        # separately from original chart -> final patch interior comparisons.
        options = base + modes['no-correction']
        rendered = run(['/usr/libexec/cups/filter/cgpdftoraster', '1', 'test',
                        'Profiling intermediate raster', '1', options,
                        charts['device-rgb-image']], env=env).stdout
        meta = json.loads(run([BUILD / 'pwg-info'], input=rendered).stdout)
        assert meta['bits'] == 16
        samples = array('H')
        samples.frombytes(run([BUILD / 'pwg-info', '--pixels'], input=rendered).stdout)
        expected_hash = hashlib.sha256(bytes((v+128)//257 for v in samples)).hexdigest()
        del samples
        job = run([binary, '1', 'test', 'Profiling raw raster', '1', options],
                  input=rendered, env=env).stdout
        del rendered
        result = inspect(job)
        assert result['pixel_sha256'] == expected_hash
        assert result['pixel_sha256'] == report['cases'][f'{binary_name}/device-rgb-image/no-correction']['pixel_sha256']
        report['raster_passthrough'][binary_name] = {
            'all_pixels_exact_after_final_rgb16_to_rgb8_rounding': True,
            'pixels': meta['width'] * meta['height'],
            'channel_values': meta['width'] * meta['height'] * 3,
            'expected_and_actual_sha256': expected_hash}
        print(f'PASS: {binary_name}: all {meta["width"]*meta["height"]*3} raster channel values preserved', flush=True)
        # Exercise CUPS's real PDF filter graph with an isolated staged PPD;
        # cupsfilter writes stdout and does not submit or send any print job.
        with tempfile.TemporaryDirectory(prefix='cups-', dir=OUT) as directory:
            staged = Path(directory) / 'test.ppd'
            staged.write_text(ppd.read_text().replace(
                '/Library/Printers/G680Native/filter/g680-raster', str(binary)))
            for chart_name in ['device-rgb-image', 'device-rgb-vector']:
                command = ['/usr/sbin/cupsfilter', '-e', '-p', staged, '-m', 'printer/g680']
                for item in options.split():
                    command.extend(['-o', item])
                command.append(charts[chart_name])
                process = run(command)
                key = f'{binary_name}/{chart_name}/cups-filter-graph'
                (OUT / (key.replace('/', '-') + '.log')).write_bytes(process.stderr)
                result = inspect(process.stdout)
                report['cases'][key] = result
                assert result['maximum_channel_error'] == 0
                assert result['intent'] == 'none' and result['color_mode'] == 'color'
                assert result['pixel_sha256'] == report['cases'][f'{binary_name}/{chart_name}/no-correction']['pixel_sha256']
                print(f'PASS: {key}: all {result["patches"]} patches exact', flush=True)
        (OUT / 'results.json').write_text(json.dumps(report, indent=2)+'\n')
    # Record measurements before enforcing the profiling-path requirement.
    for key, result in report['cases'].items():
        if ('/device-rgb-' in key or '/srgb-image/' in key) and '/no-correction' in key:
            assert result['maximum_channel_error'] == 0, (key, result)
        if key.endswith('/no-correction-stale-effects'):
            assert result['pixel_sha256'] == report['cases'][key.replace('/no-correction-stale-effects', '/no-correction')]['pixel_sha256']
        if '/adobe-rgb-image/' in key:
            assert result['changed_patches'] > 0, 'Tagged-source conversion control did not exercise a conversion'
        if key.startswith('installed/'):
            assert result['pixel_sha256'] == report['cases'][key.replace('installed/', 'built/', 1)]['pixel_sha256']
    print(f'PASS: untagged DeviceRGB charts survive correction-off exactly; results: {OUT / "results.json"}')


if __name__ == '__main__':
    main()
