#!/usr/bin/env python3
"""Uniform Quartz overscan, exact RGB16 crop, proportions and PDF pipeline.

No installation, network requests, or physical printing. Requires NumPy.
"""
import ctypes as C
import json
import math
import os
from pathlib import Path
import subprocess
import sys

import numpy as np

ROOT=Path(__file__).resolve().parents[1];BUILD=ROOT/'build'
sys.path.insert(0,str(ROOT/'scripts'))
from prn_inspect import COMMON, fields, parse
from version import VERSION
OUT=BUILD/f'borderless-{VERSION}';OUT.mkdir(exist_ok=True)

sdk=subprocess.check_output(['xcrun','--show-sdk-path'],text=True).strip()
probe=OUT/'borderless-probe.dylib'
# The probe links the production page modules: geometry, decoding, resampling and PWG output.
MODULES = [str(ROOT / 'src/raster-encoding' / name) for name in
           ['filter-support.c', 'raster-input.c', 'rgb16-resample.c', 'pwg-writer.c', 'borderless.c',
            'paper-geometry.c']]
subprocess.run(['clang','-O2','-dynamiclib','-Wno-deprecated-declarations','-I'+str(BUILD),'-I'+str(ROOT/'src'),
    '-I'+sdk+'/usr/include/libxml2',str(ROOT/'tests/borderless-probe.c'),*MODULES,'-lcups','-lxml2',
    '-framework','Accelerate','-o',str(probe)],check=True)
lib=C.CDLL(str(probe))
lib.borderless_plan.argtypes=[C.c_char_p,C.c_int,C.c_void_p];lib.borderless_plan.restype=C.c_int
lib.borderless_crop.argtypes=[C.c_char_p,C.c_int,C.c_uint,C.c_uint,C.c_void_p];lib.borderless_crop.restype=C.c_int
lib.borderless_write.argtypes=[C.c_char_p,C.c_void_p,C.c_uint,C.c_uint]+[C.c_int]*4
lib.borderless_write.restype=None
papers={p['key']:p for p in json.loads((BUILD/'capabilities.json').read_text())['papers']}
levels=[[0,0,0,0],[-67,-100,-167,-100],[-130,-180,-334,-180],[-200,-280,-500,-280]]
# Decoded PRO-200S coordinate rasters at 600 dpi: Quartz canvas, crop origin, retained samples.
canon_regions = {
    ('Photo4x6Borderless', 0): ([2400, 3600], [0, 0], [2400, 3600]),
    ('Photo4x6Borderless', 1): ([2447, 3671], [0, 15], [2447, 3655]),
    ('Photo4x6Borderless', 2): ([2485, 3728], [0, 17], [2485, 3709]),
    ('Photo4x6Borderless', 3): ([2532, 3798], [0, 33], [2532, 3765]),
    ('Square5Borderless', 2): ([3110, 3110], [12, 0], [3085, 3109]),
    ('A4Borderless', 2): ([5046, 7136], [0, 10], [5045, 7125]),
}
def rounded(value):return math.floor(value+.5) if value>=0 else math.ceil(value-.5)
def plan(p,level=2):
    t,l,b,r=levels[level]
    width,height=p['width']-l-r,p['height']-t-b
    scale=max(width/p['width'],height/p['height'])
    w,h=width*600//2540,height*600//2540
    return {'margins':[t,l,b,r],'scale':scale,'output':[w,h],'level':level,
            'canvas':[rounded(p['width']*600/2540*scale),rounded(p['height']*600/2540*scale)]}
def crop(p,g,w,h):
    canvas,origin,output=canon_regions[p['key'],g['level']]
    assert [w,h]==canvas and g['output']==output
    return origin

geometries=0
for p in papers.values():
    if not p['borderless']:continue
    for level in range(4):
        g=plan(p,level);actual=(C.c_double*9)()
        assert lib.borderless_plan(p['key'].encode(),level,actual)
        assert list(actual[:6])==g['margins']+g['output']
        assert abs(actual[6]-g['scale'])<1e-12 and list(actual[7:])==g['canvas']
        offsets=(C.c_int*2)();w,h=g['canvas'];ow,oh=g['output']
        assert lib.borderless_crop(p['key'].encode(),level,w,h,offsets)
        if (p['key'],level) in canon_regions:
            assert list(offsets)==list(crop(p,g,w,h))
        assert 0<=offsets[0]<=w-ow and 0<=offsets[1]<=h-oh
        geometries+=1
print(f'PASS: {geometries} geometries fit the rendered canvas and all six PRO reference rectangles match')

