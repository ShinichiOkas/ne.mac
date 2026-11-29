# コマンドの仕組み（AD-1・AD-2）

この章は、nem の操作の唯一の面である**コマンドの登録簿**を定める。コマンドの宣言・値の型・引数の検査・二つの呼び方（call と run）・読み取り専用での拒否・未実装・キーボードマクロの記録と保存・名前の付け方・主なコマンドの戻り値の形。

規範の強さ: **必須**（揃えないと互換が壊れる）／**推奨**（揃えるのが望ましい）／**固有**（OS ごとに違ってよい）。
コマンドの一覧（名前・キー・引数・既定値・戻り値・remote・rec・int）は機械出力 [generated/commands.md](generated/commands.md) と [generated/registry.json](generated/registry.json)。この章は表に出ない**振る舞い**を書く。データモデル（位置の単位・領域・kill ring・取り消し）は [concepts.md](concepts.md)。

---

## 1. 原則

（根拠: docs/architecture.md AD-1・AD-2、Sources/NemCore/CommandSystem.swift）

- **必須**: エディタの操作はすべて**名前付きのコマンド**として登録簿に置く。キー・`M-x`・JS（`nem.call`）・外部の口（ソケット・MCP）・`M-x ai` のツールコール・キーボードマクロの再生は、どれも**コマンドを名前で呼ぶだけ**で、口ごとに別の実装を持たない。
- **必須**: 状態を読む操作（`point`・`buffer-info`・`region`・`window-list` など）もコマンドにする（ツールが見るため）。
- **必須**: すべてのコマンドに説明（doc）を付ける。空の doc は持たない（nem-selftest「every command has doc」）。doc はそのままツールの description になる。
- **必須**: コマンドは**対話なしでも呼べる**形にする。対話（ミニバッファで尋ねる）は、引数を集めるだけの薄い層として別に持つ（§6）。
- **必須**: キーボードマクロと AI のツールは同じコマンドの集合（AD-2）。マクロは `{name, args}` の列（§9）。

---

## 2. コマンドの構造

（根拠: Sources/NemCore/CommandSystem.swift `Command`・`define`・`defineCommand`・`defineUnimplemented`、Value.swift `Param`）

```
Command {
  name:         String         コマンド名（登録簿の鍵）
  doc:          String         説明（ツールの description）
  params:       [Param]        引数の宣言（順序つき）
  returns:      String         戻り値の説明（空なら戻り値なし＝null を返す）
  implemented:  Bool           実装済みか（false なら「未実装」と答える）
  recordable:   Bool           キーボードマクロに記録するか
  interactive:  Interactive?   対話で引数を集める処理（無ければ前置引数と既定値だけで呼ぶ）
  body:         (Editor, Args) -> Value   本体。誤りは投げる
}

Param {
  name:     String
  type:     integer | string | boolean | array | object | any
  doc:      String
  default:  Value?      無ければ必須。null を既定にすると「省略可・省略時は値なし」
}
```

- **必須**: `name`・`params`（名前・型・必須か・既定値）・`returns` の有無と形・`implemented`・`recordable` は registry.json と一致させる。`doc` と `returns` の文言は**推奨**（ツールの説明として AI の振る舞いに効くので、揃えるのが望ましい）。
- **必須**: `interactive` を持つかどうか（registry.json の `interactive`）は揃える。どう尋ねるか（プロンプトの文言・初期値）は**推奨**。
- **必須**: 引数の名前は小文字の英字と `-`（例 `count`・`position`・`regexp`・`buffer`）。よく使う引数は同じ名前・同じ意味で使う:

  | 引数 | 型 | 意味 |
  |---|---|---|
  | `count` | integer | 繰り返し回数。前置引数（C-u）が入る。多くは既定 `1`。**0 と負の扱いはコマンドごと**（下の注） |
  | `position`・`start`・`end` | integer | 0 始まりの書記素の位置（concepts.md §3） |
  | `line` | integer | 1 始まりの行番号 |
  | `path`・`directory` | string | パス（`~` 可・相対ならいまのディレクトリから） |
  | `name` | string | バッファ名・コマンド名・マクロ名など |
  | `buffer` | string | 対象のバッファ名。既定 `null`＝いまのバッファ |
  | `text`・`string`・`regexp` | string | 挿入する文字列・探す文字列・正規表現（ICU） |

  `count` の 0 と負（**必須**。Emacs に合わせる。2026-11-29 に直した。根拠: Sources/NemCore/Builtins.swift・Commands.swift・RegexSearch.swift・EditingExtras.swift・Macros.swift・Frames.swift）:

  | 扱い | コマンド |
  |---|---|
  | 負なら逆向き（共通の宣言 `Param.count`「負なら逆向き」） | `forward-char`・`backward-char`・`next-line`・`previous-line`・`forward-word`・`backward-word`・`delete-char`・`delete-backward-char`・`other-window`・`other-frame`・`yank-pop`・`kill-line`（負なら前の行）・`kill-word`（負なら前の語。kill ring には前に付ける）・`backward-kill-word`（負なら後ろの語）・`search-forward`・`search-backward`・`re-search-forward`・`re-search-backward`（負なら逆向きに探す。0 なら動かずポイントを返す） |
  | 0 なら何もしない・負は誤り `Negative repetition argument <n>` | `self-insert-command`・`newline`・`open-line`（引数の説明もそう書く） |
  | 1 未満は 1（逆向きは無い） | `undo`（引数の説明もそう書く） |
  | 0 以下は「誤りが出るまで」 | `call-last-kbd-macro`・`kmacro-end-or-call-macro`・名前を付けたマクロ |

  以前（2026-11-29 より前）は `kill-word`・`backward-kill-word`・検索が負を 1 に、`self-insert-command`・`newline`・`open-line` が負を 0 にしていた。

