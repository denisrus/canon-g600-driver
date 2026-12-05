#!/usr/bin/env python3
"""Test the installed native CUPS socket backend against localhost only."""
import hashlib
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading

if len(sys.argv) != 2:
    raise SystemExit('usage: python3 tests/network_loopback.py FILE.prn')
source = Path(sys.argv[1]).read_bytes()
received = bytearray()
errors = []
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
    listener.bind(('127.0.0.1', 0))
    listener.listen(1)
    listener.settimeout(15)
    port = listener.getsockname()[1]

    def receive():
        try:
            with listener.accept()[0] as connection:
                connection.settimeout(15)
                while True:
                    block = connection.recv(65536)
                    if not block:
                        break
                    received.extend(block)
        except Exception as error:
            errors.append(error)

    thread = threading.Thread(target=receive, daemon=True)
    thread.start()
    with tempfile.TemporaryDirectory(prefix='g680-loopback-') as directory:
        job = Path(directory) / 'job.prn'
        job.write_bytes(source)
        environment = dict(os.environ)
        environment['DEVICE_URI'] = f'socket://127.0.0.1:{port}/?contimeout=5&waiteof=false'
        result = subprocess.run([
            '/usr/libexec/cups/backend/socket', '1', 'g680-test',
            'Loopback transport test', '1', '', str(job)],
            env=environment, capture_output=True, timeout=20)
        thread.join(timeout=16)
        assert result.returncode == 0, result.stderr.decode(errors='replace')
    assert not thread.is_alive(), 'receiver did not finish'
    assert not errors, errors
assert received == source, 'socket backend changed or truncated the job'
print(f'PASS: native macOS socket backend sent {len(source):,} bytes unchanged to localhost')
print('SHA-256:', hashlib.sha256(received).hexdigest())
print('No printer was contacted; this does not validate G680 job acceptance.')
