#!/usr/bin/env python3
"""Exercise the actual native CHMP client against a local protocol fixture."""
from pathlib import Path
import socketserver
import subprocess
import threading
import xml.etree.ElementTree as ET

ROOT=Path(__file__).resolve().parents[1]
CLIENT=ROOT/'build/g680-settings'
NS='http://www.canon.com/ns/cmd/2008/07/common/'
class Fixture(socketserver.ThreadingTCPServer):
    allow_reuse_address=True
    daemon_threads=True
    def __init__(self):
        super().__init__(('127.0.0.1',0),Handler)
        self.level='3';self.writes=[];self.failure=None;self.requests=[]

class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        self.connection.settimeout(3);pending=None;session=False;token=None
        try:
            while line:=self.rfile.readline():
                method,path,_=line.decode().split();headers={}
                while (line:=self.rfile.readline())!=b'\r\n':
                    key,value=line.decode().split(':',1);headers[key.lower()]=value.strip()
                assert path=='/canon/ij/command2/port1'
                assert headers['x-chmp-timeout']=='5'
                if token:
                    assert headers.get('x-chmp-session') == token
                if method=='POST':
                    token = 'FixtureToken'
                    body=self.rfile.read(int(headers['content-length']))
                    assert body and pending is None
                    root=ET.fromstring(body)
                    operation=root.find(f'.//{{{NS}}}operation').text
                    params=root.find(f'.//{{{NS}}}param_set')
                    values={x.tag.split('}',1)[-1]:x.text or '' for x in params}
                    self.server.requests.append(operation)
                    assert operation in ['GetCapability','GetConfiguration','StartJob','SetConfiguration','EndJob']
                    extra='';status='OK';detail=''
                    if operation=='GetCapability':extra='<ivec:model>G600 series</ivec:model><ivec:drylevel>1,2,3,4,5</ivec:drylevel><ivec:papergap>auto,wide</ivec:papergap>'
                    elif operation=='GetConfiguration':extra=f'<ivec:drylevel>{self.server.level}</ivec:drylevel><ivec:papergap>auto</ivec:papergap>'
                    elif operation=='StartJob':
                        session=True;extra='<ivec:jobID>00000021</ivec:jobID>'
                    elif operation=='EndJob':
                        assert session and values=={'jobID':'00000021'};session=False
                    elif operation=='SetConfiguration':
                        assert session and values.pop('jobID')=='00000021'
                        assert set(values)=={'drylevel'}
                        assert values['drylevel'] in ['1','2','3','4','5']
                        self.server.writes.append(values.copy())
                        if self.server.failure=='reject':status='NG';detail='Busy'
                        elif self.server.failure!='readback':self.server.level=values['drylevel']
                    pending=(f'<cmd xmlns:ivec="{NS}"><ivec:contents><ivec:operation>{operation}Response</ivec:operation>'
                             f'<ivec:param_set servicetype="{params.attrib["servicetype"]}"><ivec:response>{status}</ivec:response>'
                             f'<ivec:response_detail>{detail}</ivec:response_detail>{extra}</ivec:param_set></ivec:contents></cmd>').encode()
                    self.wfile.write(b'HTTP/1.1 200 OK\r\nConnection: Keep-Alive\r\nX-CHMP-Version: 1.3.0\r\nX-CHMP-Session: FixtureToken\r\n\r\n');self.wfile.flush()
                else:
                    assert method=='GET' and pending
                    assert headers.get('x-chmp-session') == 'FixtureToken'
                    if self.server.failure=='busy':
                        self.wfile.write(b'HTTP/1.1 409 Conflict\r\n\r\n');return
                    if self.server.failure=='wrong-operation':pending=pending.replace(b'GetCapabilityResponse',b'GetStatusResponse')
                    if self.server.failure=='entity':pending=b'<!DOCTYPE cmd [<!ENTITY secret SYSTEM "file:///etc/passwd">]>'+pending
                    token = 'NextFixtureToken'
                    self.wfile.write(b'HTTP/1.1 200 OK\r\nX-CHMP-Session: NextFixtureToken\r\nTransfer-Encoding: chunked\r\n\r\n')
                    if self.server.failure=='truncated':
                        self.wfile.write(b'1000\r\nshort');return
                    if self.server.failure=='oversize':
                        self.wfile.write(b'200001\r\n');return
                    for i in range(0,len(pending),37):
                        chunk=pending[i:i+37]
                        self.wfile.write(f'{len(chunk):x}\r\n'.encode()+chunk+b'\r\n')
                    self.wfile.write(b'0\r\n\r\n');self.wfile.flush();pending=None
        except (ConnectionResetError,BrokenPipeError):pass

def run(fixture,*args,success=True):
    result=subprocess.run([str(CLIENT),'127.0.0.1',*args,str(fixture.server_address[1])],capture_output=True,timeout=10)
    assert (result.returncode==0)==success,(args,result.stderr.decode())
    return result

with Fixture() as fixture:
    thread=threading.Thread(target=fixture.serve_forever,daemon=True);thread.start()
    assert 'drylevel>3<' in run(fixture,'read').stdout.decode()
    for level in range(1,6):
        assert f'drylevel>{level}<' in run(fixture,'set-drying',str(level)).stdout.decode()
        assert fixture.level==str(level)
    before=len(fixture.writes)
    run(fixture,'set-drying','6',success=False)
    assert len(fixture.writes)==before
    print('PASS: real native client applies all five advertised drying levels in one settings session and verifies read-back')
    for failure in ['reject','readback','busy','wrong-operation','entity','truncated','oversize']:
        fixture.failure=failure
        action=('set-drying','1') if failure in ['reject','readback'] else ('capability',)
        result=run(fixture,*action,success=False)
        if failure=='reject':assert 'Busy' in result.stderr.decode() and fixture.requests[-1]=='EndJob'
        if failure=='readback':assert 'retain' in result.stderr.decode()
    fixture.shutdown()
print('PASS: rejection closes the session; read-back mismatch, busy, wrong XML, external entities, truncation and oversized replies fail safely')
