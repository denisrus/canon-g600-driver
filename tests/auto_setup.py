#!/usr/bin/env python3
"""Test APAutoSetupTool's PPD contract with local IPP and simulated USB only."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import struct
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--tool', type=Path, default=ROOT / 'build/g680-autosetup')
TOOL = parser.parse_args().tool.resolve()
SOURCE = ROOT / 'resources/G680Native.ppd'
state = {'mode': 'normal', 'model': 'G680', 'requests': []}


def attribute(tag, name, values):
    data = bytearray()
    for i, value in enumerate(values):
        key = name.encode() if i == 0 else b''
        raw = struct.pack('>i', value) if tag == 0x21 else value.encode()
        data += bytes([tag]) + struct.pack('>H', len(key)) + key + struct.pack('>H', len(raw)) + raw
    return data


class Printer(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def do_POST(self):
        request = self.rfile.read(int(self.headers['Content-Length']))
        state['requests'].append((self.path, request))
        assert request[2:4] == b'\x00\x0b', 'registration sent a non-read-only IPP operation'
        assert b'printer-uri' in request and b'media-default' in request
        mode = state['mode']
        if mode == 'slow':
            time.sleep(12)
        data = bytearray(b'\x02\x00' + (b'\x04\x04' if mode == 'error' else b'\x00\x00') + request[4:8] + b'\x01')
        data += attribute(0x47, 'attributes-charset', ['utf-8'])
        data += attribute(0x48, 'attributes-natural-language', ['en']) + b'\x04'
        model = state['model']
        data += attribute(0x41, 'printer-make-and-model', [f'Canon {model} series'])
        device_id = f'MFG:Canon;MDL:{model} series;SN:Fixture123;'
        if mode == 'foreign':
            device_id = 'MFG:HP;MDL:G680;SN:Other;'
        elif mode == 'conflict':
            device_id = 'MFG:Canon;MDL:G640;'
        elif mode == 'injection':
            device_id = 'MFG:Canon;MDL:G680;SN:bad"\n*APPrinterUtilityPath: "/tmp/untrusted;'
        elif mode == 'regional':
            device_id = 'MFG:Canon;MDL:G600 series;SN:Fixture123;'
        data += attribute(0x41, 'printer-device-id', [device_id])
        data += attribute(0x45, 'printer-uuid', ['urn:uuid:fixture-device'])
        if mode == 'collection':
            data += attribute(0x34, 'media-col-default', [''])
            data += attribute(0x4a, '', ['media-size']) + attribute(0x34, '', [''])
            data += attribute(0x4a, '', ['x-dimension']) + attribute(0x21, '', [14800])
            data += attribute(0x4a, '', ['y-dimension']) + attribute(0x21, '', [21000])
            data += attribute(0x37, '', [''])
            data += attribute(0x4a, '', ['media-type']) + attribute(0x44, '', ['com.canon.mtmat'])
            data += attribute(0x37, '', [''])
        else:
            data += attribute(0x44, 'media-default', ['unknown-paper' if mode == 'unknown' else 'na_letter_8.5x11in'])
            data += attribute(0x44, 'media-type-default', ['unverified-media' if mode == 'unknown' else 'com.canon.mtgr'])
        data += b'\x03'
        self.send_response(200)
        self.send_header('Content-Type', 'application/ipp')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass


def run(uri, ppd=SOURCE, tool=TOOL):
    return subprocess.run([str(tool), uri, str(ppd)], capture_output=True, timeout=12)


server = ThreadingHTTPServer(('127.0.0.1', 0), Printer)
threading.Thread(target=server.serve_forever, daemon=True).start()
uri = f'ipp://127.0.0.1:{server.server_port}/custom/print'
original = SOURCE.read_bytes()
assert b'*APAutoSetupTool: "/Library/Printers/G680Native/Utilities/G600 Series Auto Setup.app/Contents/MacOS/g680-autosetup"' in original
try:
    result = run(uri)
    assert result.returncode == 0, result.stderr
    assert b'*DefaultPageSize: Letter\n' in result.stdout
    assert b'*DefaultPageRegion: Letter\n' in result.stdout
    assert b'*DefaultMediaType: GlossyII\n' in result.stdout
    assert b'*NickName: "Canon G680 ' in result.stdout
    assert b'*G600PrinterSerialNumber: "Fixture123"' in result.stdout
    assert b'*G600PrinterUUID: "urn:uuid:fixture-device"' in result.stdout
    assert b'*cupsIPPSupplies: True' in result.stdout
    assert state['requests'][-1][0] == '/custom/print'
    with tempfile.TemporaryDirectory(prefix='g600-autosetup-') as folder:
        folder = Path(folder)
        configured = folder / 'configured.ppd'
        configured.write_bytes(result.stdout.replace(b'*DefaultPageSize: Letter', b'*DefaultPageSize: A5'))
        result = run(uri, configured)
        assert result.returncode == 0 and b'*cupsIPPSupplies: True' in result.stdout
        assert b'*DefaultPageSize: A5\n' in result.stdout, 'repeated configuration reset saved defaults'
        assert result.stdout.count(b'*G600AutoSetupVersion:') == 1
        # macOS can select its local IPP-over-USB proxy when adding a USB printer.
        # Auto Setup must leave its address untouched and turn IPP polling back
        # on even if the supplied PPD came from a raw USB queue.
        configured.write_bytes(result.stdout.replace(b'*cupsIPPSupplies: True', b'*cupsIPPSupplies: False'))
        ipp_usb_uri = 'ippusb://Canon%20G600%20Fixture._ipp._tcp.local./?uuid=00000000-0000-4000-8000-000000000001'
        before = len(state['requests'])
        ipp_usb = run(ipp_usb_uri, configured)
        assert ipp_usb.returncode == 0, ipp_usb.stderr
        assert b'*cupsIPPSupplies: True\n' in ipp_usb.stdout
        assert b'*DefaultPageSize: A5\n' in ipp_usb.stdout
        assert b'*NickName: "Canon G680 ' in ipp_usb.stdout
        assert b'*G600DeviceURI: "' + ipp_usb_uri.encode() + b'"\n' in ipp_usb.stdout
        assert len(state['requests']) == before
        state['mode'] = 'unknown'
        result = run(uri)
        assert result.returncode == 0 and b'*DefaultPageSize: A4\n' in result.stdout
        assert b'*DefaultMediaType: Plain\n' in result.stdout
        state['mode'] = 'collection'
        result = run(uri)
        assert result.returncode == 0 and b'*DefaultPageSize: A5\n' in result.stdout
        assert b'*DefaultMediaType: Matte\n' in result.stdout
        state['mode'] = 'injection'
        result = run(uri)
        assert result.returncode == 0 and b'/tmp/untrusted' not in result.stdout
        assert b'*G600PrinterSerialNumber:' not in result.stdout
        for mode in ['foreign', 'conflict']:
            state['mode'] = mode
            result = run(uri)
            assert result.returncode != 0 and not result.stdout, (mode, result.stderr)
        for model in ['G610', 'G620', 'G640', 'G650', 'G660', 'G670', 'G680', 'G690', 'G695', 'G600']:
            state.update(mode='normal', model=model)
            result = run(uri)
            expected = b'Canon G600 series' if model == 'G600' else f'Canon {model}'.encode()
            assert result.returncode == 0 and b'*G600ReportedModel: "' + expected + b'"' in result.stdout
        state.update(mode='regional', model='G680')
        result = run(uri)
        assert result.returncode == 0 and b'*G600ReportedModel: "Canon G680"' in result.stdout
        state.update(mode='normal', model='G6000')
        result = run(uri)
        assert result.returncode != 0 and not result.stdout
        state.update(mode='normal', model='G680')
        before = len(state['requests'])
        for bad in ['ipp://user:password@127.0.0.1/ipp/print', 'ipp://printer/ipp/print#bad',
                    'file:///private/tmp/other', 'usb://Canon/PRO-200S?serial=123',
                    uri.replace('ipp://', 'g600ipp://'), uri.replace('ipp://', 'g600ipps://'),
                    'g600dnssd://Canon%20G600._ipp._tcp.local./',
                    'g680native://127.0.0.1:9100/', 'g680usb://Canon/G680%20series?serial=Fixture123',
                    'ippusb://Canon%20PRO-200S._ipp._tcp.local./',
                    'ippusb://user@Canon%20G600._ipp._tcp.local./',
                    'ippusb://Canon%20G600.local./']:
            result = run(bad)
            assert result.returncode != 0 and not result.stdout
        assert len(state['requests']) == before
        foreign = folder / 'foreign.ppd'
        foreign.write_bytes(original.replace(b'*ModelName: "Canon G600 series"', b'*ModelName: "Canon PRO-200S"'))
        result = run(uri, foreign)
        assert result.returncode != 0 and not result.stdout
        assert len(state['requests']) == before
        state['mode'] = 'error'
        result = run(uri)
        assert result.returncode == 0 and result.stdout == original
        state['mode'] = 'slow'
        start = time.monotonic()
        result = run(uri)
        assert result.returncode == 0 and result.stdout == original
        assert time.monotonic() - start < 11, 'offline auto-setup exceeded its deadline'
    assert SOURCE.read_bytes() == original, 'input PPD modified'
    print('PASS: real IPP auto-setup, family/serial/UUID identification, paper/media defaults, exact offline fallback, saved defaults, URI/foreign/injection rejection and bounded queries')
finally:
    server.shutdown()
    server.server_close()

output = ROOT / 'build/auto-setup-tests'
output.mkdir(exist_ok=True)
# The fixture replaces the USB attribute query, so only address parsing is linked from the transport.
setup_sources = [str(path) for path in sorted((ROOT / 'src/auto-setup').glob('*.c'))
                 if path.name != 'auto-setup-main.c']
subprocess.run(['xcrun', 'clang', '-Wall', '-Wextra', '-Wno-deprecated-declarations', '-Isrc',
                'tests/auto-setup-usb.c', *setup_sources, 'src/transport/printer-attributes.c',
                'src/transport/usb/usb-address.c', '-lcups',
                '-o', str(output / 'usb')], cwd=ROOT, check=True)
result = run('usb://Canon/G680%20series?serial=Fixture123', tool=output / 'usb')
assert result.returncode == 0 and b'*cupsIPPSupplies: False' in result.stdout, result.stderr
assert b'*DefaultPageSize: Letter\n' in result.stdout
assert b'Fixture read-only USB attributes' in result.stderr
print('PASS: raw USB auto-setup uses read-only attributes with no physical hardware')