### 2.1 定義の三つの形

| 形 | 使う所 | 引数 | recordable | implemented |
|---|---|---|---|---|
| `define(name, doc, params, returns, recordable, interactive, body)` | コアのコマンド | 宣言どおり | 既定 true | true |
| `defineCommand(name, doc, run)` | 引数も戻り値も無い簡易版 | なし | true | 既定 true |
| `defineUnimplemented(name, doc)` | 口だけ（UI ファースト） | なし | **false** | **false** |

- **必須**: JS で定義したコマンド（`nem.defineCommand(name, fn, doc)`）は、引数を一つ `args: object`（既定 `null`）だけ持つ。JS の関数の第 1 引数にその object が渡る（js-api.md）。
  ```json
  {"name": "markdown-insert-link", "params": [{"name": "args", "type": "object", "required": false, "default": null}]}
  ```
- **必須**: 名前を付けたキーボードマクロは、引数 `count: integer = 1` を持つコマンドになる（§9.6）。
- **必須**: 同じ名前で定義し直すと、前の定義を黙って置き換える（JS が組み込みを置き換えることもできる。名前を付けたマクロだけは組み込みを置き換えない。§9.6）。

---

## 3. 値（Value）と型

（根拠: Sources/NemCore/Value.swift）

### 3.1 値の種類と JSON の対応

- **必須**: 引数と戻り値は JSON と同じ形の値。

  | Value | 型名（`type`） | JSON | JS | 文字列にしたとき（`description`） |
  |---|---|---|---|---|
  | null | — | `null` | `null`・`undefined` | `nil` |
  | bool | `boolean` | `true`・`false` | boolean | `t`・`nil` |
  | int | `integer` | 整数 | number（整数） | `42` |
  | string | `string` | 文字列 | string | 中身のまま |
  | list | `array` | 配列 | Array | JSON |
  | object | `object` | オブジェクト | Object | JSON |
  | （どれでも） | `any` | | | |

- **必須**: 数は**整数だけ**。浮動小数は無い。
  - JSON・JS から来た数が整数と等しい値（`3`・`3.0`）なら integer として受ける。
  - 整数でない数（`1.5`）は値に変換できない。変換できない値を含む引数のまとまりは、JS の `nem.call` では誤り `<name>: 引数はオブジェクトで渡す`。ソケットでは現状 `args` 全体が黙って `{}` 扱いになる（remote-mcp.md。→ §12 気になる点）。nem.win は誤りとして返すのが望ましい（未決）。
- **必須**: boolean と integer は別の型。`true` を integer の引数に、`1` を boolean の引数に渡すと型違い（§4）。JSON の真偽値と数を区別して読む（nem.mac は `CFBoolean` で区別している）。
- **必須**: 値を JSON の文字列にするとき（`jsonString`。マクロの表示・ツールの宣言・誤りの文言に出る）は、**オブジェクトの鍵を並べ替え**、`/` をエスケープしない。
  ```
  Value.object(["b": 1, "a": "x/y"]).jsonString  →  {"a":"x/y","b":1}
  ```

### 3.2 ツールの宣言（schema）

（根拠: Sources/NemCore/CommandSystem.swift `schema`・`commandSchemas`）

- **必須**: コマンドの宣言から、LLM のツール定義・MCP のツールの宣言をそのまま作る。形は次のとおり。

  ```json
  {
    "name": "forward-char",
    "description": "ポイントを count 文字進める",
    "input_schema": {
      "type": "object",
      "properties": {
        "count": {"type": "integer", "default": 1, "description": "繰り返し回数。負なら逆向き（C-u の前置引数）"}
      },
      "required": []
    }
  }
  ```
  - `description` は doc。`returns` が空でなければ、後ろに改行と `戻り値: <returns>` を足す。
    ```
    "description": "いまのバッファの状態を返す\n戻り値: {name, file, modified, size, point, mark, line, column, lines}"
    ```
  - 引数ごとに `description`。型が `any` でなければ `type`。既定値が null でなければ `default`。
  - `required` は既定値の無い引数の名前（宣言の順）。
- **必須**: 一覧（`commandSchemas`）は名前の順に並べ、**未実装のコマンドは既定で含めない**。
- MCP でのツール名の読み替え（`c++-mode` → `cplusplus-mode`）と、外から呼べるコマンドの絞り込み（remote）は remote-mcp.md。

### 3.3 機械出力の列の意味

[generated/commands.md](generated/commands.md) の列:

| 列 | 意味 |
|---|---|
| コマンド | 名前 |
| キー | 割り当てたキー。`(mode)` が付くものはそのモードのキーマップ、`(minibuffer)`・`(terminal)` はミニバッファ・端末のキーマップ |
| 引数 | **太字**は必須。`名前:型=既定値`。`=null` は省略可で省略時は値なし |
| 戻り値 | `returns` の説明（空なら null を返す） |
| remote | `read`＝外の口から既定で呼べる（読むだけ）／`write`＝`remote-allow-write` が t のときだけ／`never`＝外からは呼べない（remote-mcp.md） |
| rec | ✓＝キーボードマクロに記録する（`recordable`） |
| int | ✓＝対話で引数を集める処理を持つ（`interactive`） |
| 説明 | doc。未実装は `（未実装）` で始まる |

---

## 4. 引数の検査

（根拠: Sources/NemCore/CommandSystem.swift `validate`、nem-selftest「unknown arg rejected」「type checked」「required arg」）

- **必須**: どの口から呼んでも、本体の前に同じ検査を通す。検査で誤りなら本体を実行しない。順序は次のとおり。
  1. **知らない引数**: 宣言に無い名前が一つでもあれば誤り。
  2. 宣言の順に、各引数について:
     - 値があり、**null でない** → 型が合えば採る。合わなければ誤り。
     - 値が無い、または **null** → 既定値があれば既定値を採る（既定値が null なら、その引数は「値なし」のまま本体へ）。既定値が無ければ（必須なら）誤り。
