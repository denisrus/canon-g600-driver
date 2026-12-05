#!/usr/bin/env python3
"""Run installer preflight against isolated queues; all existing data must survive."""
import argparse
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--preinstall', type=Path, default=ROOT / 'installer/preinstall')
parser.add_argument('--postinstall', type=Path, default=ROOT / 'installer/postinstall')
args = parser.parse_args()


def snapshot(root):
    """Include queue preferences, file bytes, symlink targets and permissions."""
    return {str(path.relative_to(root)): (
        stat.S_IMODE(path.lstat().st_mode),
        str(path.readlink()) if path.is_symlink() else
        path.read_bytes() if path.is_file() else None)
        for path in root.rglob('*')}


def check(printers, *, failure=None, target='/', expected_success=True, driver_exists=True):
    with tempfile.TemporaryDirectory(prefix='g600-install-') as folder:
        base = Path(folder)
        installed = base / 'installed'
        ppds = installed / 'etc/cups/ppd'
        ppds.mkdir(parents=True)
        driver = installed / 'Library/Printers/G680Native'
        if driver_exists:
            driver.mkdir(parents=True)
            (driver / 'old-file').write_text('old driver data')
            (driver / 'legacy-tool').symlink_to('old-file')
        foreign = driver.parent / 'OtherDriver'
        foreign.mkdir(parents=True)
        (foreign / 'keep').write_text('unrelated driver')
        applications = installed / 'Applications'
        applications.mkdir()
        (applications / 'G680 Printer Utility.app').mkdir()
        (ppds.parent / 'printers.conf').write_text(
            '<DefaultPrinter Custom_Photo_Printer>\nState Stopped\n</DefaultPrinter>\n')
        preferences = installed / 'Users/test/.cups'
        preferences.mkdir(parents=True)
        (preferences / 'lpoptions').write_text('Default Custom_Photo_Printer PageSize=Letter\n')
        (ppds.parent / 'job.fixture').write_bytes(b'queued print document')
        for name, printer in printers.items():
            model = printer.get('model', 'Canon G600 series')
            filter_path = printer.get('filter', str(driver / 'filter/g680-raster'))
            (ppds / (name + '.ppd')).write_text(
                f'*ModelName: "{model}"\n*cupsFilter: "application/pdf 0 {filter_path}"\n'
                '*DefaultPageSize: Letter\n*DefaultMediaType: Matte\n')
        state = base / 'state.json'
        state.write_text(json.dumps(printers))
        log = base / 'calls.jsonl'
        mock = base / 'mock'
        mock.write_text('#!' + sys.executable + '\n' + f'''
import json, sys
from pathlib import Path
args = sys.argv[1:]
printers = json.loads(Path({str(state)!r}).read_text())
command = Path(sys.argv[0]).name
with Path({str(log)!r}).open('a') as out:
    out.write(json.dumps([command, *args]) + '\\n')
assert command == 'lpstat', 'Installer attempted a destructive operation: ' + command
assert args[:-1] == ['-W', 'not-completed', '-o'], args
if {failure!r} == 'status': sys.exit(1)
if printers[args[-1]].get('waiting'): print(args[-1] + '-42 waiting')
''')
        mock.chmod(0o755)
        script = args.preinstall.read_text()
        for command in ['/usr/bin/lpstat', '/usr/sbin/lpadmin', '/bin/rm']:
            replacement = base / Path(command).name
            replacement.symlink_to(mock)
            script = script.replace(command, str(replacement))
        script = script.replace('/etc/cups/ppd', str(ppds))
        script = script.replace('/Library/Printers/G680Native', str(driver))
        preinstall = base / 'preinstall'
        preinstall.write_text(script)
        before = snapshot(installed)
        result = subprocess.run(['/bin/sh', str(preinstall), 'package.pkg', '/', target],
                                capture_output=True, text=True)
        assert (result.returncode == 0) == expected_success, result.stderr
        assert snapshot(installed) == before, 'Installer changed existing printers, jobs or files'
        calls = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
        own = {name for name, printer in printers.items()
               if printer.get('model', 'Canon G600 series') in ['Canon G600 series', 'Canon G680 Native']
               and 'filter' not in printer}
        assert all(call[0] == 'lpstat' and call[-1] in own for call in calls), calls
        if expected_success:
            assert {call[-1] for call in calls} == own, calls
        if target != '/':
            assert not calls, 'Offline-target rejection must precede queue access'


printers = {
    'Custom_Photo_Printer': {},
    'G680_Native_USB_old': {'model': 'Canon G680 Native'},
    'AirPrint': {'filter': '/System/Library/Printers/Other/filter', 'waiting': True},
    'G680_Native_foreign': {'model': 'Other printer', 'waiting': True},
    'PRO_200S': {'model': 'Canon PRO-200S series', 'waiting': True},
}
check(printers)
check({})  # Existing driver files, with no registered printers.
check({}, driver_exists=False)  # First installation.
check(dict(printers, Waiting={'waiting': True}), expected_success=False)
check(printers, failure='status', expected_success=False)
check(printers, target='/Volumes/Other', expected_success=False)

