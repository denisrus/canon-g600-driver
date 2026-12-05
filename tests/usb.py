#!/usr/bin/env python3
"""USB protocol and command filter fixtures; never enumerates or opens real hardware."""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/usb-tests'
OUT.mkdir(parents=True, exist_ok=True)
sources = sorted((ROOT / 'src/transport/usb').glob('*.c'))
flags = ['xcrun', 'clang', '-Wall', '-Wextra', '-Wno-deprecated-declarations', '-Isrc',
         '-framework', 'IOKit', '-framework', 'CoreFoundation', '-lcups']
subprocess.run(flags + ['-DG680_USB_TEST=1', 'tests/usb-transport.c', *map(str, sources),
                        '-o', str(OUT / 'transport')], cwd=ROOT, check=True)
subprocess.run([str(OUT / 'transport')], check=True)
subprocess.run(flags + ['-DG680_USB_TEST=1', 'tests/usb-ipp.c', *map(str, sources),
                        '-o', str(OUT / 'ipp')], cwd=ROOT, check=True)
subprocess.run([str(OUT / 'ipp')], check=True)

# Automatically added usb:// queues use Apple's backend. Their command filter
# must leave that backend an empty data stream without opening the USB device.
sdk = Path(subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip())
subprocess.run(['xcrun', 'clang', '-Wall', '-Wextra', '-Isrc',
                '-I' + str(sdk / 'usr/include/libxml2'), '-lcups', '-lxml2',
                *map(str, sorted((ROOT / 'src/supplies-status').glob('*.c'))),
                '-o', str(OUT / 'command-filter')],
               cwd=ROOT, check=True)
command = b'#CUPS-COMMAND\nReportLevels\n'
for file_input in [False, True]:
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / 'levels.command'
        path.write_bytes(command)
        args = ['1', 'fixture', 'Supplies', '1', ''] + ([str(path)] if file_input else [])
        result = subprocess.run([str(OUT / 'command-filter'), *args],
                                input=None if file_input else command,
                                env=dict(os.environ, DEVICE_URI='usb://Canon/G600%20series?serial=618510'),
                                capture_output=True, timeout=10)
        assert result.returncode == 0 and not result.stdout, result.stderr
        assert b'marker-levels=-1,-1,-1,-1,-1,-1,-1' in result.stderr
for body in [b'', b'#CUPS-COMMAND\nClean\n', command + b'Clean\n', command + command]:
    result = subprocess.run([str(OUT / 'command-filter'), '1', 'fixture', 'Supplies', '1', ''],
                            input=body, env=dict(os.environ, DEVICE_URI='usb://Canon/G600%20series?serial=618510'),
                            capture_output=True)
    assert result.returncode != 0 and not result.stdout
result = subprocess.run([str(OUT / 'command-filter'), '1', 'fixture', 'Supplies', '1', ''],
                        input=command, env=dict(os.environ, DEVICE_URI='usb://Canon/PRO-200S%20series'),
                        capture_output=True)
assert result.returncode == 0 and not result.stdout
assert b'marker-levels=-1,-1,-1,-1,-1,-1,-1' in result.stderr
print('PASS: automatic USB command filter opens no USB connection and emits zero print bytes; stdin/file, invalid commands and foreign devices')
