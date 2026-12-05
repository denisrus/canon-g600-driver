#!/usr/bin/env python3
"""Verify the actual installer payload and standard macOS print routing."""
from pathlib import Path
import hashlib
import json
import os
import plistlib
import stat
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT=Path(__file__).resolve().parents[1]
for project, expected, forbidden in [
 ('G680Native', {'G600 Series Driver', 'Package Installer', 'g680-autosetup'}, {'G600 Series Setup', 'g680-discover', 'Package Setup'}),
]:
 data=json.loads(subprocess.check_output(['/usr/bin/plutil','-convert','json','-o','-',
                 str(ROOT/f'{project}.xcodeproj/project.pbxproj')]))
 objects=data['objects']
 names={objects[target]['name'] for target in objects[data['rootObject']]['targets']}
 assert expected <= names and not names & forbidden, (project, names)
assert not (ROOT/'printer-setup').exists(), 'standalone Setup project must not return'
for script in ['build-setup.sh','package-setup.sh','test-setup.sh']:
 assert not (ROOT/'scripts'/script).exists(), 'standalone Setup tooling must not return'
assert not list((ROOT/'build').glob('G600SeriesSetup-*.pkg')), 'standalone Setup installers must not be distributed'
version=(ROOT/'config/Version.xcconfig').read_text().split('MARKETING_VERSION = ')[1].splitlines()[0]
package=ROOT/'build'/f'G600SeriesNative-{version}.pkg'
stage=ROOT/'build/package-root'
with tempfile.TemporaryDirectory(prefix='g600-package-check-',dir=ROOT/'build') as folder:
 expanded=Path(folder)/'expanded'
 subprocess.run(['/usr/sbin/pkgutil','--expand-full',str(package),str(expanded)],check=True,capture_output=True)
 scripts=ET.parse(expanded/'PackageInfo').find('scripts')
 assert scripts is not None and {script.tag for script in scripts}=={'preinstall','postinstall'}, 'preflight and queue refresh scripts are required'
 assert (expanded/'Scripts/preinstall').read_bytes()==(ROOT/'installer/preinstall').read_bytes(), 'stale preinstall script'
 assert (expanded/'Scripts/refresh-ppd').read_bytes()==(ROOT/'installer/refresh-ppd').read_bytes()
 assert (expanded/'Scripts/preinstall').stat().st_mode & 0o111, 'preinstall must be executable'
 subprocess.run([sys.executable, str(ROOT/'tests/installer.py'), '--preinstall',
                 str(expanded/'Scripts/preinstall'), '--postinstall', str(expanded/'Scripts/postinstall')], check=True)
 assert (expanded/'Scripts/postinstall').read_bytes()==(ROOT/'installer/postinstall').read_bytes()
 assert (expanded/'Scripts/postinstall').stat().st_mode & 0o111
 payload=expanded/'Payload'
 assert {p.name for p in payload.iterdir()} == {'Library'}, 'installer must use macOS backends'
 assert {p.name for p in (payload/'Library').iterdir()} == {'Printers'}
 bom=subprocess.check_output(['/usr/bin/lsbom',str(expanded/'Bom')],text=True)
 assert 'usr/libexec/cups/backend' not in bom
 assert {p.name for p in (payload/'Library/Printers/G680Native/filter').iterdir()} == {'g680-raster', 'g680-command'}
 for name in ['g680-raster', 'g680-command']:
  binary=payload/'Library/Printers/G680Native/filter'/name
  assert binary.stat().st_mode & 0o777 == 0o755
  subprocess.run(['/usr/bin/codesign','--verify','--strict',str(binary)],check=True,capture_output=True)
  assert hashlib.sha256(binary.read_bytes()).digest()==hashlib.sha256((stage/'Library/Printers/G680Native/filter'/name).read_bytes()).digest()
 # Exercise the installed filter entry with a standard URI for a printer
 # that does not exist. USB control access cannot be required for rendering.
 driver=payload/'Library/Printers/G680Native'
 fixture=subprocess.check_output([str(ROOT/'build/raster-fixture'), 'generate', '2'])
 result=subprocess.run(
     ['G680_Test_Queue', '1', 'test', 'USB without status', '1', 'PageSize=Card'],
     executable=str(driver/'filter/g680-raster'), input=fixture, capture_output=True,
     env=dict(os.environ, PPD=str(driver/'G680Native.ppd'),
              DEVICE_URI='usb://Canon/G600%20series?serial=MissingFixture'), timeout=15)
 assert result.returncode == 0, result.stderr
 assert b'StartJob' in result.stdout[:32768] and b'EndJob' in result.stdout[-32768:]
 assert b'Checking printer status' not in result.stderr
 # The payload itself uses Apple's IPP supply path and never emits
 # ReportLevels text to non-IPP routes, including old custom queues.
 for uri, expected in [
     ('dnssd://Canon%20G600._ipps._tcp.local./', b'\0'),
     ('ippusb://Canon%20G600._ipp._tcp.local./', b'\0'),
     ('usb://Canon/G600%20series?serial=MissingFixture', b''),
     ('socket://printer.local:9100/', b''),
     ('g680usb://Canon/G600%20series?serial=MissingFixture', b''),
 ]:
  result=subprocess.run(
      ['G680_Test_Queue', '1', 'test', 'Supplies', '1', ''],
      executable=str(driver/'filter/g680-command'), input=b'#CUPS-COMMAND\nReportLevels\n',
      capture_output=True, env=dict(os.environ, DEVICE_URI=uri), timeout=10)
  assert result.returncode == 0 and result.stdout == expected, (uri, result.stderr)
 ppd=expanded/'Payload/Library/Printers/G680Native/G680Native.ppd'
 assert f'*FileVersion: "{version}"' in ppd.read_text()
 assert '*cupsIPPSupplies: True' in ppd.read_text(), 'system IPP backend supply polling must be enabled'
 assert '*APAutoSetupTool: "/Library/Printers/G680Native/Utilities/G600 Series Auto Setup.app/Contents/MacOS/g680-autosetup"' in ppd.read_text()
 auto_app=expanded/'Payload/Library/Printers/G680Native/Utilities/G600 Series Auto Setup.app'
 auto=auto_app/'Contents/MacOS/g680-autosetup'
 assert stat.S_IMODE(auto.stat().st_mode)==0o755
 info_auto=plistlib.loads((auto_app/'Contents/Info.plist').read_bytes())
 assert info_auto['CFBundleIdentifier']=='org.g680native.autosetup'
 assert info_auto['NSLocalNetworkUsageDescription']
 assert info_auto['CFBundleShortVersionString']==version
 assert './Library/Printers/G680Native/Utilities/G600 Series Auto Setup.app/Contents/MacOS/g680-autosetup\t100755\t0/0\t' in bom
 subprocess.run(['/usr/bin/codesign','--verify','--strict',str(auto_app)],check=True,capture_output=True)
 product_auto=ROOT/'build/Xcode/Release/G600 Series Auto Setup.app/Contents/MacOS/g680-autosetup'
 assert hashlib.sha256(auto.read_bytes()).digest()==hashlib.sha256(product_auto.read_bytes()).digest(), 'stale auto-setup payload'
 registered_ppd=expanded/'Payload/Library/Printers/PPDs/Contents/Resources/G680Native.ppd'
 assert registered_ppd.read_bytes()==ppd.read_bytes(), 'native driver must remain selectable in macOS settings'
 assert not (expanded/'Payload/Applications').exists(), 'driver must not install a Setup app'
 assert not (expanded/'Payload/Library/Printers/G680Native/bin/g680-discover').exists(), 'standalone discovery must not return'
 utility=expanded/'Payload/Library/Printers/G680Native/Utilities/G600 Series Printer Utility.app'
 assert utility.is_dir(), 'printer-panel utility is missing'
 for name in ['G680 Printer Utility.app', 'G600 Series Printer Utility.app']:
  assert not (expanded/'Payload/Applications'/name).exists(), 'utility must not install in Applications'
 assert '*APPrinterUtilityPath: "/Library/Printers/G680Native/Utilities/G600 Series Printer Utility.app"' in ppd.read_text()
 subprocess.run(['/usr/bin/codesign','--verify','--strict',str(utility)],check=True,capture_output=True)
 utility_binary=utility/'Contents/MacOS/G680Utility'
 product=ROOT/'build/Xcode/Release/G600 Series Printer Utility.app/Contents/MacOS/G680Utility'
 assert hashlib.sha256(utility_binary.read_bytes()).digest()==hashlib.sha256(product.read_bytes()).digest(), 'stale utility payload'
 assert not list((payload/'Library/Printers').rglob('Documentation')), 'printer payload must not install Documentation'
 assert {p.name for p in (ppd.parent/'Utilities').iterdir()}=={'G600 Series Auto Setup.app','G600 Series Printer Utility.app'}, 'only automatic setup and maintenance utilities belong in the driver'
print(f'PASS: {package.name} contains the driver, registered PPD, signed auto-setup helper and printer-panel utility, with no custom backend or queue setup')
