"""Read the same release version used by Xcode."""
from pathlib import Path
import re

_config = (Path(__file__).resolve().parents[1] / 'config/Version.xcconfig').read_text()
VERSION = re.search(r'^MARKETING_VERSION\s*=\s*(\d+\.\d+\.\d+)\s*$', _config, re.MULTILINE)[1]