def test_refresh():
    with tempfile.TemporaryDirectory(prefix='g600-refresh-test-') as folder:
        base = Path(folder)
        ppds = base / 'ppd'
        ppds.mkdir()
        native = ROOT / 'resources/G680Native.ppd'
        log = base / 'calls'
        daemon = base / 'queue-monitor.plist'
        daemon.touch()
        for command, body in {
            'launchctl': 'exit 113',
            'lpstat': 'test "$1 $2 $3" = "-W not-completed -o" || exit 1\n'
                      '[ ! -f "$0.busy" ] || echo "$4-1 waiting"',
            'lpadmin': 'test "$#" -eq 4 && test "$1" = "-p" && test "$3" = "-P" || exit 1\n'
                       'test ! -f "$0.fail" || exit 1\n'
                       'cp "$4" "$PPDS/$2.ppd" && echo "$2" >> "$LOG"'
        }.items():
            path = base / command
            path.write_text('#!/bin/sh\n' + body + '\n')
            path.chmod(0o755)
        shutil.copyfile(args.postinstall.parent / 'refresh-ppd', base / 'refresh-ppd')
        script = args.postinstall.read_text()
        for src, dst in (
            ('/bin/launchctl', base / 'launchctl'), ('/etc/cups/ppd', ppds),
            ('/usr/bin/lpstat', base / 'lpstat'), ('/usr/sbin/lpadmin', base / 'lpadmin'),
            ('/Library/Printers/G680Native/G680Native.ppd', native),
            ('/Library/LaunchDaemons/org.g680native.queue-monitor.plist', daemon)
        ):
            script = script.replace(src, str(dst))
        # Quote the fixture path since the real checkout can contain spaces.
        script = script.replace('template=' + str(native), 'template="' + str(native) + '"')
        postinstall = base / 'postinstall'
        postinstall.write_text(script)
        def install(target='/'):
            return subprocess.run(['/bin/sh', str(postinstall), 'driver.pkg', '/', target],
                                  env=dict(os.environ, PPDS=str(ppds), LOG=str(log)), capture_output=True, text=True)

        assert install('/Volumes/Other').returncode and daemon.exists()
        assert install().returncode == 0 and not daemon.exists() and not log.exists()
        device_metadata = ('*G600AutoSetupVersion: "1"\n*G600ReportedModel: "Canon G680"\n'
                           '*G600PrinterUUID: "urn:uuid:test"\n*G600PrinterSerialNumber: "test123"\n'
                           '*G600DeviceURI: "usb://Canon/G600"\n*cupsIPPSupplies: False\n'
                           '*APScannerUUID: "test"\n*APICADriver: True\n'
                           '*APScannerModulePath: "/System/Library/Image Capture/Devices/AirScanScanner.app"\n')
        old = ('*ModelName: "Canon G680 Native"\n'
               '*cupsFilter: "application/pdf 0 /Library/Printers/G680Native/filter/g680-raster"\n'
               '*DefaultPageSize: Letter\n*DefaultMediaType: Matte\n*DefaultG680Mirror: True\n'
               '*DefaultG680BorderlessLevel: Legacy\n*DefaultG680Expansion: Standard\n'
               '*DefaultG680ColorCorrection: On\n') + device_metadata
        wifi = ppds / 'Canon WiFi.ppd'
        usb = ppds / 'USB.ppd'
        foreign = ppds / 'AirPrint.ppd'
        wifi.write_text(old)
        usb.write_text(old.replace('Letter', 'Custom.100x150mm').replace('Legacy', '3'))
        foreign.write_text(old.replace('G680Native/filter', 'AirPrint/filter'))
        before = snapshot(ppds)
        for flag in ['lpstat.busy', 'lpadmin.fail']:
            marker = base / flag
            marker.touch()
            assert install().returncode and snapshot(ppds) == before
            marker.unlink()
        result = install()
        assert result.returncode == 0, result.stderr
        assert sorted(log.read_text().splitlines()) == ['Canon WiFi', 'USB']
        assert foreign.read_text() == old.replace('G680Native/filter', 'AirPrint/filter')
        for ppd, size, level in [(wifi, 'Letter', 2), (usb, 'Custom.100x150mm', 3)]:
            text = ppd.read_text()
            assert '*DefaultG680Expansion:' not in text and 'Legacy' not in text
            assert f'*DefaultG680BorderlessLevel: {level}\n' in text
            assert '*DefaultMediaType: Matte\n' in text and '*DefaultG680Mirror: True\n' in text
            assert '*DefaultG680ColorCorrection: Auto\n' in text
            assert '*ModelName: "Canon G600 series"\n' in text and '*ShortNickName: "Canon G680"\n' in text
            assert all(line in text.splitlines() for line in device_metadata.splitlines())
            for key in ['PageSize','PageRegion','PaperDimension','ImageableArea']:
                assert f'*Default{key}: {size}\n' in text
        after = snapshot(ppds)
        assert install().returncode == 0 and snapshot(ppds) == after
        assert len(log.read_text().splitlines()) == 2, 'reinstall resubmitted identical PPDs'
        for paper, media, expected_paper, expected_media in [
            ('Photo4x6Borderless', 'Envelope', 'Photo4x6Borderless', 'Plain'),
            ('RetiredPaper', 'Matte', 'A4', 'Matte'),
            ('Custom.220x100mm', 'Matte', 'A4', 'Matte'),
            ('Letter', 'PhotoPaper', 'Letter', 'Plain'),
        ]:
            usb.write_text(old.replace('Letter', paper).replace('Matte', media))
            assert install().returncode == 0
            assert f'*DefaultPageSize: {expected_paper}\n' in usb.read_text()
            assert f'*DefaultMediaType: {expected_media}\n' in usb.read_text()

test_refresh()
print('PASS: idle native queues receive the new PPD, retain supported defaults and device metadata, and can retry safely')
print('PASS: first install, preflight, foreign queues, offline-target rejection and obsolete-helper cleanup')
