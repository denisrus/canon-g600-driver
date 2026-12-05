#!/usr/bin/env python3
"""Exercise the shipped filters through CUPS-style channels, without printing."""
from contextlib import ExitStack
import os
from pathlib import Path
import re
import select
import signal
import socket
import subprocess
import tempfile
import time

BUILD = Path(__file__).resolve().parents[1] / 'build'
RAW_URI = 'usb://Canon/G600%20series?serial=Fixture'
DEVICE = b'MFG:Canon;MDL:G600 series;CMD:IVEC;CLS:PRINTER;'
COMMAND = b'#CUPS-COMMAND\nReportLevels\n'
RASTER = subprocess.check_output([BUILD / 'raster-fixture', 'generate', '2'])


def snapshot(device_state, detail='', owner=None, pages=0, progress='processing'):
    inks = ''.join(f'<c:ink><c:color>{ink}</c:color><c:level>{n}</c:level></c:ink>'
                   for ink, n in zip(('GY', 'BK', 'R', 'C', 'M', 'Y'), (80, 90, 90, 90, 90, 90)))
    job = (f'<c:jobinfo jobID="7"><c:job_description><![CDATA[{owner}]]></c:job_description>'
           '<c:jobname><![CDATA[Title containing <?xml and </cmd>]]></c:jobname>'
           f'<c:jobprogress>{progress}</c:jobprogress><c:complete_impression>{pages}</c:complete_impression>'
           '</c:jobinfo>') if owner else '<c:jobinfo/>'
    return (f'<?xml version="1.0"?><cmd xmlns:c="http://www.canon.com/ns/cmd/2008/07/common/">'
            '<c:contents><c:operation>GetStatusResponse</c:operation><c:param_set servicetype="print">'
            f'<c:response>OK</c:response><c:status>{device_state}</c:status>'
            f'<c:status_detail>{detail}</c:status_detail><c:marker_info>{inks}</c:marker_info>'
            f'<c:wasteink><c:item><c:level>10</c:level></c:item></c:wasteink>{job}</c:param_set>'
            '<c:param_set servicetype="maintenance"><c:jobinfo/></c:param_set></c:contents></cmd>').encode()


def run_filter(name, source, device=DEVICE, frames=True, progress='ended', pages=2):
    with ExitStack() as stack:
        # Keep the fixture's endpoints outside the scheduler's fd range.
        for _ in range(3):
            stack.enter_context(open(os.devnull, 'rb'))
        command = stack.enter_context(tempfile.TemporaryFile())
        output = stack.enter_context(tempfile.TemporaryFile())
        diagnostics = stack.enter_context(tempfile.TemporaryFile())
        command.write(source)
        command.seek(0)
        read_end, back = os.pipe()
        side, filter_side = socket.socketpair()
        stack.callback(side.close)
        stack.callback(os.close, back)
        status = None
        path = str(BUILD / name)
        pid = os.posix_spawn(
            path, ['Canon_G600_fixture', '1', 'test', 'USB status', '1', 'PageSize=Card'],
            dict(os.environ, DEVICE_URI=RAW_URI, PPD=str(BUILD / 'G680Native.ppd')),
            file_actions=[
                (os.POSIX_SPAWN_DUP2, command.fileno(), 0),
                (os.POSIX_SPAWN_DUP2, output.fileno(), 1),
                (os.POSIX_SPAWN_DUP2, diagnostics.fileno(), 2),
                (os.POSIX_SPAWN_DUP2, read_end, 3),
                (os.POSIX_SPAWN_DUP2, filter_side.fileno(), 4),
            ])
        os.close(read_end)
        filter_side.close()
        deadline = time.monotonic() + 9
        requests = []
        stages = 0
        try:
            while time.monotonic() < deadline:
                exited, result = os.waitpid(pid, os.WNOHANG)
                if exited:
                    status = os.waitstatus_to_exitcode(result)
                    break
                if select.select([side], [], [], .03)[0]:
                    header = side.recv(4)
                    if header:
                        op, _, hi, lo = header
                        assert hi == lo == 0 and op in (3, 4), header
                        payload = b'\x01' if op == 3 else device
                        side.sendall(bytes((op, 1, len(payload) >> 8, len(payload) & 255)) + payload)
                        requests.append(op)
                if frames and requests == [3, 4] and not stages:
                    if name == 'g680-command':
                        # Leading partial frame, a malformed XML frame, and
                        # a complete report split within its opening tag.
                        frame = snapshot('processing')
                        os.write(back, b'trailing bytes</cmd><?xml invalid ?></cmd>' + frame[:3])
                        time.sleep(.03)
                        os.write(back, frame[3:])
                        time.sleep(.05)
                        os.write(back, snapshot('idle'))
                        stages = 2
                    else:
                        stream = os.pread(output.fileno(), 4096, 0)
                        match = re.search(rb'<ivec:job_description>([0-9a-f-]+)</ivec:job_description>', stream)
                        if match:
                            owner = match[1].decode()
                            os.write(back, snapshot('stopped', 'MediaEmpty', owner, 1, 'stopped'))
                            stages = 1
                            finish = time.monotonic() + .15
                if stages == 1 and time.monotonic() >= finish:
                    # A foreign document's failure and impression count must be ignored.
                    os.write(back, snapshot('idle', owner='other-document', pages=2, progress='failed'))
                    os.write(back, snapshot('idle', owner=owner, pages=pages, progress=progress))
                    stages = 2
            assert status is not None, f'{name} stalled'
        finally:
            if status is None:
                os.kill(pid, signal.SIGKILL)
                os.waitpid(pid, 0)
        output.seek(0)
        diagnostics.seek(0)
        return status, output.read(), diagnostics.read(), requests