- **必須**: null は「省略」と同じに扱う。必須の引数に null を渡すと「要ります」の誤り。
- **必須**: 型の変換はしない（`"3"` を integer に、`1` を boolean に読み替えない）。`any` は何でも受ける。
- **必須**: 本体には「値なし」を区別して渡す（既定値が null の引数は、省くと本体から見て無い）。例: `kill-line` の `count` が無ければ「行末まで」、あれば「count 行」。
- **推奨**: 誤りの文言（`<name>` はコマンド名）:

  | 場合 | 文言 | 例 |
  |---|---|---|
  | 知らない引数 | `<name>: 知らない引数 <引数名>` | `forward-char: 知らない引数 cnt` |
  | 型違い | `<name>: 引数 <引数名> は <型名> です（<値の JSON>）` | `forward-char: 引数 count は integer です（"x"）` |
  | 必須が無い | `<name>: 引数 <引数名> が要ります` | `insert: 引数 text が要ります` |
  | 対話で集められない | `<name>: 引数 <引数名> が要ります（対話では集められません）` | `M-x set-mark` のとき（§6.2） |
  | 知らないコマンド | `<name> は定義されていません` | `no-such は定義されていません` |
  | 未実装 | `未実装: <name>` | `未実装: transpose-chars` |

  外のエージェントは文言を読んで直すので、意味は必ず揃え、文言もできるだけ揃える。

---

## 5. call と run（二つの呼び方）

（根拠: Sources/NemCore/CommandSystem.swift `call`・`run`・`execute`、Editor.swift `handleKey`・`insertText`）

### 5.1 違い

| | **call**（構造化） | **run**（対話） |
|---|---|---|
| 使う口 | JS の `nem.call(name, args)`・ソケット / MCP・`M-x ai` のツール・マクロの再生・`call-command`・コマンドの中から別のコマンド | キー・`M-x`・JS の `nem.runCommand(name)`・メニュー（根拠: Sources/nem/AppDelegate.swift `runCommand`） |
| 引数 | 呼ぶ側が `args`（object）で全部渡す | 前置引数と、対話の処理（ミニバッファ）で集める |
| 前置引数（C-u） | 使わない | 使う（concepts.md §12.2） |
| ミニバッファ | 開かない（※） | 足りない引数を尋ねる |
| 誤り | 呼んだ側へ投げる（JS は例外、ソケットは `{"ok": false, "error": …}`、AI にはツールの誤りとして返す） | エコー領域に文言を出し、ビープ |
| 戻り値 | 呼んだ側へ返す | 捨てる |
| マクロへの記録 | しない | する（§9.2 の条件で） |

※ 本体そのものがミニバッファを使ったり run を呼んだりするコマンドは、call でも対話になることがある（`save-buffers-kill-terminal` の確かめ・`execute-extended-command`）。前者は外の口から呼ばせない（remote の `never`）が、後者は `write` に分類されている。

### 5.2 どちらでも通る共通の手順（execute）

- **必須**: 実行は次の順。call と run で同じ。
  1. 未実装なら誤り `未実装: <name>`。
  2. いまのバッファが読み取り専用で、コマンドが「書き換えるコマンド」（§7）なら誤り `Buffer is read-only: <バッファ名>`。
  3. 取り消しの区切りを入れる（連続入力の結合を除く。concepts.md §6.1）。
  4. マクロの記録の口に流す（run で、条件を満たすときだけ。§9.2）。**本体の前に**記録する。
  5. 本体を実行する。本体の間は「対話で呼ばれたか」（`calledInteractively`。run とマクロの再生は真、call・外の口・JS は偽）を本体から見られる。
  5a. **読み取り専用の見張り**（2026-11-29 に直した）: 本体の実行中に、始めのいまのバッファが読み取り専用のまま書き換えられたら（端末のバッファを除く）、書き換えを全部元に戻して（本文・見た目・取り消しの記録・変更の印・目印）誤り `Buffer is read-only: <バッファ名>` にする。本体が別の誤りを出したときも同じ。入れ子の内側で破ったときは内側が戻して誤りにする（外側の本体がその誤りを飲み込めば、外側は誤りにならない）。名前の一覧（§7）に無いコマンド（JS のコマンドなど）も、これで漏れない。
     - 正当な書き換え（表示のための作り直し）は見張りの外: ① 中身の作り直し（`setText`。Dired・*Help*・*Customize*・*Completions* の生成）、② 書く間だけ読み取り専用を外すもの（`nem.setBufferText`・`help-with-tutorial`）、③ `withInhibitReadOnly` で包んだ書き換え（Emacs の `inhibit-read-only`。Dired の印・*compilation* と *AI* への追記）。nem.win も同じ三つを用意する。
  6. いまのバッファの本文が変わっていれば領域を無効にする、など（concepts.md §4.3）。
  7. いちばん外側の実行なら「直前のコマンド」（`lastCommand`）をこのコマンドの名前にする。ただし `keyboard-quit`・`universal-argument`・`digit-argument`・`negative-argument` は変えない。
- **必須**: 「いちばん外側」とは、別のコマンドの本体の中から呼ばれたのではないこと。コマンドの中から `call` した内側のコマンドは、「直前のコマンド」を変えない。
- **必須**: call も「直前のコマンド」を変える（外の口からの `kill-line` の後の `kill-line` は kill ring でつながる）。

### 5.3 キーから run まで

- **必須**: キーが割り当てに当たると、そのコマンドを run する。割り当てが無く、キーが 1 文字（打った文字）なら `self-insert-command {text: その文字}` を run する。IME で確定した文字列も 1 回の `self-insert-command {text: 文字列}`。
- **必須**: `C-g` は割り当てが無くても `keyboard-quit`。それ以外の割り当ての無いキーは `<キー列> is undefined` とビープ。
- キーの書き方・キーマップの引き順は keys.md。

