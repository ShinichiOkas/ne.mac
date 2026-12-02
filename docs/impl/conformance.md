# conformance.md の実装メモ（nem.mac）

この文書は実装メモである（仕様でも OS 差分でもない）。`docs/spec/conformance.md` から外した nem.mac の具体の道具と名前を書く。

## 道具（§0・§2）

- registry.json を作り直す: `swift run nem-spec`。作り直したら差分がないことを確かめる
- 台本の実行器: `swift run nem-spec --conformance [ディレクトリ]`（`Sources/nem-spec/Conformance.swift`）。全件合格に保つ
- 台本の記録: `swift run nem-spec --conformance --record`
- 登録簿の `implementation` の値は `"nem.mac"`
- `returnType` は表 `Editor.returnTypes` で決める（表に無いコマンドは `returns` が空なら `null`、あれば `any`）

## 台本の段（§2）

- `{"type": s}` は `insertText`、`{"keys": …}` は `feedKeys`、`{"call": …}` は `call` で流す
- `{"remote": {…}}` は `RemoteServer.handle` へ直接渡す
- `setup.llm` の偽の提供元は `FakeLLM`（`NemAssist/Generate.swift`）。`setup.llmKeys` のとき資格情報はキーチェーンを見ない
- 状態の置き場の引数は `stateDirectory`（`~/.nem` を読みも書きもしない）
- `26-packages` の読み込みの順・`-q`・`package-load-list` は実行器の `setup.home`・`setup.args`（未）が要るので、selftest（`swift run nem-selftest`）で確かめる

## 画面の確かめ（§3）

- `scripts/snapshot.sh <台本.js> <出力.png>`。環境変数 `NEM_SCRIPT` の JS を流して PNG に書き出す
- 撮影の台本の JS は `Tests/ui/*.js`
