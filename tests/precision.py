#!/usr/bin/env python3
"""Check precision in the production raster path; no network or printing."""
from array import array
import ctypes as C
import hashlib
import json
import math
import os
from pathlib import Path
import random
import struct
import subprocess
import sys
import zlib

ROOT=Path(__file__).resolve().parents[1];BUILD=ROOT/'build'
sys.path.insert(0,str(ROOT/'scripts'))
from prn_inspect import COMMON, fields, parse
from version import VERSION
OUT=BUILD/f'precision-{VERSION}';OUT.mkdir(exist_ok=True)
sdk=subprocess.check_output(['xcrun','--show-sdk-path'],text=True).strip()
library=OUT/'precision-probe.dylib'
# The probe links the production page modules: geometry, decoding, resampling and PWG output.
MODULES = [str(ROOT / 'src/raster-encoding' / name) for name in
           ['filter-support.c', 'raster-input.c', 'rgb16-resample.c', 'pwg-writer.c', 'borderless.c',
            'paper-geometry.c']]
subprocess.run(['clang','-O2','-Wall','-Wextra','-Wno-unused-function','-Wno-unused-parameter',
    '-Wno-deprecated-declarations','-dynamiclib','-I'+str(BUILD),'-I'+str(ROOT/'src'),'-I'+sdk+'/usr/include/libxml2',
    str(ROOT/'tests/precision-probe.c'),*MODULES,'-lcups','-lxml2','-framework','Accelerate','-o',str(library)],check=True)
lib=C.CDLL(str(library));U16=C.c_uint16;UINT=C.c_uint;SIZE=C.c_size_t;PTR=C.c_void_p
lib.precision_fixture.argtypes=[C.c_char_p,UINT,UINT,UINT,UINT,UINT,UINT,PTR]
lib.precision_read.argtypes=[C.c_char_p,PTR,SIZE]
lib.precision_adjust.argtypes=[PTR,SIZE,PTR,UINT,UINT,UINT,UINT]
lib.precision_resample.argtypes=[PTR,PTR,UINT,UINT,UINT,UINT]
lib.precision_pwg.argtypes=[C.c_char_p,PTR,UINT,UINT,UINT,UINT]
for name in ['fixture','read','adjust','resample','pwg']:getattr(lib,'precision_'+name).restype=None
def buffer(values):return (U16*len(values))(*values)
def adjust(values,settings,gray=False,mirror=False,width=None):
    pixels=buffer(values);width=width or len(values)//3
    lib.precision_adjust(pixels,len(values)//3,(C.c_int*6)(*settings),gray,mirror,width,len(values)//3//width)
    return list(pixels)
def resample(values,w,h,ow,oh):
    src=buffer(values);dst=(U16*(ow*oh*3))()
    lib.precision_resample(src,dst,w,h,ow,oh);return list(dst)
def fixture(name,values,w,h,bits=16,gray=False,padding=0,pwg=False):
    path=OUT/name
    lib.precision_fixture(os.fsencode(path),w,h,bits,gray,padding,pwg,buffer(values))
    output=(U16*(w*h*3))();lib.precision_read(os.fsencode(path),output,w*h*3)
    return path,list(output)
def decoded(path):
    data=path.read_bytes()
    meta=json.loads(subprocess.check_output([str(BUILD/'pwg-info')],input=data))
    pixels=subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=data)
    return meta,pixels
def q(value):return math.floor(value/257+.5)

report={}
# Every possible full-range sample, with odd row strides and padding.
values=[v for i in range(257*256) for v in (i&65535,(i+21845)&65535,(i+43690)&65535)]
path,result=fixture('rgb16.cups',values,257,256,padding=6)
assert result==values
_,swapped=fixture('rgb16.pwg',values,257,256,pwg=True)
assert swapped==values  # PWG big-endian on wire, native-endian after libcups.
assert adjust(values,[0]*6)==values
report['reader_and_neutral']={'samples':len(values),'distinct_values':len(set(result)),
    'native_and_pwg_input_exact':True}
eight=[i%256 for i in range(17*19*3)]
_,result=fixture('rgb8.cups',eight,17,19,bits=8,padding=6)
assert result==[v*257 for v in eight]
gray=[i*13%65536 for i in range(17*19)]
_,result=fixture('gray16.cups',gray,17,19,gray=True,padding=2)
assert result==[v for v in gray for _ in range(3)]
_,result=fixture('gray8.cups',[v%256 for v in gray],17,19,bits=8,gray=True,padding=3)
assert result==[v%256*257 for v in gray for _ in range(3)]
print('PASS: every RGB16 value survives input/neutral processing; endian conversion, padded rows, RGB8 and gray8/16 inputs')

