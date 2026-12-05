#!/bin/sh
# Build through Xcode and expose compatibility paths for the Python tests.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CONFIGURATION=${1:-Release}
case "$CONFIGURATION" in Debug|Release) ;; *) echo 'Usage: build.sh [Debug|Release]' >&2; exit 2 ;; esac

/usr/bin/xcodebuild -project "$ROOT/G680Native.xcodeproj" -scheme 'G600 Series Driver' \
    -configuration "$CONFIGURATION" -derivedDataPath "$ROOT/build/XcodeDerivedData" build

PRODUCTS="$ROOT/build/Xcode/$CONFIGURATION"
for name in g680-raster g680-command g680-settings \
    raster-fixture pwg-info print-panels-test; do
    /bin/cp -f "$PRODUCTS/$name" "$ROOT/build/$name"
done
for name in 'G600 Series Printer Utility.app' 'G600 Series Auto Setup.app' G680PrintPanels.bundle; do
    /bin/rm -rf "$ROOT/build/$name"
    /usr/bin/ditto "$PRODUCTS/$name" "$ROOT/build/$name"
done
/bin/cp -f "$PRODUCTS/G600 Series Auto Setup.app/Contents/MacOS/g680-autosetup" "$ROOT/build/g680-autosetup"
/bin/cp -f "$ROOT/resources/G680Native.ppd" "$ROOT/resources/capabilities.json" \
    "$ROOT/src/media-quality/g680-capabilities.h" "$ROOT/build/"
echo "Built $CONFIGURATION products; test compatibility paths are in $ROOT/build"
