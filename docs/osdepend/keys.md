# keys.md の macOS 差分

この文書は nem.mac（macOS）だけの差分を書く。共通仕様は `docs/spec/keys.md`。節番号はそちらに合わせる。

## §1.2 修飾の名前

- `M-` は Option（左右とも）。
- `s-` は super（⌘）。前置きの途中のメニューに無い ⌘ の組だけがこの名前になる（§3）。
- `<deletechar>` は Delete⌦・fn+Backspace。

## §2.1 一打の流れ

- 5 の取り消し操作は `cancelOperation`（→ `C-g`）。

## §2.2 修飾キー

| nem の修飾 | macOS |
|---|---|
| `C-` | Control |
| `M-` | Option（左右とも。常に Meta として使い、Option で特殊文字を打つ使い方はしない） |
| `C-M-` | Control＋Option |
| — | ⌘（Command）: **キー名にしない**（§3） |

## §2.3 基のキーの決め方

- 規則は `KeyTranslator.key`。⌘ が押されていればキー名にしない。
- Option で変わった文字ではなく、変わる前の文字を使う（Option＋x は `M-x`。`≈` ではない）。
- 名前キーでない文字キーの「修飾を無視した文字」は `charactersIgnoringModifiers`（Shift は効く）で得る。

物理キーの表（macOS のキーコード → 名前）:

| 名前 | macOS keyCode |
|---|---|
| `RET` | 36（Return）・76（テンキー Enter） |
| `TAB` | 48 |
| `DEL` | 51（Backspace） |
| `<deletechar>` | 117（前方削除） |
| `ESC` | 53 |
| `<left>` `<right>` `<down>` `<up>` | 123 124 125 126 |
| `<home>` `<end>` | 115 119 |
| `<prior>` `<next>` | 116 121 |
| `<help>` | 114（Help。PC 配列の Insert もこの番号で届く）。char モードの端末へ行くときは `<insert>` |
| `<f1>`〜`<f12>` | 122 120 99 118 96 97 98 100 101 109 103 111 |

## §3 ⌘（Command）キーとメニュー

⌘ はメニューのショートカットとしてだけ働き、メニュー項目はコマンドを名前で呼ぶ（AD-1）。⌘ を含む打鍵は、前置きの途中でメニューに無い組を除き、キー名にならない（その組は `s-<英字配列の文字>`。例 ⌘K → `s-k`）。nem.mac のメニュー:

| ショートカット | コマンド |
|---|---|
| ⌘, | `customize` |
| ⌘O | `find-file` |
| ⌘S | `save-buffer` |
| ⇧⌘S | `write-file` |
| ⌘W | `kill-buffer` |
| ⌘Z | `undo` |
| ⌘X | `kill-region` |
| ⌘C | `kill-ring-save` |
| ⌘V | `yank`（端末の char モードでは `terminal-paste` になる） |
| ⌘A | `mark-whole-buffer` |
| ⌘F | `isearch-forward` |
| ⌘2 / ⌘3 | `split-window-below` / `split-window-right` |
| ⌘` | `other-window` |
| ⌘0 / ⌘1 | `delete-window` / `delete-other-windows` |
| ⌘Q | `save-buffers-kill-terminal` |
| ⌘H・⌘M | OS の「隠す」「しまう」（nem のコマンドではない） |

## §6.1 端末の char モード

- ⌘ はキー名にならないので、端末にも送らない（メニューのコマンドになる）。⌘V（`yank`）は char モードでは `terminal-paste`（bracketed paste）になる。

## §7 IME の制御

- §7.1 英字配列: `TISCopyCurrentASCIICapableKeyboardLayoutInputSource` の配列を `UCKeyTranslate` で引く。
- §7.2 英字の入力にする: `TISCopyCurrentASCIICapableKeyboardInputSource`・`TISSelectInputSource` で、いまの入力ソースを覚えて英字の入力ソースに切り替え、偽に戻ったら戻す。

## §9 対応の要約

| 項目 | nem.mac |
|---|---|
| Meta | Option（左右） |
| ⌘ | メニューのショートカットのみ。キー名にならない |
| 名前キー | keyCode 表（§2.3） |
| 文字キー＋修飾 | `charactersIgnoringModifiers` |
| 前置きの後の IME 迂回 | 英字配列で物理キーを直す |
| M-x 中の英字入力 | 入力ソースを英字に切り替え・戻す |
| 変換中 | 全キーを IME へ |
| 確定文字列 | `insertText` → §2.4 |

## §10 気になる点

- Option を常に Meta にするため、Option でしか打てない文字（配列によっては `\` など）を打つ手段が無い可能性がある（未確認）。
