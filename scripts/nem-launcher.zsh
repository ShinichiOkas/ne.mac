#!/bin/zsh
# nem でファイルを開く（install.sh が @APP@ を nem.app の場所にして ~/.local/bin/nem に置く）
#   nem [+行] ファイル ...   起動中なら同じ窓で開く。無いファイルは新しいバッファ（保存でできる。Emacs と同じ）
# `open -a nem.app ファイル` は無いファイルで起動前に止まるので、URL（nemac://open?path=…）で渡す。
# open で起こしたアプリのカレントディレクトリは / になるので、打ったディレクトリを --cwd で渡す
# （--args は新しく起動するときだけアプリに届く。起動中の nem のディレクトリは変えない）。
#   nem -q [+行] [ファイル ...]（--no-init-file も同じ）: custom.json・~/.nem/scripts・init.js を読まずに起動する。
#   切り分けの起動なので、起動中の nem に渡さず、新しい nem を 1 つ起こし（open -n）、ファイルは全部その nem で開く。
app="@APP@"
quick=0
files=()
for f in "$@"; do
  if [[ "$f" == "-q" || "$f" == "--no-init-file" ]]; then quick=1; else files+=("$f"); fi
done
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
urls=()
for f in "${files[@]}"; do
  if [[ "$f" == +<-> ]]; then line="${f#+}"; continue; fi
  url="nemac://open?path=$(urlenc "${f:A}")"
  [[ -n "$line" ]] && url+="&line=$line"
  urls+=("$url")
  line=""
done
if (( quick )); then
  open -n -a "$app" "${urls[@]}" --args --cwd "$PWD" -q
elif (( ${#urls} )); then
  for url in "${urls[@]}"; do open -a "$app" "$url" --args --cwd "$PWD"; done
else
  open -a "$app" --args --cwd "$PWD"
fi
