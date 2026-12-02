#!/bin/zsh
# nem の環境を整えてインストールする（Mac 専用。他プロジェクトの install.bat に当たる）
#   ./install.sh [-InstallDir <dir>] [-AppDir <dir>]
# 置き先: nem.app は -AppDir > 既定 ~/Applications
#         起動用の `nem` コマンドは -InstallDir > $AGENT_INSTALL_DIR > 既定 ~/.local/bin
set -euo pipefail
cd "${0:A:h}"
INSTALL_DIR=""
APP_DIR="$HOME/Applications"
while (( $# )); do
  case "$1" in
    -InstallDir) INSTALL_DIR="$2"; shift 2 ;;
    -AppDir) APP_DIR="$2"; shift 2 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done
INSTALL_DIR=${INSTALL_DIR:-${AGENT_INSTALL_DIR:-$HOME/.local/bin}}

echo "[1/5] toolchain"
command -v swift >/dev/null || { echo "FATAL: swift が無い。xcode-select --install を実行してください" >&2; exit 1; }
swift --version | head -1

echo "[2/5] 稼働中の nem の確認"
for old in "$APP_DIR/nem.app/Contents/MacOS/nem" "$APP_DIR/ne.app/Contents/MacOS/ne"; do
  if pgrep -f "$old" >/dev/null; then
    echo "FATAL: nem（旧 ne）が起動中です。終了してから再実行してください（止めません）" >&2; exit 1
  fi
done

echo "[3/5] selftest"
swift run -c release nem-selftest || { echo "FATAL: selftest failed" >&2; exit 1; }

echo "[4/5] build nem.app"
scripts/build-app.sh release || exit 1

echo "[5/5] install"
mkdir -p "$APP_DIR" "$INSTALL_DIR"
rm -rf "$APP_DIR/nem.app"
cp -R build/nem.app "$APP_DIR/nem.app"
# URL スキーム（nemac://）を LaunchServices に知らせる
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR/nem.app" || true
sed "s|@APP@|$APP_DIR/nem.app|" scripts/nem-launcher.zsh > "$INSTALL_DIR/nem"
chmod +x "$INSTALL_DIR/nem"
# 起動中の nem を MCP のツールとして見せる（AD-3）
# 実行ファイルは上書きせず、消してから置く（署名つきの実行ファイルを同じ場所へ cp で上書きすると、macOS が起動時に止める〈終了コード 137〉）
# && の鎖は set -e が効かないので、手順ごとに分ける（ビルドに失敗したら止まる）
swift build -c release --product nem-mcp >/dev/null
rm -f "$INSTALL_DIR/nem-mcp"
cp "$(swift build -c release --show-bin-path)/nem-mcp" "$INSTALL_DIR/nem-mcp"

# 旧い名前（ne）で入れたものを片付ける（このリポジトリが入れたものと確かめられたものだけ）
if [[ -d "$APP_DIR/ne.app" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_DIR/ne.app/Contents/Info.plist" 2>/dev/null)" == "app.ne.mac" ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP_DIR/ne.app" 2>/dev/null || true
  rm -rf "$APP_DIR/ne.app"; echo "片付け: 旧 $APP_DIR/ne.app"
fi
if [[ -f "$INSTALL_DIR/ne" ]] && grep -q "nemac://" "$INSTALL_DIR/ne"; then rm -f "$INSTALL_DIR/ne"; echo "片付け: 旧 $INSTALL_DIR/ne"; fi
# 旧い ne-mcp は MCP の挨拶を送って名前が "ne" と返るか、macOS に止められて答えない（上書きで壊れたもの）ときに片付ける
if [[ -f "$INSTALL_DIR/ne-mcp" ]]; then
  hello='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}'
  reply=$(echo "$hello" | "$INSTALL_DIR/ne-mcp" 2>/dev/null || true)
  if [[ "$reply" == *'"name":"ne"'* || -z "$reply" ]]; then
    rm -f "$INSTALL_DIR/ne-mcp"; echo "片付け: 旧 $INSTALL_DIR/ne-mcp（Claude Code の登録も替える: claude mcp remove ne; claude mcp add nem -- $INSTALL_DIR/nem-mcp）"
  fi
fi

echo "OK: $APP_DIR/nem.app"
echo "OK: $INSTALL_DIR/nem"
echo "OK: $INSTALL_DIR/nem-mcp（Claude Code への登録: claude mcp add nem -- $INSTALL_DIR/nem-mcp）"
case ":$PATH:" in *":$INSTALL_DIR:"*) ;; *) echo "WARN: $INSTALL_DIR が PATH にありません" ;; esac
