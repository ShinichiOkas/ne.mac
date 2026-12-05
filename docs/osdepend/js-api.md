# js-api.md の macOS 差分

この文書は nem.mac（macOS）だけの差分を書く。共通仕様は `docs/spec/js-api.md`。節番号はそちらに合わせる。

## 冒頭 状態の置き場・ホームの省略記法

- 状態の置き場は `~/.nem`（`init.js`・`custom.json`・`scripts/` などを置く）。
- ホームの省略記法は `~`（`nem.fileExists`・`nem.readFile`・`nem.findFile`・`load-file` の `path` で展開する）。

## §1.1 エンジンと言語の版

- 実装は macOS の **JavaScriptCore**（`JSContext` を 1 つ）を使う。
- JavaScriptCore（macOS 現行）は ES2020 以降を満たす（後読みも使える）。

## §1.3 マイクロタスク

- JavaScriptCore は API の呼び出しが外側に戻るときにマイクロタスクを自動で流す（実測: `Promise.resolve().then(…)` の反応は `evaluateScript` が戻る前に走る）。埋め込み側で流す処理は要らない。

## §2.2 エンジンの文言

- 例（JS のコマンドの誤り）の `TypeError: …` の後ろは JavaScriptCore の文言: `TypeError: undefined is not an object (evaluating 'args.missing.x')`。
- `nem.*` の例外を JS が `try/catch` で捕まえたとき、JavaScriptCore は exceptionHandler を呼ばない（実測）。捕まえられなかった例外は exceptionHandler 経由でエコーに `JS error: …` が出る。
- 返していない Promise の失敗が出ないのは、JavaScriptCore の公開の API が未処理の reject を知らせないため。

## §3.0 位置の単位

- 位置は Swift の `Character`（拡張書記素クラスタ）で数える。バッファは `\r\n` を 1 文字として持つ場合も、行の区切りとして数える。

## §3.7 パス

- 区切りは `/`（POSIX のパス）。`~` は `$HOME` に展開する。

## §3.10 `nem.platform`

- 値は `"mac"`。
- 例（OS を限るプロジェクトの種類）:

```js
if (nem.platform === "mac") nem.defineProjectType({name: "xcode", markers: ["*.xcodeproj"], command: "xcodebuild"});
```

## §3.11 `apple`（端末内モデル）

- `apple` は端末内モデル（`Assistant.respond`）で生成する。`user` の発言 1 つだけ。
- 複数の発言を渡したときの誤り: `Siri: apple は 1 回きりの文章の生成だけです（messages は user の発言 1 つ）`。
- 表示名は `Siri`（ai.md §4.1 の osdepend）。

## §3.12 パッケージ

- `nem.specVersion` は `Info.plist` の版 0.1.x の大版.小版を返す。
- `nem.packages()` の `file` は `/` 区切りの絶対パス。

## §5 読み込みの順と場所

- **built-in package（同梱のファイル）の置き場所**: `nem.app/Contents/Resources/scripts/`（無ければソースの `Resources/scripts/`）。
- **`init.js` の場所**: `~/.nem/init.js`。
- **撮影モード**（`NEM_SNAPSHOT`）では custom.json と init.js を読まない（nem.mac の検証用）。
- **旧い `~/.ne` からの引き継ぎ**: `~/.nem` が無く `~/.ne` がディレクトリとしてあれば、`~/.nem` を作り（権限 0700）、`~/.ne` の中身を `*.sock` 以外すべて写す。写した `init.js` の中の文字列 `~/.ne/` を `~/.nem/` に置き換える。`~/.ne` は消さない。エコーに `設定を ~/.ne から ~/.nem に写しました（~/.ne はそのまま残しています）`。JS の中の `ne.` は書き換えない（`ne` は `nem` の別名なので動く）。
- 外からの口は Unix ソケット（`*.sock`）。

## §6 `load-file` の読み直し

- トップレベルの `const`/`let`/`class` の宣言を 2 度読んだときの JavaScriptCore の文言: `SyntaxError`（`Can't create duplicate variable: 'x'`）。

## §7.1 `ai-presets.js`

- 指示の文言は `nem.platform` が `"mac"` のとき「Emacs-like text editor for macOS」「(JavaScriptCore, NOT Node.js…」。
- コマンド `siri` の doc: 「領域を端末内の AI（Apple Intelligence）に渡し、応答で置き換える。llm {provider: "apple"} と同じ」。

## §7.3 `grep.js`

- rg の場所（順に探す）: `/opt/homebrew/bin/rg`・`/usr/local/bin/rg`・`~/.cargo/bin/rg`。

## §7.4 `markdown.js`

- CSS のフォント: `-apple-system, "Hiragino Sans"`・`ui-monospace, Menlo`。

## §7.5 `project-types.js`

- `swift`（`Package.swift` → `swift build`）。
- `xcode`（`*.xcworkspace` `*.xcodeproj` → `xcodebuild`。`nem.platform === "mac"` のときだけ）。
- `gradle`: `gradlew` → `./gradlew build`。

## §7.6 `survival-card.js`

- 2 行目の修飾キーの呼び名は「Option」（`nem.platform` が `"mac"` のとき）。
