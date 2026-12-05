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
cp -R Resources/scripts "$APP/Contents/Resources/scripts"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 版の表記（docs/spec/platform.md「版の表記」）: 番号は version.txt、commit とビルドの日時（秒まで）は毎回ここで入れる。
# M-x version が起動の時に読んだ値と、ディスクの Info.plist を比べて置き換えを知る。書くのは組んだ .app の写しだけ（Resources/Info.plist は書かない）
VERSION=$(tr -d '[:space:]' < version.txt)
COMMIT=unknown
if HEAD=$(git rev-parse --short HEAD 2>/dev/null) && [[ "$HEAD" == [0-9a-f]* ]]; then
  COMMIT=$HEAD
  # ビルドに入るもの（新しいファイルも）だけを未コミットの変更に数える（.codex/ など作業の置き場は数えない）
  if [[ -n "$(git --no-optional-locks status --porcelain -- Sources Resources Package.swift version.txt scripts 2>/dev/null)" ]]; then
    COMMIT="$HEAD-dirty"
  fi
fi
BUILT=$(date "+%Y-%m-%d %H:%M:%S")
PL="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PL"
/usr/libexec/PlistBuddy -c "Add :NemCommit string $COMMIT" "$PL"
/usr/libexec/PlistBuddy -c "Add :NemBuildTime string $BUILT" "$PL"
echo "    nem $VERSION ($COMMIT, $BUILT)"
echo "[3/3] codesign (ad-hoc)"
codesign --force --sign - "$APP" >/dev/null
echo "OK: $APP"