---

## 6. 対話（interactive）

（根拠: Sources/NemCore/CommandSystem.swift `run(_:prefix:)`、Builtins.swift `ask`・`prefixOrAsk`）

### 6.1 対話の処理を持つコマンド

- **必須**: 対話の処理は「前置引数を受け取り、ミニバッファなどで引数を集め、集め終えたら続き（proceed）を呼ぶ」。ミニバッファで尋ねる場合、続きは RET のときに呼ばれる（非同期）。`C-g` で中止したら呼ばれない（コマンドは実行されず、記録もされない）。
- **必須**: 集めた引数は、call と同じ検査（§4）を通ってから本体へ渡る。
- **必須**: 例外として、対話の `query-replace`・`query-replace-regexp` は、続きを呼ばずに対話の処理の中で置換を始め、応答のキーで進める。
  - 読み取り専用のバッファでは、**尋ねる前に**誤り `Buffer is read-only: <バッファ名>`（Emacs と同じ）。
  - 置換の始まりは §5.2 の共通の手順（読み取り専用の検査・取り消しの区切り・直前のコマンド）を通る。ただし本体の前の記録はしない（記録は終えたときに応答の列ごと流す。§9.3）。
  - 応答のキー（`y`・`n`・`!` …）は手順の外で受ける。取り消しは対話の全体で 1 回（Emacs と同じ）。直前に打った文字とはまとまらない。
  - （2026-11-29 に直した。以前は始まりも共通の手順を通らず、読み取り専用の検査と取り消しの区切りが無かった）
- **推奨**: よくある型:
  - 文字列を 1 つ尋ねる（`ask`）。尋ねた文字列を値に変えられなければ誤り `値が読めません: <入力>`。
  - 前置引数があればそれを、無ければ数を尋ねる（`prefixOrAsk`。`goto-line`・`goto-char`）。数でなければ誤り `数ではありません: <入力>`。
  - 引数が揃っていれば尋ねない（`save-buffer` はファイルのあるバッファでは尋ねない）。
  - 空の入力は既定を使う（`switch-to-buffer`・`kill-buffer` は `(default <名前>)` をプロンプトに出し、空なら既定の名前を渡す）。

### 6.2 対話の処理を持たないコマンド

- **必須**: 対話の処理が無いコマンドを run すると:
  1. 前置引数があり、引数 `count` を持てば `count` に入れる。
  2. `self-insert-command` なら `text` に打った文字を入れる。
  3. それでも必須の引数が欠けていれば、誤り `<name>: 引数 <引数名> が要ります（対話では集められません）`（例: `M-x set-mark`・`M-x buffer-substring`）。
  4. 残りは既定値で本体を呼ぶ。

### 6.3 M-x

- **必須**: `execute-extended-command`（`M-x`）はコマンド名をミニバッファで読み（実装済みのコマンド名を補完。一致が要る。履歴 `command`）、そのコマンドを **run** する（対話で引数を集める）。前置引数は選んだコマンドへ渡す。
- **必須**: 構造化して `execute-extended-command {command, prefix}` を呼んでも、中で run する（対話になる）。外の口からは使わず `call-command` か直接呼ぶ。

---

## 7. 読み取り専用のバッファで拒むコマンド

（根拠: Sources/NemCore/CommandSystem.swift `modifyingCommands`、Builtins.swift `yank`・`erase-buffer`、PartialEdit.swift、ShellCommand.swift）

- **必須**: 次のコマンドは、いまのバッファ（`buffer` 引数を持つものはそのバッファ）が読み取り専用なら、何もせずに誤り `Buffer is read-only: <バッファ名>` を返す。
  - 共通の手順（§5.2 の 2）で、本体の前に拒むもの: `self-insert-command`・`insert`・`newline`・`open-line`・`indent-for-tab-command`・`delete-char`・`delete-backward-char`・`delete-region`・`kill-line`・`kill-word`・`backward-kill-word`・`kill-region`・`undo`・`siri`・`llm`・`query-replace`・`query-replace-regexp`・`yank-pop`・`insert-register`・`fill-paragraph`・`comment-line`・`comment-dwim`・`dabbrev-expand`・`erase-buffer`
  - 本体で拒むもの: `yank`（端末の char モードを除く）・`erase-buffer`・`apply-patch`・`replace-text`・`create-file`・`shell-command-on-region`（`replace` が真のとき）
- **必須**: `kill-ring-save`・移動・検索・状態を読むコマンドは拒まない。
- **必須**: 上の一覧に無いコマンド（JS で定義したコマンドを含む）が読み取り専用のバッファを書き換えたら、§5.2 の 5a の見張りが書き換えを戻して同じ誤りにする。一覧は「前に拒む」（kill ring などの副作用を起こさない）ためのもので、漏れても書き換えは通らない（2026-11-29 に直した。以前は `yank-pop`・`insert-register`・`fill-paragraph`・`comment-line`・`comment-dwim`・`dabbrev-expand`・`query-replace(-regexp)`・JS のコマンドが読み取り専用のバッファを書き換えた）。

---

## 8. 未実装

（根拠: Sources/NemCore/CommandSystem.swift `defineUnimplemented`・`execute`、Builtins.swift、nem-selftest「unimplemented answers」「unimplemented throws」）

