#!/usr/bin/env python3
"""Decode real PDF/raster jobs to check binding margins; never submit a job."""
import json
import os
from pathlib import Path
import subprocess
import sys

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
OUT = BUILD / 'stapling'
OUT.mkdir(exist_ok=True)
sys.path.insert(0, str(ROOT / 'scripts'))
from prn_inspect import COMMON, fields, parse

env = dict(os.environ, PPD=str(BUILD / 'G680Native.ppd'))
papers = {p['key']: p for p in json.loads((BUILD / 'capabilities.json').read_text())['papers']}


def fixture(page):
    p = papers[page]
    pt = 72 / 2540
    w, h = p['width'] * pt, p['height'] * pt
    t, l, b, r = [max(0, n) * pt for n in p['margins']]
    # A dark background exposes white binding margins. Small coloured squares
    # at all printable corners expose accidental cropping instead of fitting.
    size, pad = 4 * 72 / 25.4, .5 * 72 / 25.4
    stream = f'.25 .25 .25 rg 0 0 {w} {h} re f\n'
    for (x, y), color in zip([(l+pad, b+pad), (w-r-pad-size, b+pad),
                             (l+pad, h-t-pad-size), (w-r-pad-size, h-t-pad-size)],
                            ['1 0 0', '0 1 0', '0 0 1', '1 1 0']):
        stream += f'{color} rg {x} {y} {size} {size} re f\n'
    objects = [b'<</Type/Catalog/Pages 2 0 R>>', b'<</Type/Pages/Count 1/Kids[3 0 R]>>',
               f'<</Type/Page/Parent 2 0 R/MediaBox[0 0 {w} {h}]/Resources<<>>/Contents 4 0 R>>'.encode(),
               f'<</Length {len(stream)}>>\nstream\n{stream}endstream'.encode()]
    data = b'%PDF-1.4\n'
    offsets = [0]
    for i, obj in enumerate(objects, 1):
        offsets.append(len(data))
        data += f'{i} 0 obj\n'.encode() + obj + b'\nendobj\n'
    start = len(data)
    data += b'xref\n0 5\n0000000000 65535 f \n'
    data += b''.join(f'{offset:010d} 00000 n \n'.encode() for offset in offsets[1:])
    data += f'trailer<</Size 5/Root 1 0 R>>\nstartxref\n{start}\n%%EOF\n'.encode()
    path = OUT / (page + '.pdf')
    path.write_bytes(data)
    return path


def encode(source, options, success=True):
    result = subprocess.run([str(BUILD / 'g680-raster'), '1', 'test', 'Stapling test', '1', options, str(source)],
                            env=env, capture_output=True)
    if not success:
        assert result.returncode and not result.stdout, result.stderr.decode()
        return
    assert result.returncode == 0, result.stderr.decode()
    records = parse(result.stdout)
    config = next(fields(r) for r, _ in records
                  if r.find(f'.//{{{COMMON}}}operation').text == 'SetConfiguration')
    payload = next(b for _, b in records if b)
    meta = json.loads(subprocess.check_output([str(BUILD / 'pwg-info')], input=payload))
    raw = subprocess.check_output([str(BUILD / 'pwg-info'), '--pixels'], input=payload)
    return config, payload, np.frombuffer(raw, np.uint8).reshape(meta['height'], meta['width'], 3)


source = fixture('Card')
base = 'PageSize=Card MediaType=GlossyII G680ColorCorrection=Off'
config, original, image = encode(source, base)
h, w, _ = image.shape
assert np.all(np.any(image < 250, axis=2))
for side in ['Left', 'Right', 'Top', 'Bottom']:
    assert encode(source, base + f' G680StapleMargin=0 G680StapleSide={side}')[1] == original
    for margin in [1, 10, 30]:
        c, _, pixels = encode(source, base + f' G680StapleMargin={margin} G680StapleSide={side}')
        assert c == config, 'Host binding must preserve device paper/print-area geometry'
        yy, xx = np.nonzero(np.any(pixels < 250, axis=2))
        left, right, top, bottom = int(xx.min()), w-1-int(xx.max()), int(yy.min()), h-1-int(yy.max())
        edges = dict(Left=left, Right=right, Top=top, Bottom=bottom)
        assert abs(edges[side] * 25.4 / 600 - margin) <= 25.4 / 600
        opposite = dict(Left='Right', Right='Left', Top='Bottom', Bottom='Top')[side]
        assert edges[opposite] == 0
        assert abs((left-right) if side in ['Top', 'Bottom'] else (top-bottom)) <= 1
        printed_w, printed_h = int(xx.max()-xx.min()+1), int(yy.max()-yy.min()+1)
        assert abs(printed_w / w - printed_h / h) <= 1 / min(w, h), 'Aspect ratio changed'
        for color in [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0]]:
            assert np.count_nonzero(np.all(pixels == color, axis=2)) > 100, 'A corner was cropped'
print('PASS: 1/10/30 mm at all four edges, uniform fitting, retained corners, unchanged device geometry; zero is byte-identical')

# Exercise the accepted legacy raster input as well as the direct PDF path.
raster = OUT / 'Card.raster'
result = subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster', '1', 'test', 'Stapling raster', '1', base, str(source)],
                        env=env, capture_output=True, check=True)
raster.write_bytes(result.stdout)
options = base + ' G680StapleMargin=10 G680StapleSide=Left'
assert encode(raster, options)[1] == encode(source, options)[1]
_, _, mirrored = encode(source, options + ' G680Mirror=True')
assert all(np.any(np.all(mirrored == color, axis=2)) for color in [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0]])
assert np.all(mirrored[:, :236] == 255), 'Mirror moved the physical binding edge'
print('PASS: PDF and legacy raster agree; mirroring preserves the selected physical binding edge')

borderless = fixture('Photo4x6Borderless')
options = 'PageSize=Photo4x6Borderless MediaType=GlossyII G680BorderlessLevel=0'
normal = encode(borderless, options)[1]
for side in ['Left', 'Right', 'Top', 'Bottom']:
    assert encode(borderless, options + f' G680StapleMargin=30 G680StapleSide={side}')[1] == normal
for invalid in ['G680StapleMargin=-1', 'G680StapleMargin=31', 'G680StapleMargin=1.5',
                'G680StapleMargin=garbage', 'G680StapleSide=Diagonal']:
    encode(source, base + ' ' + invalid, success=False)
print('PASS: borderless ignores saved binding settings; invalid margins/sides fail before emitting a job')
