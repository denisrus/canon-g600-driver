#!/usr/bin/env python3
"""Real Quartz -> native CUPS filter -> decoded PWG tests; sends no jobs."""
import gzip
from array import array
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
BUILD=ROOT/'build'
sys.path.insert(0,str(ROOT/'scripts'))
from prn_inspect import COMMON,fields,parse,compare
env=dict(os.environ,PPD=str(BUILD/'G680Native.ppd'))
source=Path('/usr/share/cups/ipptool/onepage-a4.pdf').read_bytes()
(BUILD/'pipeline-fixture.pdf').write_bytes(gzip.decompress(source) if source[:2]==b'\x1f\x8b' else source)

def quartz(options,copies='1'):
 p=subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster','1','test','Pipeline test',copies,options+' cupsBorderlessScalingFactor=1',
                   str(BUILD/'pipeline-fixture.pdf')],env=env,capture_output=True)
 assert p.returncode==0,p.stderr.decode(errors='replace')
 return p.stdout,p.stderr.decode(errors='replace')
def encode(raster,options,copies='1',success=True):
 p=subprocess.run([str(BUILD/'g680-raster'),'1','test','Pipeline test',copies,options],
                  input=raster,env=env,capture_output=True)
 if success:assert p.returncode==0,p.stderr.decode(errors='replace')
 else:assert p.returncode!=0 and not p.stdout,p.stderr.decode(errors='replace')
 return p.stdout
def info(raster):
 p=subprocess.run([str(BUILD/'pwg-info')],input=raster,capture_output=True,check=True)
 return json.loads(p.stdout)
def configurations(job):
 return [fields(r) for r,_ in parse(job) if r.find(f'.//{{{COMMON}}}operation').text=='SetConfiguration']