- **必須**: UI ファースト（CLAUDE.md）。口（キー・名前）だけ先に作り、中身の無いコマンドは**登録簿に載せたまま** `implemented: false` にする。
- **必須**: 未実装のコマンドは:
  - 引数を持たない。doc は `未実装`（または与えた説明）。マクロに記録しない。
  - call では誤り `未実装: <name>` を投げる。run（キー・M-x）ではエコー領域に `未実装: <name>` を出してビープ。落ちない・黙らない。
  - `M-x` の補完の候補に出さない（一致が要るので `M-x transpose-chars RET` は ` [No match]` になり、M-x からは届かない。届くのはキー〈`C-t` など〉と call）。ツールの一覧（schema）に出さない。`call-command` で呼ぶと誤り `未実装: <name>`。
  - `describe-command` では名前の後ろに `（未実装）` を付けて説明する。
- 現在の未実装（registry.json の `implemented: false`）: `transpose-chars`（`C-t`）・`capitalize-word`（`M-c`）・`upcase-word`（`M-u`）・`downcase-word`（`M-l`）・`redo`。キーは割り当ててある。
- **必須**: 外の依存が無いときに動けないコマンドも、同じ文言で答える: `eval-expression`（拡張言語が無い）→ `未実装: eval-expression`、`load-file` → `未実装: load-file（拡張言語が無い）`、`llm`・`siri`（AI の口が無い）→ `未実装: llm`／`未実装: siri`。

---

## 9. キーボードマクロ

（根拠: Sources/NemCore/Macros.swift・Persist.swift・CommandSystem.swift `execute`・`emit`、ISearch.swift `isearchExit`、QueryReplace.swift `qrFinish`、nem-selftest「キーボードマクロ」の節）

### 9.1 形

- **必須**: マクロはキー列ではなく **呼び出し `{name, args}` の列**。AI のツールコールと同じ形で、JSON で見られ、AI が組み立てた列を流しても同じ結果になる。

  ```json
  [
    {"name": "self-insert-command", "args": {"text": "- "}},
    {"name": "move-end-of-line",    "args": {}},
    {"name": "self-insert-command", "args": {"text": "!"}},
    {"name": "next-line",           "args": {}},
    {"name": "move-beginning-of-line", "args": {}}
  ]
  ```
  （`C-x ( - SPC C-e ! C-n C-a C-x )` の記録。nem-selftest で確かめている）

### 9.2 何を記録するか（記録の口）

- **必須**: 記録するのは、次をすべて満たす実行だけ:
  1. **run**（対話）で実行された（call・マクロの再生・ツールコールは記録しない）。
  2. コマンドが `recordable`（registry.json の `recordable`、generated の rec 列）。
  3. いちばん外側の実行（記録するコマンドの本体の中から呼ばれた内側のコマンドは記録しない）。
  4. 実行の時点でミニバッファが開いていない（ミニバッファの中での文字入力・編集は記録しない）。
- **必須**: ミニバッファで集めた引数は、**解決済みの値として**記録する。ミニバッファは確定の時点で閉じてから続きを呼ぶので、`C-x C-f ~/a.txt RET` は `find-file {"path": "~/a.txt"}`、`M-x goto-line RET 5 RET` は `goto-line {"line": 5}` として記録される。再生ではミニバッファを開かない。
- **必須**: `M-x` 自体（`execute-extended-command`）は記録しない。`M-x` で選んだコマンドが上の条件で記録される。`M-x` を `C-g` でやめたら何も記録しない。
- **必須**: 前置引数は引数として記録する: `C-u 3 C-f` → `forward-char {"count": 3}`。
- **必須**: **既定値と等しい引数は記録しない**（読みやすく、AI のツールコールと同じ形に）。`C-f` は `forward-char {}`（`{"count": 1}` ではない）。既定値が null の引数は、渡さなければもともと無い。
- **必須**: 続けて打った文字は 1 つにまとめる: 直前の記録も `self-insert-command` で、どちらも `count` が 1（省略）なら、`text` をつないだ 1 つの呼び出しにする。`a` `b` → `self-insert-command {"text": "ab"}`。`C-u 3 a` のように count のあるものはまとめない。
- **必須**: 記録は本体の実行の**前**に行う。したがって本体が誤りを出したコマンド（`C-f` を末尾で押したなど）も記録に残り、記録は続く。読み取り専用・未実装で拒まれたコマンドは記録しない（記録の前に拒む）。
- **必須**: 記録しないもの（`recordable: false`）の主なもの:
  - マクロのコマンドそのもの（`start-kbd-macro`・`end-kbd-macro`・`call-last-kbd-macro`・`kmacro-*`・`name-last-kbd-macro` ほか）
  - 前置引数（`universal-argument`・`digit-argument`・`negative-argument`）・`keyboard-quit`
  - ミニバッファの操作（`exit-minibuffer`・`minibuffer-complete*`・`*-history-element`）・`execute-extended-command`
  - 状態を読むだけのコマンド（`point`・`buffer-info`・`region`・`window-list`・`describe-*` ほか）
  - インクリメンタル検索の開始（`isearch-*`）と `query-replace`・`query-replace-regexp` の直接の実行（どちらも下の「結果」で記録する）
  - `call-command`・未実装のコマンド
  正確な一覧は registry.json の `recordable`。
- **必須**: 記録中（定義中）でなくても、記録の口に流れた呼び出しは外の観測者（`invocationObserver`）にも渡す。マクロの再生中は、マクロの列には足さない。

### 9.3 モードのある操作の記録（結果として記録する）

- **必須**: **インクリメンタル検索**（`C-s`・`C-r`・`C-M-s`・`C-M-r`）は、途中経過ではなく、**抜けたときの結果**を 1 つの呼び出しとして記録する。
  - 一致していて（失敗中でなく）、文字列が空でないときだけ記録する。`C-g` でやめた・一致しないまま抜けたときは記録しない。
  - 名前: 前向き `search-forward`・後ろ向き `search-backward`。正規表現は `re-search-forward`・`re-search-backward`。最後に向いていた方向で決める。
  - 引数: 文字列は `string`（正規表現は `regexp`）。`C-s` を重ねて次の一致へ進んだ回数 n が 1 以上なら `count: n + 1`。
  - 例: `C-s two RET` → `search-forward {"string": "two"}`。`C-s two C-s C-s RET` → `search-forward {"count": 3, "string": "two"}`。`C-M-s t.o RET` → `re-search-forward {"regexp": "t.o"}`。
  - 検索を `C-a` などのコマンドのキーで抜けたときは、検索の結果を記録してから、そのコマンドを記録する。
