#!/usr/bin/env python3
"""Verify new controls in decoded print data, without contacting a printer."""
import json
from array import array
import os
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1];BUILD=ROOT/'build'
sys.path.insert(0,str(ROOT/'scripts'))
from prn_inspect import COMMON,fields,parse
env=dict(os.environ,PPD=str(BUILD/'G680Native.ppd'))
subprocess.run([sys.executable,str(ROOT/'scripts/make_diagnostic.py')],check=True,capture_output=True)
base='PageSize=Photo4x6Borderless MediaType=GlossyII G680BorderlessLevel=0'
def render(options):
    # Exercise legacy, unexpanded raster input. The PDF/overscan route has its
    # own independent crop/proportion tests in borderless.py.
    return subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster','1','test','Controls test','1',options+' cupsBorderlessScalingFactor=1',
                           str(BUILD/'G680-Native-4x6-Test.pdf')],env=env,capture_output=True,check=True).stdout
def encode(raster,options,success=True):
    p=subprocess.run([str(BUILD/'g680-raster'),'1','test','Controls test','1',options],input=raster,env=env,capture_output=True)
    if not success:assert p.returncode and not p.stdout;return
    assert p.returncode==0,p.stderr.decode()
    records=parse(p.stdout)
    job=next(fields(r) for r,_ in records if r.find(f'.//{{{COMMON}}}operation').text=='SetJobConfiguration')
    assert job[f'{{{COMMON}}}mismatch_mode']==('auto' if 'G680MismatchMode=Auto' in options else 'none')
    config_root=next(r for r,_ in records if r.find(f'.//{{{COMMON}}}operation').text=='SetConfiguration')
    config=fields(config_root)
    # All adjustments are explicit printer-side fields, including neutral resets.
    items=config_root.findall(f'.//{{{COMMON}}}color_adjustment_item')
    assert len(items)==6
    adjustments={e.get('name'):e.text for e in items}
    assert set(adjustments)=={'cyan','magenta','yellow','brightness','contrast','tone_x'}
    assert all(-50<=int(v)<=50 for v in adjustments.values())
    config.update(adjustments)
    assert config[f'{{{COMMON}}}grayscale_through_mode']=='OFF'
    payload=next(b for _,b in records if b)
    meta=json.loads(subprocess.check_output([str(BUILD/'pwg-info')],input=payload))
    return config,payload,meta
