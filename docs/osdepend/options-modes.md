# options-modes.md の macOS の差分

共通仕様 `docs/spec/options-modes.md` のうち、macOS（nem.mac）で具体が決まる箇所。章・節の番号は共通仕様に合わせる。

## 状態の置き場（§1.6・§4.4）

- 状態の置き場は `~/.nem/`。`custom.json`・`init.js`・`macros.json` などをここに置く。
- `user-scripts-directory` の既定は `"~/.nem/scripts"`。
- customize の画面の「保存先:」は、ホームの下のパスを `~` で縮めて表示する（§1.7）。

## customize のキー（§1.7）

- `customize`（全部）は `⌘,` に割り当てる。

## built-in package（同梱の JS）の置き場所（§4.4）

- `nem.app/Contents/Resources/scripts/*.js`。

## JS の実行系・コアの実装言語（§1.1・§1.5・§7）

- JS の実行系は JavaScriptCore（OS 標準）。
- コアの宣言は Swift で書く（設定項目の `group` を省いたときの既定 `editing` はコア側の登録）。

## システムの色（§3.6）

| 名前 | macOS の値 |
|---|---|
| `link` | linkColor |
| `secondary` | secondaryLabelColor |
| `tertiary` | tertiaryLabelColor |
| `accent` | controlAccentColor |
| `code-bg` | 前景色の 7% の不透明度 |
| `quote-bg` | アクセント色の 8% の不透明度 |
| `blue` `purple` `teal` `green` `orange` `red` `pink` `indigo` `brown` `gray` | system 各色（NSColor） |

16 色の 0・7・15 は外観（Aqua／Dark Aqua）で明暗を変える。システムの色は NSColor のシステム色。

## 正規表現（§3.9・§3.3）

- NSRegularExpression（ICU）。位置は UTF-16 で答えるので、色を付けるときに文字（書記素クラスタ）の位置へ直す。

## 同梱の JS の振り分け（§7）

- AI の組の派生コマンド `siri`（ai-presets.js）は `llm {provider: "apple"}` の派生。
- プロジェクトの種類 `swift`・`xcode` は mac だけで有効。`gradle` の目印は OS で違う。
