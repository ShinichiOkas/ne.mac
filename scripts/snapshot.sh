#!/bin/zsh
# 台本（JS）を流して画面を PNG に書き出す。使い方: scripts/snapshot.sh <script.js> <out.png> [WxH]
set -euo pipefail
cd "${0:A:h}/.."
swift build --product nem >/dev/null
NEM_SIZE=${3:-900x600} NEM_SCRIPT="${1:A}" NEM_SNAPSHOT="${2:A}" "$(swift build --show-bin-path)/nem"
