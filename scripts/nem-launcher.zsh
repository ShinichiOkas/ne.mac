#!/bin/zsh
# nem でファイルを開く（install.sh が @APP@ を nem.app の場所にして ~/.local/bin/nem に置く）
#   nem [+行] ファイル ...   起動中なら同じ窓で開く。無いファイルは新しいバッファ（保存でできる。Emacs と同じ）
# `open -a nem.app ファイル` は無いファイルで起動前に止まるので、URL（nemac://open?path=…）で渡す。
# open で起こしたアプリのカレントディレクトリは / になるので、打ったディレクトリを --cwd で渡す
# （--args は新しく起動するときだけアプリに届く。起動中の nem のディレクトリは変えない）。
app="@APP@"
urlenc() {
  local LC_ALL=C s="$1" out="" c i
  for (( i = 1; i <= ${#s}; i++ )); do
    c="${s[i]}"
    case "$c" in
      [a-zA-Z0-9./~_-]) out+="$c" ;;
      *) out+=$(printf '%%%02X' "'$c") ;;
    esac
  done
  print -r -- "$out"
}
line=""
opened=0
for f in "$@"; do
  if [[ "$f" == +<-> ]]; then line="${f#+}"; continue; fi
  url="nemac://open?path=$(urlenc "${f:A}")"
  [[ -n "$line" ]] && url+="&line=$line"
  open -a "$app" "$url" --args --cwd "$PWD"
  line=""
  opened=1
done
(( opened )) || open -a "$app" --args --cwd "$PWD"
