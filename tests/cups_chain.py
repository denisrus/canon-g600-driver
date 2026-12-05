#!/usr/bin/env python3
"""Run the real CUPS filter graph, not just individual executables."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile
import time
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'scripts'))
from prn_inspect import COMMON,parse,fields
with tempfile.TemporaryDirectory(prefix='g680-chain-') as directory:
 stage=Path(directory);shutil.copy2(ROOT/'build/g680-raster',stage/'g680-raster')
 text=(ROOT/'build/G680Native.ppd').read_text().replace('/Library/Printers/G680Native/filter/g680-raster',str(stage/'g680-raster'))
 text=text.replace('/Library/Printers/G680Native/filter/g680-command',str(ROOT/'build/g680-command'))
 ppd=stage/'test.ppd';ppd.write_text(text)
 # Staging files are user-owned. Root ownership is verified from the installer
 # payload, then must be checked again after administrative installation.
 result=subprocess.run(['cupstestppd','-W','filters',str(ppd)],capture_output=True,text=True)
 assert result.returncode==0,result.stdout+result.stderr
 command=['cupsfilter','-e','-p',str(ppd),'-m','printer/g680','-n','2',
  '-o','PageSize=Photo4x6Borderless','-o','MediaType=GlossyII','-o','G680Quality=High',
  '-o','G680BorderlessLevel=0','-o','AP_ColorMatchingMode=AP_ColorSyncColorMatching',
  str(ROOT/'build/pipeline-fixture.pdf')]
 result=subprocess.run(command,capture_output=True)
 assert result.returncode==0,result.stderr.decode(errors='replace')
 messages=[line for line in result.stderr.splitlines() if line.startswith(b'INFO:')]
 assert b'INFO: Preparing to print.' not in messages,messages
 assert b'INFO: Sending data to printer.' not in messages,messages
 assert b'DEBUG: Preparing to print.' in result.stderr
 assert not any(line.startswith(b'PAGE:') for line in result.stderr.splitlines()),result.stderr
 records=parse(result.stdout)
 payloads=[b for _,b in records if b]
 assert len(payloads)==2 and payloads[0]==payloads[1]
 configs=[fields(r) for r,_ in records if r.find(f'.//{{{COMMON}}}operation').text=='SetConfiguration']
 assert len(configs)==2
 for config in configs:
  assert config[f'{{{COMMON}}}printquality']=='1'
  assert config[f'{{{COMMON}}}printcolormode_intent']=='none'
 print('PASS: complete CUPS PDF -> Quartz -> native Canon filter graph, two copies, High quality and ColorSync')
 print('PASS: renderer diagnostics do not overwrite backend status or claim physical page completion')
 raster = stage / 'one-page.ras'
 with raster.open('wb') as stream:
  subprocess.run(['/usr/libexec/cups/filter/cgpdftoraster', '1', 'test', 'raster', '1',
                  'PageSize=Photo4x6Borderless', command[-1]], env=dict(os.environ, PPD=str(ppd)),
                 stdout=stream, stderr=subprocess.PIPE, check=True)
 direct = subprocess.run(command[:-1] + ['-i', 'application/vnd.cups-raster', str(raster)],
                         capture_output=True, check=True)
 records = parse(direct.stdout)
 pages = [body for _, body in records if body]
 assert len(pages) == 2 and pages[0] == pages[1]
 assert fields(records[-1][0])[f'{{{COMMON}}}impression_num'] == '2'
 print('PASS: direct CUPS raster honors requested copies')

 # Canon may cancel Send-Document while Apple's IPP backend is still reading.
 # Only the backend knows the IPP outcome. The filter must not add an error
 # of its own, while the same pipe failure on another transport still fails.
 for uri, expected in [('dnssd://Canon%20G600._ipps._tcp.local./', 0),
                       ('ipp://printer.local/ipp/print', 0),
                       ('ipps://printer.local/ipp/print', 0),
                       ('usb://Canon/G600%20series?serial=Fixture', 1)]:
  args = [str(stage/'g680-raster'), '1', 'test', 'printer stopped job', '3',
          'PageSize=Photo4x6Borderless MediaType=GlossyII', str(raster)]
  with subprocess.Popen(args, env=dict(os.environ, PPD=str(ppd), DEVICE_URI=uri,
                                      CONTENT_TYPE='application/vnd.cups-raster'),
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE) as sender:
   try:
    assert sender.stdout.read(1)
    sender.stdout.close()
    assert sender.wait(timeout=5) == expected, (uri, sender.stderr.read())
    errors = sender.stderr.read()
    if expected == 0:
     assert b'DEBUG: IPP backend closed the print data pipe.' in errors and b'ERROR:' not in errors, errors
    else:
     assert b'ERROR: output pipe failed' in errors, errors
   finally:
    if sender.poll() is None:
     sender.kill()
 print('PASS: Wi-Fi printer-side cancellation leaves the outcome to Apple’s IPP backend')

 # Keep the reader open but stop draining so the handoff blocks on a full pipe.
 with subprocess.Popen([str(stage/'g680-raster'), '1', 'test', 'cancel', '1',
                        'PageSize=Photo4x6Borderless MediaType=GlossyII', str(raster)],
                       env=dict(os.environ, PPD=str(ppd)), stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL) as sender:
  try:
   assert sender.stdout.read(1)
   sender.terminate()
   assert sender.wait(timeout=3) != 0
   assert b'EndJob' not in sender.stdout.read()
  finally:
   sender.kill()
 print('PASS: cancellation interrupts final output under backpressure')
 # Leave the upstream writer open until the process exits. Cover both
 # the initial signature read and the PDF input spool.
 for prefix in [b'', b'%PDF-1.7\n']:
  with subprocess.Popen([str(stage/'g680-raster'), '1', 'test', 'cancel input', '1', ''],
                        env=dict(os.environ, PPD=str(ppd)), stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE) as receiver:
   try:
    receiver.stdin.write(prefix)
    receiver.stdin.flush()
    time.sleep(0.25)
    assert receiver.poll() is None
    receiver.terminate()
    assert receiver.wait(timeout=3) == 1
    assert not receiver.stdout.read()
    assert b'ERROR:' in receiver.stderr.read()
   finally:
    if receiver.poll() is None:
     receiver.kill()
 print('PASS: cancellation exits during stalled raster signature and PDF spool reads')
 print('PASS: staged PPD syntax and filter presence (installed root permissions remain a separate check)')
