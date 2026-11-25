#!/bin/zsh
# Build Halo.app into ./build. Usage: scripts/bundle.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
swift build -c "$CONFIG" --product Halo
BIN=$(swift build -c "$CONFIG" --show-bin-path)/Halo
APP=build/Halo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Halo"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# SwiftPM resource bundle, if a target ever declares resources again (v2 bundles no fonts).
RES_BUNDLE="$(dirname "$BIN")/Halo_Halo.bundle"
if [[ -d "$RES_BUNDLE" ]]; then cp -R "$RES_BUNDLE" "$APP/Contents/Resources/"; fi
codesign --force --sign - --entitlements Resources/Halo.entitlements "$APP" >/dev/null
echo "Built $APP"
