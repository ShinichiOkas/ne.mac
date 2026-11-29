#!/bin/zsh
# nem.app を組む。使い方: scripts/build-app.sh [debug|release]（既定 release）
set -euo pipefail
cd "${0:A:h}/.."
CONFIG=${1:-release}
echo "[1/3] swift build -c $CONFIG"
swift build -c "$CONFIG" --product nem
BIN=$(swift build -c "$CONFIG" --show-bin-path)/nem
APP=build/nem.app
echo "[2/3] bundle $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/nem"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/modes "$APP/Contents/Resources/modes"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
echo "[3/3] codesign (ad-hoc)"
codesign --force --sign - "$APP" >/dev/null
echo "OK: $APP"
