#!/bin/sh
# Package Xcode products. Running without arguments builds Release in Xcode first.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ "$#" -eq 0 ]; then
    exec /usr/bin/xcodebuild -project "$ROOT/G680Native.xcodeproj" -scheme 'Package Installer' \
        -configuration Release -derivedDataPath "$ROOT/build/XcodeDerivedData" build
fi
if [ "$#" -ne 2 ]; then
    echo 'Usage: package.sh [XCODE_PRODUCTS_DIR VERSION]' >&2
    exit 2
fi
PRODUCTS=$1
VERSION=$2
BUILD="$ROOT/build"
STAGE="$BUILD/package-root"
DRIVER="$STAGE/Library/Printers/G680Native"
PPD_VERSION=$(/usr/bin/awk -F '"' '/^\*FileVersion:/ {print $2; exit}' "$ROOT/resources/G680Native.ppd")
if [ "$PPD_VERSION" != "$VERSION" ]; then
    echo "PPD version $PPD_VERSION differs from Xcode version $VERSION. Run python3 scripts/generate_driver.py." >&2
    exit 1
fi
for name in g680-raster g680-command g680-settings \
    'G600 Series Printer Utility.app' 'G600 Series Auto Setup.app' G680PrintPanels.bundle; do
    if [ ! -e "$PRODUCTS/$name" ]; then
        echo "Missing Xcode product: $PRODUCTS/$name" >&2
        exit 1
    fi
done

/bin/rm -rf "$STAGE"
/bin/mkdir -p "$DRIVER/filter" "$DRIVER/bin" "$DRIVER/PDEs" "$DRIVER/Utilities" \
    "$STAGE/Library/Printers/PPDs/Contents/Resources"
for name in g680-raster g680-command; do
    /bin/cp "$PRODUCTS/$name" "$DRIVER/filter/$name"
    /bin/chmod 755 "$DRIVER/filter/$name"
    /usr/bin/codesign --force --sign - "$DRIVER/filter/$name"
done
for name in g680-settings; do
    /bin/cp "$PRODUCTS/$name" "$DRIVER/bin/$name"
    /bin/chmod 755 "$DRIVER/bin/$name"
    /usr/bin/codesign --force --sign - "$DRIVER/bin/$name"
done
/bin/cp "$ROOT/resources/G680Native.ppd" "$DRIVER/G680Native.ppd"
/bin/cp "$ROOT/resources/G680Native.ppd" "$STAGE/Library/Printers/PPDs/Contents/Resources/G680Native.ppd"
/usr/bin/ditto "$PRODUCTS/G680PrintPanels.bundle" "$DRIVER/PDEs/G680PrintPanels.bundle"
/usr/bin/ditto "$PRODUCTS/G600 Series Printer Utility.app" "$DRIVER/Utilities/G600 Series Printer Utility.app"
/usr/bin/ditto "$PRODUCTS/G600 Series Auto Setup.app" "$DRIVER/Utilities/G600 Series Auto Setup.app"
/usr/bin/find "$STAGE" -type d -exec /bin/chmod 755 {} +
/usr/bin/find "$STAGE" -type f \( -name '*.ppd' -o -name '*.plist' \) -exec /bin/chmod 644 {} +
/usr/bin/xattr -cr "$STAGE"
COMPONENTS="$BUILD/package-components.plist"
/usr/bin/pkgbuild --analyze --root "$STAGE" "$COMPONENTS"
index=0
while /usr/libexec/PlistBuddy -c "Print :$index" "$COMPONENTS" >/dev/null 2>&1; do
    # Preserve the driver's exact Utility location for the printer-panel launcher.
    /usr/libexec/PlistBuddy -c "Delete :$index:BundleIsRelocatable" "$COMPONENTS" >/dev/null 2>&1 || :
    /usr/libexec/PlistBuddy -c "Add :$index:BundleIsRelocatable bool false" "$COMPONENTS"
    index=$((index + 1))
done
temporary_package="$BUILD/.G600SeriesNative-$VERSION.$$.pkg"
trap '/bin/rm -f "$temporary_package"' 0
COPYFILE_DISABLE=1 /usr/bin/pkgbuild --root "$STAGE" --component-plist "$COMPONENTS" \
    --scripts "$ROOT/installer" --identifier org.g680native.driver --version "$VERSION" \
    --ownership recommended --install-location / "$temporary_package"
/bin/mv -f "$temporary_package" "$BUILD/G600SeriesNative-$VERSION.pkg"
echo "Installer: $BUILD/G600SeriesNative-$VERSION.pkg"
