#!/bin/zsh
# 台本（JS）を流して画面を PNG に書き出す。使い方: scripts/snapshot.sh <script.js> <out.png> [WxH]
# 環境変数: NEM_WAIT=秒  NEM_APPEARANCE=dark  NEM_MARKED=IME の未確定の文字
#           NEM_PREVIEW_SNAPSHOT=出力.png（プレビューの窓も撮る）  NEM_PREVIEW_CLICK=CSS の選び方（押してから撮る）
#           NEM_CLICK="x,y;x,y"（撮った後にクリックして当たった位置を出す）  NEM_QUIT=close|terminate（台本の後に閉じるボタン・OS の終了の求めを送る）  NEM_TIMING=回数（描き直しの平均の時間を出す）
set -euo pipefail
cd "${0:A:h}/.."
swift build --product nem >/dev/null
NEM_SIZE=${3:-900x600} NEM_SCRIPT="${1:A}" NEM_SNAPSHOT="${2:A}" "$(swift build --show-bin-path)/nem"
