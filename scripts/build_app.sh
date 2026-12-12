#!/bin/bash
# Builds "HammerSlip Swift.app" (runs on both Apple Silicon and Intel Macs) and its .dmg.
#   1. swift build compiles the app for arm64 and x86_64
#   2. the app bundle is put together (Info.plist, icon) and signed ad-hoc
#   3. it's packed into dist/HammerSlip-<version>-mac<suffix>.dmg with a shortcut to
#      Applications, so people can drag it in
# GitHub runs this automatically (.github/workflows/build.yml). On a Mac with Xcode:
#   bash scripts/build_app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="HammerSlip Swift"     # its own name, so it sits next to the Python Mac version
VERSION="$(tr -d '[:space:]' < VERSION)"
SUFFIX="$(printf '%s' "${INSTALLER_SUFFIX:-}" | sed 's/[^A-Za-z0-9._-]/-/g')"
echo "Building $APP_NAME $VERSION"

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN_DIR="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

rm -rf build dist dmg-stage
APP="build/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/HammerSlip" "$APP/Contents/MacOS/HammerSlip"
cp packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
sed "s/__VERSION__/$VERSION/g" packaging/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
lipo -info "$APP/Contents/MacOS/HammerSlip"

# Apple Silicon requires every app to be signed, even unofficially (ad-hoc).
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

mkdir -p dist dmg-stage
cp -R "$APP" dmg-stage/
ln -s /Applications dmg-stage/Applications
cp README.md dmg-stage/README.txt
cp LICENSE dmg-stage/LICENSE.txt
hdiutil create -volname "HammerSlip" -srcfolder dmg-stage -ov -format UDZO \
  "dist/HammerSlip-$VERSION-mac$SUFFIX.dmg"
rm -rf dmg-stage
ls -la dist
