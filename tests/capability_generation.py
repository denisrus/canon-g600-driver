#!/usr/bin/env python3
"""Verify optional regeneration and stale-file checks without vendor/build inputs."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUTPUTS = ('src/media-quality/g680-capabilities.h', 'resources/capabilities.json', 'resources/G680Native.ppd')
INPUTS = ('scripts/generate_driver.py', 'scripts/version.py', 'config/Version.xcconfig',
          'resources/canon-g600-capability.xml', 'src/media-quality/g600-quality.json', 'src/media-quality/g600-firmware-quality.json')

with tempfile.TemporaryDirectory(prefix='g680-capabilities-') as directory:
    root = Path(directory)
    for name in (*INPUTS, *OUTPUTS):
        destination = root / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / name, destination)

    def generate(*args, expected=0):
        result = subprocess.run([sys.executable, str(root / 'scripts/generate_driver.py'), *args],
                                capture_output=True, text=True)
        assert result.returncode == expected, result.stdout + result.stderr
        return result

    generate('--check')
    ppd = (root / 'resources/G680Native.ppd').read_text().splitlines()
    assert '*DefaultG680BorderlessLevel: 2' in ppd
    levels = [line.split()[1].split('/')[0] for line in ppd if line.startswith('*G680BorderlessLevel ')]
    assert levels == ['0', '1', '2', '3']
    originals = {name: (root / name).read_bytes() for name in OUTPUTS}
    for name in OUTPUTS:
        path = root / name
        path.write_bytes(b'stale test content\n')
        result = generate('--check', expected=1)
        assert name in result.stderr
        assert path.read_bytes() == b'stale test content\n', '--check modified a stale file'
        generate()
        assert {name: (root / name).read_bytes() for name in OUTPUTS} == originals
    missing = root / OUTPUTS[0]
    missing.unlink()
    generate('--check', expected=1)
    assert not missing.exists(), '--check recreated a missing file'
    generate()
    mtimes = {name: (root / name).stat().st_mtime_ns for name in OUTPUTS}
    generate()
    assert mtimes == {name: (root / name).stat().st_mtime_ns for name in OUTPUTS}, 'unchanged files rewritten'

    (root / 'config/Version.xcconfig').write_text('MARKETING_VERSION = 99.0.1\n')
    result = generate('--check', expected=1)
    assert 'resources/G680Native.ppd' in result.stderr
    generate()
    assert '*FileVersion: "99.0.1"' in (root / 'resources/G680Native.ppd').read_text()
    generate('--check')
    assert not (root / 'build').exists(), 'maintenance unexpectedly created build inputs'

print('PASS: standalone capability maintenance checks stale/missing files without writes, regenerates exactly, and shares Xcode version')
