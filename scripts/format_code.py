#!/usr/bin/env python3
"""Format project Swift and C-family sources, or check them with --check."""
import argparse
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED = {
    Path('src/media-quality/g680-capabilities.h'),  # Generated table.
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    swift = []
    native = []
    for folder in ('src', 'tests'):
        for path in sorted((ROOT / folder).rglob('*')):
            relative = path.relative_to(ROOT)
            if relative in EXCLUDED:
                continue
            if path.suffix == '.swift':
                swift.append(str(relative))
            elif path.suffix in {'.c', '.h', '.cc', '.cpp', '.hpp', '.m', '.mm'}:
                native.append(str(relative))
    commands = [
        ['xcrun', 'swift-format', 'lint' if args.check else 'format',
         '--strict' if args.check else '--in-place', *swift],
        ['xcrun', 'clang-format', '--style=file',
         *(['--dry-run', '--Werror'] if args.check else ['-i']), *native],
    ]
    failed = False
    for command in commands:
        failed |= subprocess.run(command, cwd=ROOT).returncode != 0
    return int(failed)


if __name__ == '__main__':
    raise SystemExit(main())
