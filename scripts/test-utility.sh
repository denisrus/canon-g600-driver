#!/bin/sh
# Compile and run the real Swift utility in offline preview mode.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
mkdir -p build
rm -f build/utility-usb-*.o
for source in src/transport/usb/*.c; do
    xcrun clang -Wno-deprecated-declarations -Isrc -c "$source" -o "build/utility-$(basename "$source" .c).o"
done
xcrun swiftc -swift-version 5 -D G680_UTILITY_TEST -parse-as-library \
    -module-cache-path "$ROOT/build/SwiftModuleCache" \
    -import-objc-header "$ROOT/src/printer-utility/Utility-Bridging-Header.h" \
    "$ROOT"/src/printer-utility/Application/Utility*.swift \
    "$ROOT"/src/printer-utility/Models/*.swift "$ROOT"/src/printer-utility/Views/*.swift \
    "$ROOT"/src/printer-utility/Services/*.swift "$ROOT"/src/printer-utility/Workflows/*.swift \
    "$ROOT/src/transport/PrinterIdentity.swift" "$ROOT/src/transport/usb/USBDiscovery.swift" \
    "$ROOT/tests/utility-display.swift" "$ROOT"/build/utility-usb-*.o \
    -lcups -framework IOKit -framework CoreFoundation -o "$ROOT/build/utility-display-test"
exec "$ROOT/build/utility-display-test" "$@"