- **必須**: **query-replace**（`M-%`・`C-M-%`）は、置換を終えたときに、**応答の列**ごと 1 つの呼び出しとして記録する。
  - `query-replace {"from": "two", "to": "2", "answers": "!"}`。`answers` は打った応答を 1 文字ずつ並べたもの: `y`（`SPC`・`y`）・`n`（`DEL`・`n`）・`!`・`.`・`,`・`^`・`q`（`RET`・`q`）。
  - 一致が一つも無くて始まらなかったとき・`C-g` でやめたときは記録しない。
  - 構造化して呼ぶと、`answers` の文字を順に応答として流す。省くと `!`（残りすべて）。応答を流し終えても置換が続いていれば、そこで終える。戻り値は置き換えた数。
  - 例（nem-selftest）: `C-s two RET`、`M-% two RET 2 RET !` を記録 → `[search-forward {string: "two"}, query-replace {from: "two", to: "2", answers: "!"}]`。`"one two three two"` で再生すると `"one two three 2"`。

### 9.4 記録のコマンド

| コマンド | キー | 振る舞い |
|---|---|---|
| `start-kbd-macro {append}` | `C-x (` | 記録を始める。`append` が真（`C-u C-x (`）なら最後のマクロの後ろに足す。記録中なら誤り `Already defining keyboard macro`。`Defining kbd macro...`／`Appending to kbd macro...` |
| `end-kbd-macro` | `C-x )` | 記録を終え、最後のマクロにする。戻り値は呼び出しの数。記録中でなければ誤り `Not defining kbd macro`。`Keyboard macro defined` |
| `kmacro-start-or-end` | `<f3>` | 記録していなければ始め、記録中なら終える |
| `kmacro-end-or-call-macro {count}` | `<f4>` | 記録中なら終え、そうでなければ最後のマクロを count 回流す |
| `keyboard-quit` | `C-g` | ミニバッファの外で記録中なら記録をやめる（最後のマクロは前のまま）。`Keyboard macro aborted` |

- **必須**: 記録中はモードラインのモード名の後ろに ` Def` を出す。

### 9.5 再生

- **必須**: `call-last-kbd-macro {count}`（`C-x e`）は最後のマクロの各呼び出しを順に **call**（構造化）で実行する。これを `count` 回。
  - `count` が 0 以下（`C-u 0 C-x e`）なら誤りが出るまでくり返す（上限 100000 回）。誤りで止まっても、それ自体は誤りにしない。
  - `count` が 1 以上なら、誤りが出たらそこで止め、誤りを返す。
  - マクロが空なら誤り `No kbd macro has been defined`。記録中に呼ぶと誤り `Can't execute anonymous macro while defining one`。
  - 終えたら `(Type e to repeat macro)` を出し、**直後に `e` を打つと同じマクロをもう一度流す**（ほかのキーを打つと解除）。
- **必須**: 再生の中の呼び出しは call なので、前置引数・ミニバッファを使わず、記録もしない。また「直前のコマンド」（`lastCommand`）を変えない（いちばん外側は `call-last-kbd-macro`）。そのため、再生の中では連続 kill の結合・`yank-pop`・上下移動の桁の保持が、対話で打ったときと違う結果になりうる（nem.mac の現状。未決）。
- **必須**: 再生の中の各呼び出しの前に取り消しの区切りが入る（呼び出しごとに 1 回）。

### 9.6 名前を付けたマクロ（保存）

- **必須**: `name-last-kbd-macro {name}` は最後のマクロに名前を付け、**その名前のコマンド**として登録する。
  - 名前は前後の空白を除き、空・空白を含むものは誤り `名前に空白は使えません: <name>`。マクロが無ければ誤り `No kbd macro has been defined`。
  - 実装済みの組み込み（または JS）のコマンドと同じ名前は誤り `<name> は既にあるコマンドです`。未実装のコマンドの名前・既にある名前付きマクロの名前は上書きできる。
  - 登録したコマンドは引数 `count: integer = 1` を持ち、マクロを count 回流す（再生の規則は §9.5）。doc は `キーボードマクロ（<n> 個のコマンド）: <名前1> → <名前2> → …`。recordable。
  - したがって `M-x` で呼べ、キーにも割り当てられ、AI のツール・MCP のツールにもなる。
- **必須**: 名前を付けるたびに、名前付きマクロ全体を `~/.nem/macros.json` に書く（保存先が無い検証の環境では書かない）。形:

  ```json
  {
    "insert-ab": [{"args": {"text": "ab!"}, "name": "self-insert-command"}],
    "comment-line-js": [{"args": {}, "name": "comment-line"}, {"args": {}, "name": "next-line"}]
  }
  ```
  起動時に読み、各マクロをコマンドとして登録する。読むときは `args` が無い要素を `{}` とみなし、`name` の無い要素は捨てる。組み込みのコマンドと同じ名前のマクロは登録しない（読めなかったものとして報告する）。読めないファイルは報告して飛ばす（files-state.md）。