def raw_pixels(payload):return subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=payload)
def pixels(payload):
    meta=json.loads(subprocess.check_output([str(BUILD/'pwg-info')],input=payload))
    data=raw_pixels(payload)
    if meta['bits']==8:return data
    assert meta['bits']==16
    samples=array('H');samples.frombytes(data)
    return bytes((v+128)//257 for v in samples)
def field(config,name):return config[f'{{{COMMON}}}'+name]
raster=render(base)
config,payload,meta=encode(raster,base);original=pixels(payload)
c,p,m=encode(raster,base+' G680MismatchMode=Auto G680ColorCorrection=Off')
assert field(c,'printcolormode_intent')=='none' and pixels(p)==original
c,p,m=encode(raster,base+' G680MismatchMode=None G680ColorCorrection=Auto')
assert field(c,'printcolormode_intent')=='correct'
print('PASS: paper detection emits auto/none; both rendering-intent choices emit the corresponding G680 correction command')
assert (meta['width'],meta['height'])==(2400,3600)
for level,margins in enumerate([(0,0,0,0),(-67,-100,-167,-100),(-130,-180,-334,-180),(-200,-280,-500,-280)]):
    c,p,m=encode(raster,base.replace('G680BorderlessLevel=0', f'G680BorderlessLevel={level}'))
    top,left,bottom,right=margins
    assert [int(field(c,'printarea_'+k)) for k in ['top','left','height','width']]==[top,left,15240-top-bottom,10160-left-right]
    assert m['width']==(10160-left-right)*600//2540
    assert m['height']==(15240-top-bottom)*600//2540
print('PASS: all four borderless slider positions use the G680 capability margins')

c,p,m=encode(raster,base+' G680Mirror=True G680PaperGap=Wide');mirrored=pixels(p)
assert field(c,'papergap')=='wide'
for row in [0,1,8,256,900,1200,1800,2400,3200,3599]:
    start=row*2400*3;source=original[start:start+7200]
    expected=b''.join(source[x:x+3] for x in range(7197,-1,-3))
    assert mirrored[start:start+7200]==expected
assert mirrored!=original
print('PASS: mirror output reverses complete RGB rows; abrasion control emits papergap=wide')

for option,key,value in [('G680Cyan=P30','cyan',30),('G680Magenta=N20','magenta',-20),
                         ('G680Yellow=P50','yellow',50),('G680Brightness=P20','brightness',20),
                         ('G680Contrast=N20','contrast',-20)]:
    c,p,_=encode(raster,base+' '+option)
    assert p==payload and c[key]==str(value)
    assert all(c[k]=='0' for k in ['cyan','magenta','yellow','brightness','contrast','tone_x'] if k!=key)
print('PASS: CMY, brightness and contrast are printer fields and preserve the exact RGB PWG payload')

vendor='http://www.canon.com/ns/cmd/2008/07/canon/'
assert 'G680ColorProcessing' not in (BUILD/'G680Native.ppd').read_text()
for value in [-50,50]:
    sign='N50' if value<0 else 'P50'
    options=base+' '+ ' '.join('G680'+key+'='+sign for key in ['Cyan','Magenta','Yellow','Brightness','Contrast'])
    _,expected,_=encode(raster,options)
    c,p,_=encode(raster,options+' G680Sharpness=On G680ImageCorrection=Auto')
    assert c[f'{{{vendor}}}sharpness']=='ON' and c[f'{{{vendor}}}imagecorrection']=='auto'
    assert p==expected==payload
    assert all(c[k]==str(value) for k in ['cyan','magenta','yellow','brightness','contrast'])
for mode,expected in [('Off','OFF'),('Auto','auto'),('On','ON')]:
    c,p,_=encode(raster,base+f' G680Sharpness={mode} G680ImageCorrection={mode}')
    assert c[f'{{{vendor}}}sharpness']==c[f'{{{vendor}}}imagecorrection']==expected
    assert pixels(p)==original
print('PASS: printer-side adjustments preserve pixels; sharpening/correction retain independent three-state commands')

c,p,m=encode(raster,base+' G680Cyan=P30 G680Brightness=P20 G680ColorCorrection=Auto AP_ColorMatchingMode=AP_ColorSyncColorMatching')
assert field(c,'printcolormode_intent')=='none' and pixels(p)==original
print('PASS: ColorSync bypasses manual adjustments and printer correction')

gray_options=base+' ColorModel=Gray';gray=render(gray_options)
gray_input=pixels(gray)
assert any(gray_input[i]!=gray_input[i+1] or gray_input[i+1]!=gray_input[i+2]
           for i in range(0,len(gray_input),3)), 'Quartz discarded RGB before printer monochrome conversion'
_,rgb_reference,_=encode(gray,base)
c,p,m=encode(gray,gray_options);native_gray=pixels(p)
assert p==rgb_reference and native_gray==gray_input
assert field(c,'printcolormode')=='monochrome' and field(c,'printcolormode_intent')=='mono'
assert c['tone_x']=='0'
# Stale CMY is cleared in B&W; brightness/contrast go to firmware.
c,p,_=encode(gray,gray_options+' G680Cyan=P50 G680Magenta=N50 G680Yellow=P30')
assert p==rgb_reference and all(c[k]=='0' for k in ['cyan','magenta','yellow'])
for setting in ['G680Brightness=P20','G680Contrast=P20']:
    _,reference,_=encode(gray,base+' '+setting)
    c,p,_=encode(gray,gray_options+' '+setting)
    assert p==reference==rgb_reference and c['tone_x']=='0'
    key='brightness' if 'Brightness' in setting else 'contrast'
    assert c[key]=='20'
print('PASS: B&W preserves the colour PWG payload; stale CMY is cleared and firmware receives brightness/contrast')
for value in [-50,-30,-20,0,20,30,50]:
    option=('N' if value<0 else 'P')+str(abs(value))
    c,p,_=encode(gray,gray_options+' G680Tone='+option)
    assert p==rgb_reference and c['tone_x']==str(value)
    assert field(c,'printcolormode')=='monochrome' and field(c,'printcolormode_intent')=='mono'
print('PASS: cool/warm/custom tone -50..50 is printer-side tone_x; every tested tone preserves the identical RGB payload')
c,p,m=encode(gray,gray_options+' G680Tone=P20 AP_ColorMatchingMode=AP_ColorSyncColorMatching')
assert p==rgb_reference and field(c,'printcolormode')=='monochrome' and c['tone_x']=='0'
print('PASS: ColorSync B&W preserves RGB and clears printer tone')
for mode in ['AP_ColorSyncColorMatching','AP_ApplicationColorMatching']:
    c,p,_=encode(raster,base+' G680Cyan=P30 G680Brightness=P20 G680Sharpness=On G680ImageCorrection=On AP_ColorMatchingMode='+mode)
    assert pixels(p)==original and all(c[k]=='0' for k in ['cyan','magenta','yellow','brightness','contrast','tone_x'])
    assert c[f'{{{vendor}}}sharpness']==c[f'{{{vendor}}}imagecorrection']=='OFF'
    assert field(c,'printcolormode_intent')=='none'
c,p,_=encode(gray,gray_options+' G680Tone=N20 G680Cyan=P30')
assert field(c,'printcolormode')=='monochrome' and p==rgb_reference and c['tone_x']=='-20'
c,p,_=encode(raster,base+' G680Brightness=P20 G680Sharpness=On G680ImageCorrection=On G680ColorCorrection=Off')
assert pixels(p)==original
assert c[f'{{{vendor}}}sharpness']==c[f'{{{vendor}}}imagecorrection']=='OFF'
for invalid in ['G680Unknown=Host','G680ColorProcessing=Firmware','G680ColorCorrection=On','G680Sharpness=Bad','G680ImageCorrection=Bad']:
    encode(raster,base+' '+invalid,success=False)
print('PASS: B&W adjustments use firmware tone; ColorSync/No Correction bypasses effects; invalid effect modes emit no job')
for matching in ['AP_ColorSyncColorMatching','AP_ApplicationColorMatching']:
    managed=gray_options+' AP_ColorMatchingMode='+matching
    rendered=render(managed)
    _,reference,_=encode(rendered,base+' AP_ColorMatchingMode='+matching)
    c,p,m=encode(rendered,managed+' G680Brightness=P30 G680Tone=P20')
    assert field(c,'printcolormode')=='monochrome' and p==reference and c['tone_x']=='0'
    c,p,_=encode(gray,gray_options+' G680Tone=N50 G680ColorCorrection=Off')
    assert p==rgb_reference and c['tone_x']=='0'
print('PASS: actual managed B&W preserves Quartz RGB; application/ColorSync/No Correction clear firmware tone')
encode(raster,base+' G680Cyan=P51',success=False)
encode(gray,gray_options+' G680Tone=P51',success=False)
print('PASS: out-of-range adjustments emit no partial print job')
