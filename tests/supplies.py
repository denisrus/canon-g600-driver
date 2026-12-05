#!/usr/bin/env python3
"""Verify that the CUPS command filter delegates IPP supply refresh to macOS."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
FILTER = ROOT / 'build/g680-command'
COMMAND = b'#CUPS-COMMAND\nReportLevels\n'
requests = []


class Printer(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        requests.append(self.path)
        self.send_error(500, 'CUPS filter unexpectedly opened an IPP connection')


def run(args, data=None, **env):
    # cupsd supplies the queue name as argv[0].
    return subprocess.run(['G680_Test_Queue', *args], executable=str(FILTER), input=data, capture_output=True,
                          env=dict(os.environ, **env), timeout=15)


server = ThreadingHTTPServer(('127.0.0.1', 0), Printer)
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
uri = f'ipp://127.0.0.1:{server.server_port}/custom/print'
try:
    for standard in ['dnssd://Canon%20G600._ipps._tcp.local./', uri,
                     'ipps://printer.local/ipp/print', 'ippusb://Canon%20G600._ipp._tcp.local./']:
        before = len(requests)
        result = run(['1', 'test', 'Supplies', '1', ''], COMMAND, DEVICE_URI=standard)
        assert result.returncode == 0 and result.stdout == b'\0', result.stderr
        assert b'Reading supply information' in result.stderr
        assert len(requests) == before, 'network filter bypassed sandbox boundary'
    with tempfile.TemporaryDirectory() as directory:
        filename = Path(directory)/'system-levels.command'
        filename.write_bytes(COMMAND)
        result = run(['1', 'test', 'Supplies', '1', '', str(filename)], DEVICE_URI=uri)
        assert result.returncode == 0 and result.stdout == b'\0', result.stderr
    print('PASS: standard Bonjour/IPP/IPPS/IPP-over-USB stdin/file ReportLevels emits one NUL; filter opens no network connection')
    count = len(requests)
    for device in ['socket://printer.local:9100/', uri.replace('ipp://', 'g600ipp://'),
                   'usb://Canon/G600%20series?serial=Fixture', '']:
        result = run(['1', 'test', 'Supplies', '1', ''], COMMAND, DEVICE_URI=device)
        assert result.returncode == 0 and not result.stdout, (device, result.stderr)
        assert b'marker-levels=-1,-1,-1,-1,-1,-1,-1' in result.stderr
    assert len(requests) == count
    count = len(requests)
    for data in [b'', b'ReportLevels\n', b'#CUPS-COMMAND\nClean\n', COMMAND+b'Clean\n',
                 COMMAND+b'ReportLevels\n', COMMAND+b'\x00', COMMAND+b'#'+b'x'*9000]:
        result = run(['1', 'test', 'Invalid', '1', ''], data)
        assert result.returncode != 0 and not result.stdout
        result = run(['1', 'test', 'Invalid', '1', ''], data, DEVICE_URI=uri)
        assert result.returncode != 0 and not result.stdout, 'invalid input woke the IPP backend'
    assert len(requests) == count, 'invalid commands caused network traffic'
    print('PASS: stdin/file ReportLevels, no printer output, rejected maintenance commands, failure keeps queue usable')
finally:
    server.shutdown()
    server.server_close()