- **必須**: `delete-kbd-macro {name}` は名前付きマクロを消し、コマンドも登録簿から除き、ファイルを書き直す。無い名前は誤り `そのマクロはありません: <name>`。
- **必須**: `kbd-macro-contents {name}` は中身を `[{name, args}]` で返す（`name` を省くと最後のマクロ）。`list-kbd-macros` は `{名前: [{name, args}]}` を返し、`*Help*` にも出す。`describe-kbd-macro` は最後のマクロを `*Help*` に出す。
- **推奨**: 表示の形（`describe-kbd-macro`・`list-kbd-macros`）は 1 行 1 呼び出しで `<name> <args の JSON>`（args が空なら名前だけ）。例 `self-insert-command {"text":"ab!"}`。

---

## 10. 名前の付け方の約束

（根拠: Sources/NemCore 全体の命名、Sources/nem-mcp/main.swift `mcpName`）

- **必須**: Emacs に同じ働きのコマンドがあるものは、**Emacs と同じ名前**にする（`forward-char`・`kill-region`・`find-file`・`switch-to-buffer`・`query-replace`・`start-kbd-macro`・`describe-key` …）。引数の名前は Emacs の引数の意味を写すが、型と既定値は登録簿に従う。
- **必須**: nem 独自のコマンドは、小文字の英語の語を `-` でつなぐ（`buffer-lines`・`search-lines`・`apply-patch`・`replace-text`・`call-command`・`terminal-send-key`）。機能のまとまりは頭の語をそろえる（`terminal-*`・`dired-*`・`customize-*`・`llm-*`・`markdown-*`）。
- **必須**: モードを入り切りするコマンドはモードの名前そのもの（`c-mode`・`read-only-mode`。options-modes.md）。
- **必須**: コマンド名に使う字は、ツールの名前にそのまま使えるよう `[a-z0-9-]` を基本にする。それ以外の字（`c++-mode` の `+`）を使った名前は、MCP では読み替える（`+` → `plus`、`[A-Za-z0-9_-]` 以外 → `_`、64 字で切る。remote-mcp.md）。新しく作る名前では `+` などを使わない（**推奨**）。
- **必須**: 空白を含む名前は作らない（`name-last-kbd-macro` は拒む）。
- **推奨**: 読むだけのコマンドは名詞（`point`・`region`・`buffer-info`・`window-list`）、書き換えるコマンドは動詞で始める。

---

## 11. 主なコマンドの振る舞いと戻り値

（根拠: Sources/NemCore/Builtins.swift・Frames.swift・PartialEdit.swift・Macros.swift・Persist.swift・Completion.swift・MinibufferHistory.swift、nem-selftest「バッファとミニバッファ」ほか）

例はどれも、`*scratch*` を空にして `insert {"text": "hello world"}` をした後の状態から。JSON の鍵の順序は意味を持たない（nem.mac は並べ替えて出す）。

### 11.1 状態を読む

**point** → integer。ポイントの位置（書記素、0 始まり）。

```json
11
```

**buffer-name** → string。`"*scratch*"`

**buffer-info** → object。

```json
{"name": "*scratch*", "file": null, "modified": true, "size": 11,
 "point": 11, "mark": null, "line": 1, "column": 11, "lines": 1}
```
- `file` はファイルの絶対パスか null。`mark` はマークの位置か null（有効かどうかは `region` の `active`）。`line` は 1 始まり、`column` は 0 始まり（concepts.md §3.3）。`lines` は行の数。

**buffer-list** → array。古い順（末尾が最も最近。concepts.md §2.4）。ミニバッファは含まない。

```json
[{"name": "*scratch*", "file": null, "modified": true, "size": 11},
 {"name": "main.c", "file": "/Users/a/src/main.c", "modified": false, "size": 1834}]
```

**region** → object か null。`set-mark {"position": 0}` の後:

```json
{"start": 0, "end": 11, "text": "hello world", "active": true}
```
マークが無ければ `null`。マークがあって無効なら `active: false`（concepts.md §4）。

**window-list** → array。いまのフレームの窓を窓の順で。`C-x 2` の後:

```json
[{"index": 0, "buffer": "*scratch*", "point": 11, "selected": true},
 {"index": 1, "buffer": "*scratch*", "point": 11, "selected": false}]
```

**frame-list** → array。作った順。

```json
[{"id": 1, "buffer": "*scratch*", "windows": 2, "selected": true}]
```
`buffer` はそのフレームの選んでいる窓のバッファ（ミニバッファにいるときは、ミニバッファを開いた窓のバッファ）。

**buffer-string** → string。全文。**buffer-substring {start, end}** → string。範囲の外は誤り（concepts.md §3.2）。

**current-message** → string。エコー領域の文言。

**pwd** → string。いまのバッファのディレクトリ（絶対パス・末尾の `/` なし）。

**completing-read-candidates {kind, input}** → array。`kind` は `command`・`buffer`・`file`（それ以外は誤り）。`input`（既定 `""`）に前方一致する候補を並べ替えて返す。`file` はいまのバッファのディレクトリから。

```json
// {"kind": "command", "input": "kill-"}
["kill-buffer", "kill-compilation", "kill-line", "kill-region", "kill-ring-save", "kill-word"]
```

**minibuffer-history {name}** → array（古い順）。`{"name": "command"}` → `["forward-char", "move-end-of-line"]`

**kbd-macro-contents {name}** → `[{name, args}]`（§9.6）。**list-kbd-macros** → `{名前: [{name, args}]}`。

**buffer-lines・search-lines** → string（行番号つきの文字列。形は concepts.md §13.2）。

### 11.2 動かす・書き換える

