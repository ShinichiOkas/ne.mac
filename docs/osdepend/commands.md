# commands.md の macOS 差分（nem.mac）

共通仕様 `docs/spec/commands.md` に対する macOS 版の差分だけを書く。

## §3.3 JSON の正規形

- registry.json の `/` は `\/` にエスケープして出す（Foundation の `JSONSerialization` の既定）。仕様上は参考（値で比べる）。
- 状態の置き場は `~/.nem`（custom.json・macros.json などの JSON はここ）。

## §9.6 名前付きマクロの保存先

- `~/.nem/macros.json`。

## §11.1 pwd・パスの表記

- パスは `/` 区切り。`~` はホームを指す。`buffer-list` の `file` は `/Users/<名前>/…` のような絶対パス。

## §8 外の依存が無いときに動けないコマンド

- `llm`（AI の口が無い）の同梱の JS からの呼び出しには `siri`（macOS の Siri 連携）がある。`siri` から `llm` を呼んでも同じ文言 `未実装: llm` で答える。

## §11.6 起動の引数 `-q`

- 起動用のコマンド `nem -q`、または `open -n -a nem.app --args -q`。

## IME

- 入力メソッドで確定した文字列は 1 回の `self-insert-command` になる（macOS の `NSTextInputClient` の `insertText`）。