def info(data):return json.loads(subprocess.check_output([str(BUILD/'pwg-info')],input=data))
def pixels(data,bits):
    raw=subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=data)
    return np.frombuffer(raw,dtype=np.uint16 if bits==16 else np.uint8)
def quantize(a):return ((a.astype(np.uint32)+128)//257).astype(np.uint8)
env=dict(os.environ,PPD=str(BUILD/'G680Native.ppd'))
def render(pdf,options,g):
    # Independent explicit header override; production computes its factors
    # by rewriting each named page choice in a private job PPD instead.
    r=subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster','1','test','Borderless reference','1',
        options+f" cupsBorderlessScalingFactor={g['scale']:.10f}",str(pdf)],env=env,capture_output=True,check=True)
    meta=info(r.stdout);assert meta['bits']==16
    return meta,pixels(r.stdout,16).reshape(meta['height'],meta['width'],3)
def encode(pdf,options,copies='1',stdin=False,success=True):
    command=[str(BUILD/'g680-raster'),'1','test','Borderless test',copies,options]
    r=subprocess.run(command+([] if stdin else [str(pdf)]),input=pdf.read_bytes() if stdin else None,
                     env=env,capture_output=True)
    if not success:
        assert r.returncode and not r.stdout;return r
    assert r.returncode==0,r.stderr.decode(errors='replace')
    assert 'compatibility scaling' not in r.stderr.decode(errors='replace')
    return r
def payloads(r):return [p for _,p in parse(r.stdout) if p]
report={'geometry_combinations':geometries,'cases':[]}

# The actual production crop writer must select the 16-bit ROI before rounding.
original=(np.arange(257*263*3,dtype=np.uint32)%65536).astype(np.uint16).reshape(263,257,3)
destination=OUT/'all-values-crop.pwg'
lib.borderless_write(os.fsencode(destination),original.ctypes.data,257,263,5,7,241,249)
meta=info(destination.read_bytes());actual=pixels(destination.read_bytes(),8).reshape(249,241,3)
assert meta['bits']==8 and np.array_equal(actual,quantize(original[7:256,5:246]))
assert len(np.unique(original))==65536
report['uint16_crop_source_values']=65536
print('PASS: crop writer selects original full-range RGB16 samples and rounds only in the RGB8 output row')