base='PageSize=Photo4x6Borderless MediaType=GlossyII G680BorderlessLevel=0'
raster,debug=quartz(base)
original=info(raster)
assert (original['width'],original['height'],original['dpi'])==(2400,3600,600),original
assert original['bits']==16,original
samples=array('H');samples.frombytes(subprocess.check_output([str(BUILD/'pwg-info'),'--pixels'],input=raster))
quantized_hash=hashlib.sha256(bytes((v+128)//257 for v in samples)).hexdigest()
del samples
assert 'Vendor matching mode is ON' in debug
jobs={}
for quality,value in [('Standard','3'),('High','2'),('Maximum','1')]:
 job=encode(raster,base+' G680QualityUI=CustomQuality G680Quality='+quality);jobs[quality]=job
 config=configurations(job)[0]
 assert config[f'{{{COMMON}}}printquality']==value
 assert config[f'{{{COMMON}}}borderlessprint']=='ON'
 payload=[p for _,p in parse(job) if p][0]
 assert info(payload)['bits']==8
 assert info(payload)['pixel_sha256']==quantized_hash
assert compare(jobs['Standard'],jobs['Maximum'])['payload_chunks_identical']
print('PASS: real Quartz renders RGB16 at 600 dpi; all quality levels preserve the final RGB8 quantization')

job=encode(raster,base.replace('G680BorderlessLevel=0','G680BorderlessLevel=1'))
config=configurations(job)[0];payload=[p for _,p in parse(job) if p][0];meta=info(payload)
assert (meta['width'],meta['height'])==(2447,3655),meta
assert [config[f'{{{COMMON}}}printarea_{k}'] for k in ['left','top','width','height']]==['-100','-67','10360','15474']
print('PASS: level 1 4x6 borderless geometry matches the Windows capture')

for mode,expected in [('AP_VendorColorMatching','correct'),('AP_ColorSyncColorMatching','none'),('AP_ApplicationColorMatching','none')]:
 config=configurations(encode(raster,base+' AP_ColorMatchingMode='+mode))[0]
 assert config[f'{{{COMMON}}}printcolormode_intent']==expected
_,system_debug=quartz(base+' AP_ColorMatchingMode=AP_ColorSyncColorMatching')
assert 'Vendor matching mode is ON' not in system_debug
print('PASS: Quartz ColorSync selection disables printer correction; vendor mode enables it')

bordered='PageSize=A4 MediaType=Plain ColorModel=Gray G680Quality=Standard'
gray,_=quartz(bordered);job=encode(gray,bordered)
config=configurations(job)[0];payload=[p for _,p in parse(job) if p][0];meta=info(payload)
assert config[f'{{{COMMON}}}printcolormode']=='monochrome'
assert config[f'{{{COMMON}}}printcolormode_intent']=='mono'
assert (meta['width'],meta['height'])==(4800,6826),meta
print('PASS: A4 margins and grayscale mode survive the complete raster pipeline')

# Regression for Preview jobs 403/404: A4Borderless was valid, but MediaType
# retained com.canon.mtgr from AirPrint. Exercise the real A4 Quartz raster.
a4_options='PageSize=A4Borderless MediaType=Plain G680Quality=Standard G680QualityUI=CustomQuality G680BorderlessLevel=1'
a4_raster,_=quartz(a4_options)
for medium,expected_quality in [('Plain','3'),('com.canon.mtgr','3')]:
 config=configurations(encode(a4_raster,a4_options.replace('MediaType=Plain','MediaType='+medium)))[0]
 assert config[f'{{{COMMON}}}papersize']=='iso_a4_210x297mm'
 assert config[f'{{{COMMON}}}borderlessprint']=='ON'
 assert config[f'{{{COMMON}}}printquality']==expected_quality
 assert config[f'{{{COMMON}}}papertype']=='stationery'
native='PageSize=A4Borderless MediaType=GlossyII G680Quality=Maximum G680QualityUI=CustomQuality'
assert configurations(encode(quartz(native)[0],native))[0][f'{{{COMMON}}}printquality']=='1'
for medium in ['UnknownStock','PhotoPaper']:
 encode(a4_raster,a4_options.replace('MediaType=Plain','MediaType='+medium),success=False)
encode(a4_raster,native.replace('CustomQuality','Custom'),success=False)
print('PASS: A4 borderless uses native defaults for foreign media, preserves native Glossy II/Custom 1, and rejects unknown native media without output')

for medium,quality,expected in [('Plain','Maximum','2'),('Luster','Maximum','2'),
                              ('FineArtRough','Standard','2'),('Photo','Maximum','1'),('Greeting','Standard','2'),
                              ('GlossyII','Maximum','1')]:
 options=f'PageSize=A4 MediaType={medium} ColorModel=Gray G680Quality={quality}'
 config=configurations(encode(quartz(options)[0],options))[0]
 assert config[f'{{{COMMON}}}printquality']==expected,(medium,quality,config)
plain_borderless='PageSize=Photo4x6Borderless MediaType=Plain G680Quality=High'
config=configurations(encode(quartz(plain_borderless)[0],plain_borderless))[0]
assert config[f'{{{COMMON}}}printquality']=='3'
encode(raster,base+' G680Quality=4',success=False)
print('PASS: actual IVEC commands honor paper-specific quality limits, and restrict borderless Plain Paper to 3')

# Removed Fine Art quality 3 must normalize to 2 for saved presets as well
# as explicit Standard/Custom choices, on bordered and borderless pages.
for page in ['A4','Photo4x6Borderless']:
 source=quartz(f'PageSize={page} MediaType=FineArtRough')[0]
 for selection in ['Auto','Standard','CustomQuality']:
  options=f'PageSize={page} MediaType=FineArtRough G680Quality=Standard G680QualityUI={selection}'
  config=configurations(encode(source,options))[0]
  assert config[f'{{{COMMON}}}printquality']=='2',(page,selection,config)
print('PASS: Fine Art Rough never emits removed quality 3, including saved Standard/Custom presets and borderless jobs')

for medium,expected in [('GlossyII','1'),('SemiGloss','2'),('FineArtRough','2')]:
 options=f'PageSize=A4 MediaType={medium} G680Quality=High G680QualityUI=High'
 config=configurations(encode(quartz(options)[0],options))[0]
 assert config[f'{{{COMMON}}}printquality']==expected
config=configurations(encode(raster,base+' G680Quality=High G680QualityUI=CustomQuality'))[0]
assert config[f'{{{COMMON}}}printquality']=='2'
config=configurations(encode(raster,base+' G680Quality=High'))[0]
assert config[f'{{{COMMON}}}printquality']=='1'
print('PASS: High emits each medium’s finest quality, including direct CUPS quality selections; explicit Custom 2 stays 2')

copies_raster,_=quartz(base,copies='2')
job=encode(copies_raster,base,copies='2');records=parse(job)
payloads=[p for _,p in records if p]
assert len(payloads)==2 and payloads[0]==payloads[1]
flags=[e.text for r,_ in records for e in r.iter() if e.tag.endswith('}nextpage')]
assert flags==['ON','OFF'],flags
assert fields(records[-1][0])[f'{{{COMMON}}}impression_num']=='2'
print('PASS: multiple copies have correct page continuation and impression count')

# The PDF path must also keep validating the job's PPD constraints.
encode((BUILD/'pipeline-fixture.pdf').read_bytes(),base.replace('GlossyII','Envelope'),success=False)
encode(raster,base+' G680ColorCorrection=Invalid',success=False)
encode(raster[:-20],base,success=False)
print('PASS: invalid selections and truncated raster emit no partial printer job')

manifest=json.loads((BUILD/'capabilities.json').read_text())
assert len(manifest['papers'])==44 and len(manifest['media'])==18
assert sum(p['borderless'] for p in manifest['papers'])==12
print('PASS: all 32 named paper sizes and 12 borderless variants are present')

# One raster sync word followed by two independently rendered Quartz page records.
plain, _ = quartz('PageSize=Photo4x6 MediaType=Plain')
glossy, _ = quartz('PageSize=Photo4x6 MediaType=GlossyII')
assert plain[:4] == glossy[:4]
mixed = plain + glossy[4:]
for options in ['G680QualityUI=High', 'MediaType=Plain G680QualityUI=High']:
 configs = configurations(encode(mixed, options))
 assert [(c[f'{{{COMMON}}}papertype'], c[f'{{{COMMON}}}printquality']) for c in configs] == [
     ('stationery', '2'), ('custom-media-type-canon-3', '1')]
print('PASS: each CUPS raster page controls its own media and quality')
