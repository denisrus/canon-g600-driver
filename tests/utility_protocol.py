#!/usr/bin/env python3
"""Hardware-free utility coverage. Binds loopback only; never discovers printers.

Golden capability/configuration responses were captured using read-only queries.
Assert the wire structures independently of the native serializer.
"""
import copy
import json
from pathlib import Path
import socketserver
import subprocess
import threading
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / 'build/g680-settings'
COMMON = 'http://www.canon.com/ns/cmd/2008/07/common/'
VENDOR = 'http://www.canon.com/ns/cmd/2008/07/canon/'
N = {'i': COMMON, 'v': VENDOR}
ET.register_namespace('ivec', COMMON)
ET.register_namespace('vcn', VENDOR)

def parameters(path):
    return ET.parse(path).find('.//i:param_set', N)

def response(operation, service, children=(), status='OK'):
    root = ET.Element('cmd')
    contents = ET.SubElement(root, f'{{{COMMON}}}contents')
    ET.SubElement(contents, f'{{{COMMON}}}operation').text = operation + 'Response'
    params = ET.SubElement(contents, f'{{{COMMON}}}param_set', servicetype=service)
    ET.SubElement(params, f'{{{COMMON}}}response').text = status
    ET.SubElement(params, f'{{{COMMON}}}response_detail').text = 'Busy' if status != 'OK' else ''
    for child in children:
        if child.tag not in [f'{{{COMMON}}}response', f'{{{COMMON}}}response_detail']:
            params.append(copy.deepcopy(child))
    return ET.tostring(root)

class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
    def __init__(self):
        super().__init__(('127.0.0.1', 0), Handler)
        self.cap = parameters(ROOT / 'tests/fixtures/utility/live-device-capability.xml')
        self.maintenance = parameters(ROOT / 'tests/fixtures/utility/maintenance-capability.xml')
        self.config = parameters(ROOT / 'tests/fixtures/utility/device-configuration.xml')
        self.requests = []
        self.fail = None
        self.errors = []

class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        pending = None
        session = None
        try:
            self.connection.settimeout(3)
            while line := self.rfile.readline():
                method, path, _ = line.decode().split()
                assert path == '/canon/ij/command2/port1'
                headers = {}
                while (line := self.rfile.readline()) != b'\r\n':
                    key, value = line.decode().split(':', 1)
                    headers[key.lower()] = value.strip()
                if method == 'POST':
                    assert pending is None
                    root = ET.fromstring(self.rfile.read(int(headers['content-length'])))
                    op = root.findtext('.//i:operation', namespaces=N)
                    params = root.find('.//i:param_set', N)
                    svc = params.attrib['servicetype']
                    self.server.requests.append((op, svc, copy.deepcopy(params)))
                    children = []; status = 'OK'
                    if op == 'GetCapability':
                        children = list(self.server.maintenance if svc == 'maintenance' else self.server.cap)
                    elif op == 'GetConfiguration':children = list(self.server.config)
                    elif op == 'StartJob':
                        assert session is None
                        session = svc
                        child = ET.Element(f'{{{COMMON}}}jobID');child.text = '00000042';children = [child]
                    elif op == 'PowerOff':
                        assert svc == 'device' and not list(params)
                    else:
                        assert session == svc
                        assert params.findtext('i:jobID', namespaces=N) == '00000042'
                        if op == 'SetConfiguration':
                            assert svc == 'device'
                            for child in params:
                                if child.tag == f'{{{COMMON}}}jobID':continue
                                old = next((x for x in self.server.config if x.tag == child.tag and x.attrib == child.attrib), None)
                                if old is not None:self.server.config.remove(old)
                                self.server.config.append(copy.deepcopy(child))
                        elif op == 'SetJobConfiguration':
                            assert svc == 'maintenance'
                            assert params.findtext('v:host_environment', namespaces=N) == 'mac'
                            assert len(params.findtext('i:datetime', namespaces=N)) == 14
                        elif op == 'EndJob':session = None
                        elif op not in ['TestPrint', 'Cleaning', 'RollerCleaning', 'VendorCmd']:raise AssertionError(op)
                        if op == self.server.fail:status = 'NG'
                    pending = response(op, svc, children, status)
                    self.wfile.write(b'HTTP/1.1 200 OK\r\nConnection: Keep-Alive\r\n\r\n');self.wfile.flush()
                else:
                    assert method == 'GET' and pending is not None
                    self.wfile.write(b'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n')
                    for i in range(0, len(pending), 31):
                        chunk = pending[i:i+31]
                        self.wfile.write(f'{len(chunk):x}\r\n'.encode() + chunk + b'\r\n')
                    self.wfile.write(b'0\r\n\r\n');self.wfile.flush();pending = None
        except (ConnectionResetError, BrokenPipeError):pass
        except Exception as exc:self.server.errors.append(repr(exc))

def run(server, verb, value, success=True):
    before = len(server.requests)
    result = subprocess.run([str(CLIENT), '127.0.0.1', 'fixture-action', verb, value, str(server.server_address[1])], capture_output=True, timeout=10)
    assert (result.returncode == 0) == success, (verb, value, result.stderr.decode())
    assert not server.errors, server.errors
    return server.requests[before:], result

def apply(server, fields, success=True):return run(server, 'apply', json.dumps(fields), success)