gradient=BUILD/f'precision-{VERSION}/rgb16-gradient.pdf'
assert gradient.exists(),'Run tests/precision.py to create the source PDF fixture'
p=papers['Photo4x6Borderless']
for level in range(4):
    name=f'level-{level}'
    g=plan(p,level)
    options=f'PageSize={p["key"]} MediaType=GlossyII G680BorderlessLevel={level}'
    meta,source=render(gradient,options,g);x,y=crop(p,g,meta['width'],meta['height']);w,h=g['output']
    roi=source[y:y+h,x:x+w]
    expected=quantize(roi)
    r=encode(gradient,options,stdin=name=='level-2');image=payloads(r)[0];output=info(image)
    if name=='level-2':
        defaults=f'PageSize={p["key"]} MediaType=GlossyII'
        default_job=encode(gradient,defaults)
        assert payloads(default_job)==[image]
        config=next(fields(root) for root,_ in parse(default_job.stdout)
                    if fields(root).get(f'{{{COMMON}}}operation')=='SetConfiguration')
        assert [config[f'{{{COMMON}}}printarea_{k}'] for k in ['left','top','width','height']]==['-180','-130','10520','15704']
        # Direct CUPS raster rendering uses the shipped PPD's default factor.
        quartz=subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster','1','test','Default PPD','1',
                               defaults,str(gradient)],env=env,capture_output=True,check=True)
        direct=subprocess.run([str(BUILD/'g680-raster'),'1','test','Default raster','1',defaults],
                              input=quartz.stdout,env=env,capture_output=True,check=True)
        assert b'compatibility scaling' not in direct.stderr and payloads(direct)==[image]
        del quartz,direct
    actual=pixels(image,8).reshape(h,w,3)
    assert (output['width'],output['height'])==(w,h) and output['bits']==8
    assert output['borderless_scale']<=1
    assert np.array_equal(actual,expected),(name,np.abs(actual.astype(int)-expected).max())
    unique=len(np.unique(source[meta['height']//2,:,0]));assert unique>256
    assert abs(meta['borderless_scale']-g['scale'])<1e-6
    row={'case':name,'scale':g['scale'],'quartz':[meta['width'],meta['height']],
         'crop':[x,y],'output':[w,h],'source_bits':16,'distinct_source_levels':unique,
         'output_equals_quantized_source_crop':True}
    report['cases'].append(row)
    print('PASS:',name,'RGB16',row['quartz'],'crop',row['crop'],'->',row['output'],flush=True)
    del source,roi,expected,actual

# Firmware contrast must leave the RGB16 crop and final PWG unchanged.
g=plan(p);options='PageSize=Photo4x6Borderless MediaType=GlossyII'
meta,source=render(gradient,options,g);x,y=crop(p,g,meta['width'],meta['height']);w,h=g['output']
roi=source[y:y+h,x:x+w]
expected=quantize(roi)
r=encode(gradient,options+' G680Contrast=P50');actual=pixels(payloads(r)[0],8).reshape(h,w,3)
assert np.array_equal(actual,expected)
report['firmware_contrast_preserves_source_crop']=True
print('PASS: printer contrast preserves the exact RGB16 crop and final RGB8 quantization')
del source,roi,actual,expected

for mode in ['AP_ColorSyncColorMatching','AP_ApplicationColorMatching']:
    managed_options=options+' AP_ColorMatchingMode='+mode
    meta,source=render(gradient,managed_options,g);x,y=crop(p,g,meta['width'],meta['height'])
    r=encode(gradient,managed_options+' G680Contrast=P50')
    assert np.array_equal(pixels(payloads(r)[0],8).reshape(h,w,3),quantize(source[y:y+h,x:x+w]))
    print('PASS:',mode,'preserves RGB16 crop and bypasses manual contrast')
    del source

# A carried-over global factor must not replace our per-paper job geometry.
normal=payloads(encode(gradient,options))[0]
stale=payloads(encode(gradient,options+' cupsBorderlessScalingFactor=1.7'))[0]
assert normal==stale
report['inherited_global_scale_ignored']=True

# Exercise the real PDF -> Quartz -> native crop path with coloured content.
# Both monochrome and firmware tone must preserve the exact colour payload.
subprocess.run([sys.executable,str(ROOT/'scripts/make_diagnostic.py')],check=True,capture_output=True)
diagnostic=BUILD/'G680-Native-4x6-Test.pdf'
reference=payloads(encode(diagnostic,options))[0]
reference_pixels=pixels(reference,8).reshape(-1,3)
assert np.any(reference_pixels[:,0]!=reference_pixels[:,1])
for tone in ['N30','P0','P30']:
    r=encode(diagnostic,options+' ColorModel=Gray G680Tone='+tone)
    assert payloads(r)==[reference]
    config=next(root for root,_ in parse(r.stdout)
                if fields(root).get(f'{{{COMMON}}}operation')=='SetConfiguration')
    values=fields(config)
    assert values[f'{{{COMMON}}}printcolormode']=='monochrome'
    assert values[f'{{{COMMON}}}printcolormode_intent']=='mono'
    item=config.find(f'.//{{{COMMON}}}color_adjustment_item[@name="tone_x"]')
    assert item.get('name')=='tone_x' and item.text==str({'N30':-30,'P0':0,'P30':30}[tone])
report['pdf_monochrome_and_tone_preserve_color_payload']=True
print('PASS: real coloured PDF preserves identical Quartz/crop/PWG pixels for neutral, cool and warm printer monochrome')
del reference_pixels

# Odd excess widths must not shift the mirrored crop by a pixel.
mirror_paper=papers['Square5Borderless']
mirror_plan=plan(mirror_paper,level=2)
mirror_options='PageSize=Square5Borderless MediaType=GlossyII G680BorderlessLevel=2'
meta,source=render(gradient,mirror_options,mirror_plan)
x,y=crop(mirror_paper,mirror_plan,meta['width'],meta['height']);mw,mh=mirror_plan['output']
assert (meta['width']-mw)%2==1
mirrored=payloads(encode(gradient,mirror_options+' G680Mirror=True'))[0]
assert np.array_equal(pixels(mirrored,8).reshape(mh,mw,3),quantize(source[y:y+mh,x:x+mw][:,::-1]))
report['mirror_preserves_exact_odd_width_crop']=True
del source
print('PASS: stale scale options are ignored; mirroring retains the exact crop at odd canvas widths')

def circle_pdf(path,width,height):
    cx=width/2;cy=height/2;r=min(width,height)*.30;k=r*.5522847498307936
    content=(f'0 g {cx+r} {cy} m {cx+r} {cy+k} {cx+k} {cy+r} {cx} {cy+r} c '
             f'{cx-k} {cy+r} {cx-r} {cy+k} {cx-r} {cy} c '
             f'{cx-r} {cy-k} {cx-k} {cy-r} {cx} {cy-r} c '
             f'{cx+k} {cy-r} {cx+r} {cy-k} {cx+r} {cy} c f').encode()
    objects=[b'<< /Type /Catalog /Pages 2 0 R >>',b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
             f'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {width} {height}] /Contents 4 0 R >>'.encode(),
             f'<< /Length {len(content)} >>\nstream\n'.encode()+content+b'\nendstream']
    pdf=bytearray(b'%PDF-1.4\n');offsets=[0]
    for i,obj in enumerate(objects,1):offsets.append(len(pdf));pdf.extend(f'{i} 0 obj\n'.encode()+obj+b'\nendobj\n')
    start=len(pdf);pdf.extend(b'xref\n0 5\n0000000000 65535 f \n')
    for offset in offsets[1:]:pdf.extend(f'{offset:010d} 00000 n \n'.encode())
    pdf.extend(f'trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n'.encode());path.write_bytes(pdf)

# Wide custom paper uses a centered eight-inch imageable area at 600 dpi.
wide = OUT / 'custom-wide.pdf'
circle_pdf(wide, 216 * 72 / 25.4, 100 * 72 / 25.4)
image = payloads(encode(wide, 'PageSize=Custom.216x100mm MediaType=Plain'))[0]
meta = info(image)
assert meta['width'] == 4800, meta
ys, xs = np.nonzero(pixels(image, 8).reshape(meta['height'], meta['width'], 3)[:, :, 0] < 128)
assert abs(int(xs.max() - xs.min()) - int(ys.max() - ys.min())) <= 1
print('PASS: wide custom paper preserves circle proportions')

# At RGB16/600 dpi these impressions exceed 8 GiB of uncompressed Quartz output.
long_job = OUT / 'a4-circle.pdf'
circle_pdf(long_job, 210 * 72 / 25.4, 297 * 72 / 25.4)
records = parse(encode(long_job, 'PageSize=A4 MediaType=Plain', copies='44').stdout)
assert sum(bool(body) for _, body in records) == 44
assert fields(records[-1][0])[f'{{{COMMON}}}impression_num'] == '44'
del records
print('PASS: 44 RGB A4 impressions fit the streaming renderer')

report['circles']=[]
for key,orientation in [('Photo4x6Borderless',None),('Square5Borderless',None),('Photo4x6Borderless','4')]:
    p=papers[key];path=OUT/(key+('-landscape' if orientation else '')+'.pdf')
    width=p['width']*72/2540;height=p['height']*72/2540
    if orientation:width,height=height,width
    circle_pdf(path,width,height)
    option=f'PageSize={key} MediaType=GlossyII'+(' orientation-requested='+orientation if orientation else '')
    r=encode(path,option);image=payloads(r)[0];meta=info(image)
    data=pixels(image,8).reshape(meta['height'],meta['width'],3)
    mask=data[:,:,0]<128;ys,xs=np.nonzero(mask)
    diameter=[int(xs.max()-xs.min()+1),int(ys.max()-ys.min()+1)]
    assert abs(diameter[0]-diameter[1])<=1,(key,orientation,diameter)
    report['circles'].append({'paper':key,'orientation':orientation,'diameter':diameter})
    print('PASS: circle remains round',key,orientation,diameter,flush=True)

# Truncated PDF and cancellation must leave the entire Canon job private.
bad=OUT/'truncated.pdf';bad.write_bytes(gradient.read_bytes()[:80])
encode(bad,'PageSize=Photo4x6Borderless MediaType=GlossyII',success=False)
cancelled=subprocess.Popen([str(BUILD/'g680-raster'),'1','test','Cancel PDF','1',options],
                           stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=env)
cancelled.stdin.write(b'%PDF');cancelled.stdin.flush();cancelled.terminate()
stdout,stderr=cancelled.communicate(timeout=15);assert cancelled.returncode and not stdout
rendering=subprocess.Popen([str(BUILD/'g680-raster'),'1','test','Cancel Quartz','1',options,str(gradient)],
                           stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=env)
while True:
    line=rendering.stderr.readline()
    assert line,'renderer exited before the cancellation point'
    if b'Rendering PDF with Quartz' in line:break
rendering.terminate()
stdout,stderr=rendering.communicate(timeout=15);assert rendering.returncode and not stdout
report['truncated_and_cancelled_pdf_emit_no_job']=True
(OUT/'results.json').write_text(json.dumps(report,indent=2)+'\n')
print('PASS: malformed/cancelled PDFs emit no partial Canon job')
