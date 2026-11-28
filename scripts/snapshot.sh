#!/bin/zsh
# 台本（JS）を流して画面を PNG に書き出す。使い方: scripts/snapshot.sh <script.js> <out.png> [WxH]
set -euo pipefail
cd "${0:A:h}/.."
swift build --product ne >/dev/null
NE_SIZE=${3:-900x600} NE_SCRIPT="${1:A}" NE_SNAPSHOT="${2:A}" "$(swift build --show-bin-path)/ne"