code, output, log, commands = run_filter('g680-command', COMMAND)
assert (code, output, commands) == (0, b'', [3, 4]), log
assert log.count(b'ATTR: marker-levels=80,90,90,90,90,90,10') == 1, log
assert [line for line in log.splitlines() if line.startswith(b'INFO:')][-1] == b'INFO: Printer is idle.', log
for device in (DEVICE.replace(b'G600', b'PRO-200S'), DEVICE):
    code, output, log, _ = run_filter('g680-command', COMMAND, device, frames=False)
    assert code == 0 and not output and b'marker-levels=-1,-1,-1,-1,-1,-1,-1' in log, log
print('PASS: raw USB supplies validate backend identity and publish a fragmented status frame with zero print bytes')

code, output, log, commands = run_filter('g680-raster', RASTER)
assert code == 0 and commands == [3, 4], log
assert b'StartJob' in output[:32768] and b'EndJob' in output[-32768:]
assert b'STATE: +media-empty-error' in log and log.rfind(b'STATE: -media-empty-error') > log.index(b'+media-empty-error'), log
assert b'No paper. Load paper in the rear tray.' in log, log
assert [line for line in log.splitlines() if line.startswith(b'PAGE:')] == [b'PAGE: total 1', b'PAGE: total 2'], log
print('PASS: raw USB raster reports paper recovery and accounts only for its own printer job')

for progress, pages in [('failed', 1), ('aborted', 1), ('canceled', 1), ('cancelled', 1), ('ended', 1),
                        ('failed', 2)]:
    code, _, log, _ = run_filter('g680-raster', RASTER, progress=progress, pages=pages)
    assert code == 1, (progress, pages, code, log)
    expected = [b'PAGE: total 1'] + ([b'PAGE: total 2'] if pages == 2 else [])
    assert [line for line in log.splitlines() if line.startswith(b'PAGE:')] == expected, log
print('PASS: confirmed USB job failure, cancellation and incomplete end return failure with accurate page counts')

code, _, log, _ = run_filter('g680-raster', RASTER, progress='idle')
assert code == 0 and b'PAGE: total 2' in log, log
code, _, log, _ = run_filter('g680-raster', RASTER, frames=False)
assert code == 0 and b'PAGE:' not in log, log
print('PASS: completed USB jobs and unavailable status keep successful delivery outcomes')