# An independent normalized reference, not an 8-bit lookup expanded to 16.
def reference(v,c,a):
    x=v/65535
    def exponent(s,d):return 1+s/d if s>=0 else 1/(1-s/d)
    b=max(-50,min(50,a[c]));contrast=max(-50,min(50,a[4]));density=-max(-50,min(50,a[3]))
    y=x**exponent(b,100)
    e=exponent(contrast,50)
    y=.5*(2*y)**e if y<=.5 else 1-.5*(2*(1-y))**e
    if density < -25:
        lift=-(density+25)/100;y=lift+(1-lift)*y**(2/3)
    else:y=y**exponent(density,50)
    if c==0:y+=a[5]*.0016*4*x*(1-x)
    if c==2:y-=a[5]*.0016*4*x*(1-x)
    return math.floor(max(0,min(1,y))*65535+.5)
all_values=[v for i in range(65536) for v in (i,i,i)]
max_error=0
settings_list=[[50,-25,17,20,-30,0],[-50,50,0,-50,50,0],[0,0,0,0,0,20],[0,0,0,0,0,-20]]
for settings in settings_list:
    result=adjust(all_values,settings)
    errors=[abs(v-reference(i//3,i%3,settings)) for i,v in enumerate(result)]
    max_error=max(max_error,max(errors));assert max(errors)<=1
    assert len(set(result[::3]))>256
assert max_error<=1
random.seed(680)
colors=[random.randrange(65536) for _ in range(8192*3)]+[65535]*3+[0]*3
grayed=adjust(colors,[0]*6,gray=True)
for i in range(0,len(colors),3):
    expected=math.floor(sum(w*v for w,v in zip([77/256,151/256,28/256],colors[i:i+3]))+.5)
    assert grayed[i:i+3]==[expected]*3
mirrored=adjust(colors[:17*19*3],[0]*6,mirror=True,width=17)
for y in range(19):
    for x in range(17):assert mirrored[(y*17+x)*3:(y*17+x+1)*3]==colors[(y*17+16-x)*3:(y*17+17-x)*3]
report['adjustments']={'samples':len(all_values)*len(settings_list),'maximum_uint16_error':max_error,
    'gray_and_mirror_preserve_depth':True}
print('PASS: full-range adjustments match a double-precision reference; grayscale, tone, endpoints and mirror retain 16-bit samples')

# Constants with nonzero low bits must stay distinct through real vImage scaling.
for level in [1,127,128,255,256,32880,32920,65407,65535]:
    result=resample([level,level,level]*17*19,17,19,31,27)
    assert all(abs(v-level)<=1 for v in result),(level,min(result),max(result))
    if level==32880:assert all(v%257 for v in result)
lo=resample([32880]*17*19*3,17,19,31,27)
hi=resample([32920]*17*19*3,17,19,31,27)
assert lo!=hi and q(32880)==q(32920)==128
# With contrast, those formerly indistinguishable inputs also yield different
# final 8-bit output. The writer must use the resampled u16 data, then quantize.
writer_checks=[]
for level in [32880,32920]:
    processed=adjust([level]*17*19*3,[0,0,0,0,50,0])
    scaled=resample(processed,17,19,31,27)
    output=OUT/f'contrast-{level}.pwg'
    lib.precision_pwg(os.fsencode(output),buffer(processed),17,19,31,27)
    meta,pixels=decoded(output)
    assert meta['bits']==8 and meta['space']==19
    assert pixels==bytes(q(v) for v in scaled)
    writer_checks.append(pixels)
assert writer_checks[0]!=writer_checks[1]
report['resampling_and_final_quantization']={'sub_byte_inputs_remain_distinct':True,
    'final_pwg_matches_quantized_16bit_resampling':True}
print('PASS: real 16-bit resampling preserves sub-byte differences; final PWG quantization retains a difference that early 8-bit conversion erases')

# A genuine 16-bit PDF gradient must survive the actual Quartz/PPD boundary.
gradient=b''.join(struct.pack('>HHH',i*16,i*16,i*16) for i in range(4096))
image=zlib.compress(gradient);content=b'q 288 0 0 432 0 0 cm /I Do Q'
objects=[b'<< /Type /Catalog /Pages 2 0 R >>',b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 288 432] /Resources << /XObject << /I 5 0 R >> >> /Contents 4 0 R >>',
    f'<< /Length {len(content)} >>\nstream\n'.encode()+content+b'\nendstream',
    f'<< /Type /XObject /Subtype /Image /Width 4096 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 16 /Interpolate true /Filter /FlateDecode /Length {len(image)} >>\nstream\n'.encode()+image+b'\nendstream']
pdf=bytearray(b'%PDF-1.5\n');offsets=[0]
for i,obj in enumerate(objects,1):offsets.append(len(pdf));pdf.extend(f'{i} 0 obj\n'.encode()+obj+b'\nendobj\n')
start=len(pdf);pdf.extend(f'xref\n0 6\n0000000000 65535 f \n'.encode())
for offset in offsets[1:]:pdf.extend(f'{offset:010d} 00000 n \n'.encode())
pdf.extend(f'trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n'.encode())
source=OUT/'rgb16-gradient.pdf';source.write_bytes(pdf)
env=dict(os.environ,PPD=str(BUILD/'G680Native.ppd'))
base='PageSize=Photo4x6Borderless MediaType=GlossyII G680BorderlessLevel=0'
# Legacy single-channel raster sources still request printer monochrome.
# Firmware tone must not create a host tint even for already-gray input.
for bits in [8,16]:
    path=OUT/f'gray{bits}.cups'
    payloads=[]
    for tone in ['P0','P30']:
        job=subprocess.run([str(BUILD/'g680-raster'),'1','test','Gray input','1',
            base+' G680Tone='+tone],input=path.read_bytes(),env=env,capture_output=True,check=True).stdout
        records=parse(job)
        config=next(r for r,_ in records if fields(r).get(f'{{{COMMON}}}operation')=='SetConfiguration')
        values=fields(config)
        assert values[f'{{{COMMON}}}printcolormode']=='monochrome'
        assert values[f'{{{COMMON}}}printcolormode_intent']=='mono'
        payload=next(p for _,p in records if p);payloads.append(payload)
        if tone=='P0':
            raw=subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=payload)
            assert raw[::3]==raw[1::3]==raw[2::3]
    assert payloads[0]==payloads[1]
report['legacy_gray_input']={'bits':[8,16],'firmware_tone_preserves_payload':True}
print('PASS: gray8/gray16 inputs keep equal RGB samples and firmware tone leaves their PWG pixels unchanged')
job_levels=[]
for level in [32880,32920]:
    input_path,_=fixture(f'job-{level}.cups',[level]*17*19*3,17,19)
    job=subprocess.run([str(BUILD/'g680-raster'),'1','test','Precision','1',base+' G680Contrast=P50'],
        input=input_path.read_bytes(),env=env,capture_output=True,check=True).stdout
    payload=next(p for _,p in parse(job) if p)
    emitted=subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=payload)
    expected_level=q(level)
    assert set(emitted)=={expected_level}
    job_levels.append(expected_level)