with Server() as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for fields in [
        {'autopoweron':'ON', 'autopoweroff.mode':'ON', 'autopoweroff.time':'30'},
        {'autopoweroff.mode':'OFF', 'autopoweroff.time':'240'},
        {'silentmode.mode':'time', 'silentmode.starttime':'2130', 'silentmode.endtime':'0715'},
        {'silentmode.mode':'OFF', 'silentmode.starttime':'2130', 'silentmode.endtime':'0715'},
        {'silentmode.mode':'ON', 'silentmode.starttime':'2130', 'silentmode.endtime':'0715'},
        {'ink_detect':'OFF'}, {'ink_detect':'ON'}, {'papergap':'wide'}, {'drylevel':'5'},
        {f'setregistration.1.{c}':str((i % 11) - 5) for i,c in enumerate('ABCDEFGHIJKLMNOP')},
        {f'setregistration.2.{c}':'-2' for c in 'QRSTUVWXYZa'},
    ]:
        requests, _ = apply(server, fields)
        assert [x[0] for x in requests] == ['GetCapability','StartJob','SetConfiguration','EndJob','GetConfiguration']
        params = requests[2][2]
        if 'silentmode.mode' in fields:
            assert params.find('i:silentmode', N).findtext('i:mode', namespaces=N) == fields['silentmode.mode']
            assert params.find('i:mode', N) is None
        if any(k.startswith('setregistration.') for k in fields):
            group = params.find('i:setregistration', N)
            assert group.attrib['id'] in ['1','2'] and all('sign' in x.attrib for x in group)
    for fields in [
        {'autopoweron':'on'}, {'autopoweroff.mode':'time','autopoweroff.time':'30'},
        {'autopoweroff.mode':'ON'}, {'autopoweroff.mode':'ON','autopoweroff.time':'999'},
        {'silentmode.mode':'time','silentmode.starttime':'2400','silentmode.endtime':'0700'},
        {'silentmode.mode':'time','silentmode.starttime':'2160','silentmode.endtime':'0700'},
        {'silentmode.mode':'time','silentmode.starttime':'2100','silentmode.endtime':'2100'},
        {'silentmode.mode':'ON'}, {'silentmode.mode':'time','silentmode.starttime':'2a00','silentmode.endtime':'0700'},
        {'setregistration.1.A':'6'}, {'setregistration.2.R':'3'}, {'setregistration.3.A':'0'},
        {'setregistration.1.A':'garbage'}, {'setregistration.1.A':'1junk'}, {'mqtt_connection':'OFF'},
        {'type':'choke'}, {'ink_detect':'auto'}, {'vcn:ijoperation':'ResetCounter'}
    ]:
        requests, _ = apply(server, fields, False)
        assert all(x[0] == 'GetCapability' for x in requests), requests
    print('PASS: power/quiet/ink/gap/drying/alignment XML, nested read-back, malformed and unadvertised settings')
    actions = {
        'clean':('Cleaning','regular'), 'deep-clean':('Cleaning','deep'), 'ink-flush':('Cleaning','choke'),
        'nozzle-check':('TestPrint','nozzle_check'), 'auto-align':('TestPrint','auto_registration'),
        'alignment-values':('TestPrint','regi_check'), 'manual-align-1':('TestPrint','manual_registration'),
        'manual-align-2':('TestPrint','manual_registration'),
        'roller-clean':('RollerCleaning','roller'), 'bottom-clean':('RollerCleaning','platen')}
    for action, (op, kind) in actions.items():
        requests, _ = run(server, 'perform', action)
        assert [x[0] for x in requests] == ['GetCapability','GetCapability','StartJob','SetJobConfiguration',op,'EndJob']
        params = requests[4][2]
        assert params.attrib['servicetype'] == 'maintenance'
        assert params.findtext('i:type', namespaces=N) == kind
        assert params.findtext('i:inkgroup', namespaces=N) == ('all' if op == 'Cleaning' else None)
        assert params.findtext('i:inputbin', namespaces=N) == (None if op == 'Cleaning' else 'inputbin_p1')
        assert params.findtext('i:id', namespaces=N) == (action[-1] if action.startswith('manual-align-') else None)
    for color in ['all','BK','C','M','Y','GY','R']:
        requests, _ = run(server,'perform','reset-ink:'+color)
        assert [x[0] for x in requests] == ['GetCapability','StartJob','VendorCmd','EndJob']
        params = requests[2][2]
        assert params[0].tag == f'{{{VENDOR}}}ijoperation'
        assert params.findtext('v:ijoperation', namespaces=N) == 'ResetCounter'
        assert params.find('v:type', N).attrib == {'id':'ink'}
        assert params.findtext('v:type/v:resetink', namespaces=N) == color
    requests, _ = run(server, 'perform', 'power-off')
    assert [x[0] for x in requests] == ['GetCapability','PowerOff']
    for action in ['reset-ink:bogus','factory-reset','flush','reset-ink:']:
        requests, _ = run(server,'perform',action,False)
        assert all(x[0]=='GetCapability' for x in requests)
    server.fail = 'Cleaning'
    requests, result = run(server,'perform','clean',False)
    assert [x[0] for x in requests].count('Cleaning') == 1 and requests[-1][0] == 'EndJob'
    assert b'Busy' in result.stderr
    server.fail = None
    server.maintenance.remove(server.maintenance.find('i:Cleaning',N))
    requests, _ = run(server,'perform','ink-flush',False)
    assert [x[0] for x in requests] == ['GetCapability','GetCapability']
    print('PASS: all ten maintenance mappings, two manual pattern IDs, seven ink resets, direct power-off, session ownership, capability rejection, cleanup and no action retries (LOOPBACK ONLY)')
    server.shutdown()
