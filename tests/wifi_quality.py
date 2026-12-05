#!/usr/bin/env python3
"""Capture real Apple IPP-backend delivery to localhost; never print on hardware.

macOS restricts its IPP backend to root. Run as administrator after build.sh,
or use --cups to let CUPS deliver through an isolated localhost-only queue.
Use --installed to exercise the installed wrapper and Wi-Fi queue PPD, offline.
"""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
sys.path.insert(0, str(ROOT / 'scripts'))
from prn_inspect import COMMON, fields, parse


def attribute(tag, name, values):
    result = bytearray()
    for index, value in enumerate(values):
        key = name.encode() if index == 0 else b''
        if tag in (0x21, 0x23):
            value = struct.pack('>i', value)
        elif tag == 0x22:
            value = bytes([value])
        else:
            value = value.encode()
        result += bytes([tag]) + struct.pack('>H', len(key)) + key
        result += struct.pack('>H', len(value)) + value
    return result


def unpack_request(body):
    position, name, attributes = 8, '', {}
    while position < len(body):
        tag = body[position]
        position += 1
        if tag == 3:
            return attributes, body[position:]
        if tag <= 15:
            continue
        size = int.from_bytes(body[position:position + 2], 'big')
        position += 2
        if size:
            name = body[position:position + size].decode()
        position += size
        size = int.from_bytes(body[position:position + 2], 'big')
        position += 2
        attributes.setdefault(name, []).append(body[position:position + size])
        position += size
    raise AssertionError('IPP request has no end-of-attributes delimiter')


def cups_delivery(queue, path, options):
    command = ['lp', '-d', queue, '-n', '1']
    for option in options:
        command += ['-o', option]
    result = subprocess.run(command + [str(path)], capture_output=True, timeout=15)
    assert result.returncode == 0, result.stderr.decode(errors='replace')
    deadline = time.monotonic() + 40
    while True:
        pending = subprocess.run(['lpstat', '-W', 'not-completed', '-o', queue],
                                 capture_output=True, check=True, timeout=10)
        if not pending.stdout.strip():
            return result
        assert time.monotonic() < deadline, pending.stdout.decode()
        time.sleep(.2)


