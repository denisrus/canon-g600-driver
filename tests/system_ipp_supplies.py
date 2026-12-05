#!/usr/bin/env python3
"""Integration test for the real macOS CUPS filter sandbox and Apple IPP backend.

Requires administrator execution because CUPS accepts only root-owned filters.
Creates/removes one temporary queue pointing only at a local simulated printer.
Never addresses physical hardware or changes existing printer queues.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import shutil
import os
import struct
import subprocess
import tempfile
import threading
import time
import json

root=Path(__file__).resolve().parents[1]; queue='G600_Native_Supply_Integration_Test'; requests=[]
def attr(tag, name, values):
    out=bytearray()
    for i,v in enumerate(values):
        key=name.encode() if i==0 else b''
        value=struct.pack('>i',v) if tag in (0x21,0x23) else (bytes([v]) if tag==0x22 else v.encode())
        out.extend(bytes([tag])+struct.pack('>H',len(key))+key+struct.pack('>H',len(value))+value)
    return out
class Server(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*args): pass
    def do_POST(self):
        body=self.rfile.read(int(self.headers.get('Content-Length','0')))
        if self.headers.get('Transfer-Encoding','').lower() == 'chunked':
            chunks=[]
            while True:
                n=int(self.rfile.readline().strip().split(b';')[0],16)
                if not n:
                    self.rfile.readline();break
                chunks.append(self.rfile.read(n));self.rfile.read(2)
            body=b''.join(chunks)
        op=int.from_bytes(body[2:4],'big')
        doc=b''
        pos=8
        while pos<len(body):
            tag=body[pos];pos+=1
            if tag==3:doc=body[pos:];break
            if tag<=15:continue
            n=int.from_bytes(body[pos:pos+2],'big');pos+=2+n
            n=int.from_bytes(body[pos:pos+2],'big');pos+=2+n
        requests.append({'op':op,'path':self.path,'length':len(body),'document':doc.hex(),'type':self.headers.get('Content-Type')})
        response=bytearray(b'\x02\x00'+b'\x00\x00'+body[4:8]+b'\x01')
        response+=attr(0x47,'attributes-charset',['utf-8'])+attr(0x48,'attributes-natural-language',['en'])+b'\x04'
        if op != 11:
            response=response[:-1]+b'\x02'
            response+=attr(0x21,'job-id',[321])+attr(0x45,'job-uri',[f'ipp://127.0.0.1:{self.server.server_port}/jobs/321'])+attr(0x23,'job-state',[9])+attr(0x21,'job-impressions-completed',[0])
        response+=attr(0x23,'printer-state',[3])+attr(0x44,'printer-state-reasons',['none'])+attr(0x22,'printer-is-accepting-jobs',[1])
        response+=attr(0x23,'operations-supported',[2,4,5,6,8,9,10,11])
        response+=attr(0x49,'document-format-supported',['application/octet-stream'])
        response+=attr(0x42,'marker-names',['Gray','Black(BK)','Red','Cyan','Magenta','Yellow','MC'])
        response+=attr(0x42,'marker-colors',['#808080','#000000','#D10716','#00CFFF','#F200FF','#FFDA00','#008080'])
        response+=attr(0x44,'marker-types',['ink-cartridge']*6+['waste-ink'])
        response+=attr(0x21,'marker-levels',[90]*6+[10])+attr(0x21,'marker-low-levels',[15]*6+[0])+attr(0x21,'marker-high-levels',[100]*6+[80])+b'\x03'
        self.send_response(200);self.send_header('Content-Type','application/ipp');self.send_header('Content-Length',str(len(response)));self.end_headers();self.wfile.write(response)
if os.geteuid()!=0:
    raise SystemExit('Run this integration test as administrator: CUPS requires a root-owned staged filter.')
server=ThreadingHTTPServer(('127.0.0.1',0),Server)
threading.Thread(target=server.serve_forever,daemon=True).start()
def run(args,**kw):return subprocess.run(args,text=True,capture_output=True,timeout=15,**kw)
assert run(['/usr/bin/lpstat','-p',queue]).returncode!=0
created=False
try:
    with tempfile.TemporaryDirectory(prefix='g600-supplies-filter-', dir='/private/tmp') as folder:
        folder=Path(folder);folder.chmod(0o755);ppd=folder/'Native.ppd'
        binary=folder/'g680-command';shutil.copy2(root/'build/g680-command',binary);binary.chmod(0o755)
        ppd.write_text((root/'resources/G680Native.ppd').read_text().replace('/Library/Printers/G680Native/filter/g680-command',str(binary)))
        run(['/usr/sbin/lpadmin','-p',queue,'-E','-v',f'ipp://127.0.0.1:{server.server_port}/ipp/print','-P',str(ppd),'-o','printer-is-shared=false'],check=True);created=True
        command=folder/'levels.command';command.write_text('#CUPS-COMMAND\nReportLevels\n')
        job=run(['/usr/bin/lp','-d',queue,'-o','document-format=application/vnd.cups-command',str(command)],check=True)
        print(job.stdout,flush=True)
        start=time.monotonic()
        while time.monotonic()-start<20:
            waiting=run(['/usr/bin/lpstat','-W','not-completed','-o',queue]).stdout
            if not waiting:break
            time.sleep(.5)
        markers=run(['/usr/bin/ipptool','-tv',f'ipp://localhost/printers/{queue}',str(root/'tests/supply-levels.test')])
        assert markers.returncode==0, markers.stdout+markers.stderr
        assert not waiting, waiting
        assert any(r['op']==11 for r in requests), requests
        documents=[bytes.fromhex(r['document']) for r in requests if r['op']==6]
        assert documents==[b'\0'], documents
        assert all(r['op'] in (4,5,6,9,11) for r in requests), requests
        print(markers.stdout,flush=True)
        print('PASS: actual CUPS command filter and standard IPP backend published seven markers; exactly one NUL-only document; no maintenance or Canon print data',flush=True)
        print('REQUESTS:',json.dumps(requests),flush=True)
finally:
    if created:
        run(['/usr/bin/cancel','-a',queue]);run(['/usr/sbin/lpadmin','-x',queue],check=True)
    server.shutdown();server.server_close()
