#!/usr/bin/env python3
"""Create a local 4x6 PDF for an explicitly authorized physical test."""
from pathlib import Path
import zlib

ROOT = Path(__file__).resolve().parents[1]
commands = []
def rect(x,y,w,h,r,g,b):
    commands.append(f'{r:.5f} {g:.5f} {b:.5f} rg {x:.4f} {y:.4f} {w:.4f} {h:.4f} re f')
def text(x,y,size,value):
    value=value.replace('\\','\\\\').replace('(','\\(').replace(')','\\)')
    commands.append(f'0 g BT /F1 {size} Tf {x} {y} Td ({value}) Tj ET')

rect(0,0,288,432,1,1,1)
text(13,411,11,'G680 Native - first complete page test')
text(13,397,7,'4 x 6 in / Glossy II / Maximum (Custom 1)')
text(13,385,7,'Canon Color Controls / Standard borderless extension')
text(13,368,7,'Neutral and colour gradients')
ramps=[]
for row,color in enumerate(((1,1,1),(1,0,0),(0,1,0),(0,0,1))):
    # A single image avoids antialias seams between adjacent PDF rectangles.
    ramps.append(bytes(round(i*c) for i in range(256) for c in color))
    commands.append(f'q 256 0 0 16 13 {343-row*20} cm /G{row} Do Q')
colors=((0,0,0),(0,.5,.5),(.5,0,.5),(.5,.5,0),(1,0,0),(0,1,0),(0,0,1),(1,1,0))
text(13,267,7,'Solid colours and light tints')
for row,mix in enumerate((0,.75,.93)):
    for col,color in enumerate(colors):
        rect(13+32*col,242-row*22,29,18,*(c*(1-mix)+mix for c in color))
text(13,184,7,'600 dpi detail: 1, 2, 3, 4 pixel spacing (left to right)')
for col,step in enumerate((1,2,3,4)):
    x0=13+64*col
    for i in range(int(58/(step*.12*2))):
        rect(x0+i*step*.24,145,step*.12,29,0,0,0)
    for i in range(int(29/(step*.12*2))):
        rect(x0,109+i*step*.24,58,step*.12,0,0,0)
text(13,91,7,'Look for a complete page, smooth ramps and consistent detail.')
text(13,79,7,'This chart checks output; it is not an ICC profiling target.')
text(13,67,7,'No calibrated G680 / paper profile is supplied by this driver.')
for y in (8,423):
    for x in range(0,288,12): rect(x,y,6,1,0,0,0)
for x in (8,279):
    for y in range(0,432,12): rect(x,y,1,6,0,0,0)
stream='\n'.join(commands).encode('ascii')
objects=[b'<< /Type /Catalog /Pages 2 0 R >>',
 b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
 b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 288 432] /Resources << /Font << /F1 4 0 R >> /XObject << /G0 6 0 R /G1 7 0 R /G2 8 0 R /G3 9 0 R >> >> /Contents 5 0 R >>',
 b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
 f'<< /Length {len(stream)} >>\nstream\n'.encode()+stream+b'\nendstream']
for ramp in ramps:
    data=zlib.compress(ramp)
    objects.append(f'<< /Type /XObject /Subtype /Image /Width 256 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Interpolate true /Filter /FlateDecode /Length {len(data)} >>\nstream\n'.encode()+data+b'\nendstream')
pdf=bytearray(b'%PDF-1.4\n');offsets=[0]
for i,obj in enumerate(objects,1):
    offsets.append(len(pdf));pdf.extend(f'{i} 0 obj\n'.encode()+obj+b'\nendobj\n')
start=len(pdf)
pdf.extend(f'xref\n0 {len(offsets)}\n0000000000 65535 f \n'.encode())
for offset in offsets[1:]:pdf.extend(f'{offset:010d} 00000 n \n'.encode())
pdf.extend(f'trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n'.encode())
target=ROOT/'build/G680-Native-4x6-Test.pdf';target.parent.mkdir(exist_ok=True)
target.write_bytes(pdf);print(target)