assert job_levels==[128,128],job_levels
report['resampling_and_final_quantization']['complete_job_sub_byte_contrast_levels']=job_levels
quartz=subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster','1','test','Precision','1',base+' cupsBorderlessScalingFactor=1',str(source)],
    env=env,capture_output=True,check=True).stdout
meta=json.loads(subprocess.check_output([str(BUILD/'pwg-info')],input=quartz))
assert meta['bits']==16 and (meta['width'],meta['height'])==(2400,3600)
raw=subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=quartz)
samples=array('H');samples.frombytes(raw)
unique=len(set(samples[1800*2400*3:1801*2400*3:3]));assert unique>256,unique
expected=bytes((v+128)//257 for v in samples)
matching_levels={}
for suffix in ['', ' AP_ColorMatchingMode=AP_ColorSyncColorMatching']:
    rendered=quartz
    target=expected
    if suffix:
        rendered=subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster','1','test','Precision','1',base+suffix+' cupsBorderlessScalingFactor=1',str(source)],
            env=env,capture_output=True,check=True).stdout
        managed_meta=json.loads(subprocess.check_output([str(BUILD/'pwg-info')],input=rendered))
        assert managed_meta['bits']==16
        managed=array('H');managed.frombytes(subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=rendered))
        managed_levels=len(set(managed[1800*2400*3:1801*2400*3:3]))
        assert managed_levels>256,managed_levels
        matching_levels['colorsync']=managed_levels
        target=bytes((v+128)//257 for v in managed)
        del managed
    job=subprocess.run([str(BUILD/'g680-raster'),'1','test','Precision','1',base+suffix],
        input=rendered,env=env,capture_output=True,check=True).stdout
    payload=next(p for _,p in parse(job) if p)
    emitted=subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=payload)
    assert emitted==target
# Malformed 16-bit input must still leave stdout empty.
bad=subprocess.run([str(BUILD/'g680-raster'),'1','test','Precision','1',base],
    input=quartz[:-32],env=env,capture_output=True)
assert bad.returncode and not bad.stdout
report['quartz']={'bits_per_component':meta['bits'],'distinct_middle_row_levels':unique,
    'colorsync_distinct_middle_row_levels':matching_levels['colorsync'],
    'neutral_and_colorsync_output_exact':True,'truncated_input_emits_no_job':True,
    'final_pixels_sha256':hashlib.sha256(expected).hexdigest()}
(OUT/'results.json').write_text(json.dumps(report,indent=2)+'\n')
print(f'PASS: actual Quartz emits RGB16 with {unique} gradient levels; complete filter writes exactly the final RGB8 quantization and rejects truncated jobs')