class Receiver(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.headers.get('Transfer-Encoding', '').lower() == 'chunked':
            chunks = []
            while True:
                size = int(self.rfile.readline().strip().split(b';')[0], 16)
                if not size:
                    assert self.rfile.readline() == b'\r\n'
                    break
                chunks.append(self.rfile.read(size))
                assert self.rfile.read(2) == b'\r\n'
            body = b''.join(chunks)
        else:
            body = self.rfile.read(int(self.headers['Content-Length']))
        operation = int.from_bytes(body[2:4], 'big')
        attributes, document = unpack_request(body)
        self.server.captures.append((operation, attributes, document))
        response = bytearray(b'\x02\x00\x00\x00' + body[4:8] + b'\x01')
        response += attribute(0x47, 'attributes-charset', ['utf-8'])
        response += attribute(0x48, 'attributes-natural-language', ['en'])
        if operation == 11:  # Get-Printer-Attributes
            response += b'\x04'
            response += attribute(0x23, 'printer-state', [3])
            response += attribute(0x44, 'printer-state-reasons', ['none'])
            response += attribute(0x22, 'printer-is-accepting-jobs', [1])
            response += attribute(0x23, 'operations-supported', [2, 4, 5, 6, 8, 9, 11])
            response += attribute(0x49, 'document-format-supported',
                                  ['application/octet-stream', 'image/pwg-raster'])
            response += attribute(0x49, 'document-format-default', ['application/octet-stream'])
            response += attribute(0x44, 'compression-supported', ['none'])
        elif operation in (2, 5, 6, 9):
            response += b'\x02'
            response += attribute(0x21, 'job-id', [321])
            response += attribute(0x45, 'job-uri',
                                  [f'ipp://127.0.0.1:{self.server.server_port}/jobs/321'])
            response += attribute(0x23, 'job-state', [9])
            response += attribute(0x44, 'job-state-reasons', ['job-completed-successfully'])
        else:
            assert operation == 4, f'unexpected IPP operation: {operation}'
        response += b'\x03'
        self.send_response(200)
        self.send_header('Content-Type', 'application/ipp')
        self.send_header('Content-Length', str(len(response)))
        self.end_headers()
        self.wfile.write(response)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--installed', action='store_true')
    parser.add_argument('--cups', action='store_true', help='use a temporary local CUPS queue instead of invoking the root-only backend')
    args = parser.parse_args()
    if os.geteuid() != 0 and not args.cups:
        raise SystemExit('Run as administrator: the Apple IPP backend is executable only by root.')
    output = BUILD / ('wifi-quality-installed' if args.installed else 'wifi-quality')
    output.mkdir(exist_ok=True)
    ppd = (Path('/etc/cups/ppd/Canon_G600_series_WiFi.ppd') if args.installed
           else BUILD / 'G680Native.ppd')
    renderer = (Path('/Library/Printers/G680Native/filter/g680-raster') if args.installed
                else BUILD / 'g680-raster')
    source = BUILD / 'pipeline-fixture.pdf'
    assert source.exists(), 'Run tests/cups_pipeline.py first.'
    environment = dict(os.environ, PPD=str(ppd), DEVICE_URI='file:///dev/null',
                       CUPS_SERVER='127.0.0.1:9')
    report = []
    with ThreadingHTTPServer(('127.0.0.1', 0), Receiver) as server:
        server.captures = []
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        queue = 'G600_WiFi_Quality_Loopback_Test'
        created = False
        try:
            uri = f'ipp://127.0.0.1:{server.server_port}/ipp/print'
            if args.cups:
                assert subprocess.run(['lpstat', '-p', queue], capture_output=True).returncode != 0, 'test queue already exists'
                setup = subprocess.run(['lpadmin', '-p', queue, '-E', '-v', uri, '-P', str(ppd),
                                        '-o', 'printer-is-shared=false'], capture_output=True, timeout=15)
                assert setup.returncode == 0, setup.stderr.decode(errors='replace')
                created = True
            cases = [('standard', 'G680QualityUI=Standard', '3', 'correct'),
                     ('high', 'G680QualityUI=High', '1', 'correct'),
                     ('custom1', 'G680QualityUI=CustomQuality G680Quality=Maximum', '1', 'correct'),
                     ('colorsync', 'G680QualityUI=High AP_ColorMatchingMode=AP_ColorSyncColorMatching', '1', 'none')]
            for name, extra, quality, intent in cases:
                options = 'PageSize=Photo4x6Borderless MediaType=GlossyII G680BorderlessLevel=1 ' + extra
                rendered = subprocess.run([str(renderer), '1', 'offline', 'Wi-Fi quality audit',
                                           '1', options, str(source)], env=environment,
                                          capture_output=True, check=True, timeout=60)
                job = rendered.stdout
                records = parse(job)
                config = next(fields(r) for r, _ in records
                              if fields(r).get(f'{{{COMMON}}}operation') == 'SetConfiguration')
                assert config[f'{{{COMMON}}}printquality'] == quality
                assert config[f'{{{COMMON}}}printcolormode_intent'] == intent
                payload = next(p for _, p in records if p)
                meta = json.loads(subprocess.check_output([str(BUILD / 'pwg-info')], input=payload))
                assert (meta['width'], meta['height'], meta['dpi'], meta['bits']) == (2447, 3655, 600, 8)
                path = output / (name + '.prn')
                path.write_bytes(job)
                server.captures.clear()
                env = dict(environment, DEVICE_URI=uri, CONTENT_TYPE='application/pdf',
                           FINAL_CONTENT_TYPE='application/vnd.cups-raster')
                if args.cups:
                    delivery = cups_delivery(queue, path, ['raw'])
                else:
                    delivery = subprocess.run([uri, '1', 'offline', 'Wi-Fi quality audit', '1', '', str(path)],
                                              executable='/usr/libexec/cups/backend/ipp', env=env,
                                              capture_output=True, timeout=40)
                (output / (name + '.log')).write_bytes(rendered.stderr + delivery.stderr)
                assert delivery.returncode == 0, delivery.stderr.decode(errors='replace')
                documents = [(a, d) for op, a, d in server.captures if op in (2, 6)]
                assert len(documents) == 1, [(op, len(d)) for op, _, d in server.captures]
                attributes, received = documents[0]
                assert received == job, 'IPP backend changed or truncated the Canon stream'
                assert attributes['document-format'] == [b'application/octet-stream'], attributes
                digest = hashlib.sha256(received).hexdigest()
                report.append(dict(case=name, bytes=len(job), sha256=digest, quality=int(quality),
                                   intent=intent, raster=meta, document_format='application/octet-stream',
                                   operations=[op for op, _, _ in server.captures]))
                print(f'PASS: {name}: {len(job):,} Canon bytes unchanged through Apple IPP; quality {quality}, 600 dpi RGB8', flush=True)
                if args.cups and args.installed:
                    server.captures.clear()
                    cups_delivery(queue, source, options.split())
                    documents = [(a, d) for op, a, d in server.captures if op in (2, 6)]
                    assert len(documents) == 1
                    attributes, complete = documents[0]
                    actual = parse(complete)
                    assert [p for _, p in actual if p] == [payload], 'CUPS PDF pipeline altered the image'
                    actual_config = next(fields(r) for r, _ in actual
                                         if fields(r).get(f'{{{COMMON}}}operation') == 'SetConfiguration')
                    assert actual_config == config, 'CUPS PDF pipeline altered the print settings'
                    assert attributes['document-format'] == [b'application/octet-stream']
                    (output / (name + '-cups.prn')).write_bytes(complete)
                    report[-1]['cups_pdf_pipeline_exact_payload_and_settings'] = True
                    print(f'PASS: {name}: complete CUPS PDF -> installed wrapper -> Quartz -> Canon -> IPP has identical image and settings', flush=True)
        finally:
            if created:
                subprocess.run(['cancel', '-a', queue], capture_output=True, timeout=10)
                subprocess.run(['lpadmin', '-x', queue], capture_output=True, check=True, timeout=10)
            server.shutdown()
            worker.join(timeout=5)
    (output / 'results.json').write_text(json.dumps(report, indent=2) + '\n')
    print('PASS: PDF rendering and local IPP delivery only; existing queues unchanged, temporary queue removed, no physical printer contacted')


if __name__ == '__main__':
    main()