| コマンド | 戻り値 | 要点 |
|---|---|---|
| `insert {text}` | integer: 挿入後のポイント | `{"text": "hello world"}` → `11` |
| `goto-char {position}` | integer: 移った位置 | 範囲の外は丸める |
| `goto-line {line}` | integer: 移った位置 | 1 始まり。範囲の外は丸める |
| `search-forward {string, count}` | integer: 一致の後ろ | 見つからなければ誤り `Search failed: "<string>"`。小文字だけの文字列は大小を区別しない。**対話で呼んだとき（キー・M-x・マクロの再生）だけ**動く前の位置にマーク。構造化の呼び出し（外の口・JS）では置かない（re-search-* と同じ規則。2026-11-29 に直した） |
| `search-backward {string, count}` | integer: 一致の頭 | 同上 |
| `re-search-forward {regexp, count}`・`re-search-backward` | integer | 正規表現は ICU（`^`・`$` は行の頭・終わり）。空の一致で止まらないよう 1 文字進める。マークは search-* と同じ規則（対話でだけ置く。以前は置かなかった） |
| `delete-region {start, end}` | string: 消した文字列 | kill ring に入れない。`{"start": 5, "end": 11}` → `" world"` |
| `forward-char {count}` ほか移動 | null | 端を越えると端まで動いて誤り |
| `find-file {path}` | string: バッファ名 | ディレクトリなら Dired のバッファ名。無いファイルは新しいバッファ（`(New file)`） |
| `switch-to-buffer {name}` | string: バッファ名 | 無ければ作る |
| `cd {directory}` | string: 新しいディレクトリ | |
| `query-replace {from, to, answers}` | integer: 置き換えた数 | §9.3 |
| `replace-text`・`apply-patch`・`create-file` | string: `ok: …` | concepts.md §13.2 |
| `end-kbd-macro` | integer: 呼び出しの数 | |
| `make-frame` | integer: フレームの数 | |
| `call-command {name, args}` | そのコマンドの戻り値 | §11.3 |
| それ以外の多く | null | registry.json の `returns` が空 |

- **必須**: 戻り値の**型と形**（integer か string か object か、object の鍵の名前）は registry.json の `returns` の説明とこの節に揃える。`ok: …` などの文字列の戻り値の文言は**推奨**。

### 11.3 call-command

- **必須**: `call-command {name, args}` は、名前のコマンドを `args`（既定 `{}`）で **call** し、その戻り値を返す。ツールの一覧に出していないコマンドを AI・MCP から呼ぶための口。
  - 自分自身は呼べない（誤り `call-command は入れ子にできません`）。
  - 無い名前は誤り `<name> は定義されていません（M-x apropos-command で探す）`。未実装は `未実装: <name>`。
  - 記録しない。外の口での許可（remote）は `call-command` 自身の分類（`write`）だけで決まる。**中のコマンドの分類は見ない**（nem.mac の現状）。したがって `remote-allow-write` が t なら、`call-command` 経由で `never` のコマンド（`save-buffers-kill-terminal` など）も呼べてしまう（→ §12 気になる点。remote-mcp.md）。

  ```json
  {"name": "call-command", "args": {"name": "goto-line", "args": {"line": 10}}}
  ```
  → `123`（10 行目の頭の位置）

### 11.4 describe-command

- **推奨**: `describe-command {name}` は説明の文を返す（2026-11-29 に直した。以前は null）。対話で呼んだとき（`<f1> x`・M-x・マクロの再生）だけ、同じ文を `*Help*` にも出す。外の口・JS から呼んだときは窓を変えない（remote の `read` に分類しているため）。文の中身: 名前（未実装なら `（未実装）`）、doc、キー、引数（`名前 (型, 省略可 既定 <JSON>) — 説明`）、戻り値、マクロに記録するか、ツール定義（§3.2 の JSON）。

---

## 12. 気になる点（ソースで見つけたもの）

1. **`call-command` が外の口の `never` を素通りする**（バグらしい）。ソケットは `call-command` 自身が許されるかしか見ない（`RemoteServer.allowed`）。`remote-allow-write` が t のとき、`{"command": "call-command", "args": {"name": "save-buffers-kill-terminal"}}` で終了の処理まで届く。読むだけの既定（`remote-allow-write` が nil）でも、`call-command` は `write` なので塞がっている。nem.win は中の名前も `never`・`read` の判定にかけるのが望ましい。（根拠: Sources/NemCore/RemoteServer.swift `allowed`・`handle`、CommandSystem.swift `registerCallCommand`）
2. ~~読み取り専用の検査の抜け~~ → **2026-11-29 に直した**。名前の一覧に加え、execute が本体の間の書き換えを見張り、読み取り専用を破ったら戻して誤りにする（§5.2 の 5a・§7）。
3. ~~`count` の意味がコマンドごとに違う~~ → **2026-11-29 に直した**。Emacs に合わせて `kill-word`・`backward-kill-word`・検索は負で逆向き、`self-insert-command`・`newline`・`open-line` は負を誤りに、`undo` は説明を「1 未満は 1」に直した（§2 の注）。
4. **整数でない数がソケットで黙って捨てられる**（§3.1）。`args` に `1.5` が一つでもあると、`args` 全体が `{}` になり、既定値で実行される（例 `forward-char {"count": 1.5}` が 1 文字進む）。誤りにすべき。
5. **誤りを出したコマンドもマクロに残る**（§9.2）。記録が本体の前なので、`C-f` を末尾で押して誤りになった呼び出しも記録され、再生ではそこで止まる。Emacs と挙動が違いうる（未決）。
6. **再生の中で「直前のコマンド」が変わらない**（§9.5）。マクロの中の `C-k C-k` は kill ring でつながらず、`C-y M-y` の `M-y` は `Previous command was not a yank` になりうる。
7. ~~`describe-command` が窓を変える・`buffer-string` が `write`~~ → **2026-11-29 に直した**。`describe-command` は外の口・JS からは窓を変えずに説明の文を返す（§11.4）。`buffer-string` は `read` に入れた（remote-mcp.md）。
8. **古いコメント**: Sources/NemCore/Editor.swift の `stateDirectory` の説明が `~/.ne` のまま（改名前の名残。振る舞いには影響しない）。
