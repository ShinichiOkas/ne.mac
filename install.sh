#!/bin/zsh
# ne の環境を整えてインストールする（Mac 専用。他プロジェクトの install.bat に当たる）
#   ./install.sh [-InstallDir <dir>] [-AppDir <dir>]
# 置き先: ne.app は -AppDir > 既定 ~/Applications
#         起動用の `ne` コマンドは -InstallDir > $AGENT_INSTALL_DIR > 既定 ~/.local/bin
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

echo "[2/5] 稼働中の ne の確認"
if pgrep -f "$APP_DIR/ne.app/Contents/MacOS/ne" >/dev/null; then
  echo "FATAL: ne が起動中です。終了してから再実行してください（止めません）" >&2; exit 1
fi

echo "[3/5] selftest"
swift run -c release ne-selftest || { echo "FATAL: selftest failed" >&2; exit 1; }

echo "[4/5] build ne.app"
scripts/build-app.sh release || exit 1

echo "[5/5] install"
mkdir -p "$APP_DIR" "$INSTALL_DIR"
rm -rf "$APP_DIR/ne.app"
cp -R build/ne.app "$APP_DIR/ne.app"
# URL スキーム（nemac://）を LaunchServices に知らせる
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR/ne.app" || true
sed "s|@APP@|$APP_DIR/ne.app|" scripts/ne-launcher.zsh > "$INSTALL_DIR/ne"
# 起動中の ne を MCP のツールとして見せる（AD-3）。Claude Code には: claude mcp add ne -- "$INSTALL_DIR/ne-mcp"
swift build -c release --product ne-mcp >/dev/null && cp "$(swift build -c release --show-bin-path)/ne-mcp" "$INSTALL_DIR/ne-mcp"
chmod +x "$INSTALL_DIR/ne"
echo "OK: $APP_DIR/ne.app"
echo "OK: $INSTALL_DIR/ne"
echo "OK: $INSTALL_DIR/ne-mcp（Claude Code への登録: claude mcp add ne -- $INSTALL_DIR/ne-mcp）"
case ":$PATH:" in *":$INSTALL_DIR:"*) ;; *) echo "WARN: $INSTALL_DIR が PATH にありません" ;; esac
