# ファイルと状態（~/.nem・ファイルの読み書き・起動の口・インストール）

この章は、nem.mac と nem.win が共通に守る「ディスクの上の形」と「外からファイルを開く口」を決める。
規範の強さ: **必須**（揃えないと互換が壊れる）／**推奨**（揃えるのが望ましい）／**固有**（OS ごとに違ってよい。Windows の案を添える）。
コマンド・設定項目の一覧表は `docs/spec/generated/{commands,options}.md` を見る（ここでは写さない）。

---

## 1. 状態の置き場所 `~/.nem`

### 1.1 場所（固有）

| OS | 場所 | 状態 |
|---|---|---|
| macOS | `~/.nem/`（`$HOME/.nem`） | 実装済み |
| Windows | `%USERPROFILE%\.nem\` | **案**（platform.md §1 の案と同じ。決めるのは W-23）。nem.mac と同じ中身を持ち運べるよう、`%APPDATA%` ではなくホームの直下 |

- ディレクトリが無ければ、書くときに作る（**必須**）。nem.mac は外の口（ソケット）を開くときと、旧い `~/.ne` から写すときにだけ権限 0700 で作る。ほかの書き込みは権限を指定せずに作る（参考）。
- 検証用の起動（環境変数 `NEM_SNAPSHOT` を与えた撮影の起動）では `~/.nem` を**読みも書きもしない**（**推奨**。利用者の状態に触れないため）。
- 環境変数 **`NEM_HOME`** を与えると、`~/.nem` の代わりにその場所を状態の置き場にする（検証用。nem.win と同じ名前。2026-12-02 に nem.mac にも足した）。このとき旧い `~/.ne` からの引き継ぎはしない。`nem.sock` も `NEM_HOME` の中（`NEM_SOCKET` を与えればそこ）。
- **`scripts/`**（user package の既定の置き場・設定項目 `user-scripts-directory`）は**読むだけで作らない**（無いのは誤りではない。2026-12-02・S-71）。
  （根拠: Sources/nem/AppDelegate.swift、Sources/NemCore/Persist.swift）

### 1.2 中身の一覧

| ファイル | 書くもの | 読む時期 | 形 | OS をまたいで共有できるか |
|---|---|---|---|---|
| `init.js` | 利用者（手書き） | 起動の最後 | JavaScript（UTF-8） | 中身次第（パスや OS 固有のコマンドを書けば共有できない） |
| `scripts/*.js` | 利用者（user package。配られた JS を置く） | 起動時（built-in package の後・`init.js` の前） | JavaScript（UTF-8・先頭にヘッダ〈js-api.md §3.12〉） | 中身次第（`init.js` と同じ） |
| `custom.json` | `save-options`・`customize-save`（C-c C-c） | 起動時 | JSON オブジェクト | おおむね可。`font-family`・`@名前` の色・`grep-command` の値は OS 依存になりうる（§1.4） |
| `macros.json` | `name-last-kbd-macro`・`delete-kbd-macro` | 起動時 | JSON オブジェクト | 可（コマンド名・引数が揃っていれば。§1.5） |
| `compile-commands.json` | `compile`（コマンドが変わったとき） | 起動時 | JSON オブジェクト | キーが絶対パスなので、実質 OS ごとに別の項目になる（§1.6） |
| `history.json` | ミニバッファの入力を確定するたび（`savehist-mode` が t のとき） | 起動時 | JSON オブジェクト | 可。ただしファイル名の履歴などはパスを含む（§1.7） |
| `nem.sock` | nem.app が起動時に作る | — | Unix ドメインソケット | 共有しない（実行中だけのもの。§1.8） |

- JSON のファイルはすべて **UTF-8・BOM なし** で書く（**必須**）。書く中身（どの鍵・どの値を書くか。各節）は**必須**。並べ方は commands.md §3.3 の正規形（鍵を並べ替えた 1 行の詰めた JSON、`/` をエスケープしない）で書くのを**参考**とする。読む側は空白・改行・鍵の順に依存してはならない（**必須**）。
- 書くときは一時ファイルに書いてから置き換える（atomic）。書けなければエコー領域に「`<ファイル名> に書けません: <理由>`」と出して続ける（続けるのは**推奨**、文言は**必須**〈commands.md §0〉）。
  （根拠: Sources/NemCore/Persist.swift `writeState`、Sources/NemCore/Value.swift `jsonString`）

### 1.3 起動時の読み込みの順（必須）

1. 旧い名前 `~/.ne` からの引き継ぎ（§2。macOS のみ）
2. `macros.json`・`history.json`・`compile-commands.json`（`loadPersistentState`）
3. `custom.json`（`loadCustomOptions`。まだ登録されていない設定項目の値も取っておき、後で登録されたときに効く）
4. **built-in package**: 同梱の JS。ファイル名のバイトの順に読む（`ai-presets.js`・`c-family.js`・`doctor.js`・`grep.js`・`markdown.js`・`packages.js`・`project-types.js`・`survival-card.js`・`tetris.js`）
5. **user package**（2026-12-02・S-71）: 設定項目 `user-scripts-directory`（既定 `~/.nem/scripts`）の**直下の** `*.js` をファイル名のバイトの順に読む。名前が `.`・`#`・`~` で始まるファイル・下位のフォルダ・`.js` 以外は読まない。`package-load-list` で選ぶ。built-in と同じ名前のファイルも両方読み、後（user）の定義が勝つ。各ファイルはヘッダの `Package-Requires` を評価の前に確かめ、満たさなければ読まない（js-api.md §3.12）
6. `init.js`（手書き。最後に読むので、ここでの設定が customize の値と user package を上書きする）
7. 外の口（`nem.sock`）を開く（設定項目 `remote-enabled` が t のとき）
8. コマンドラインで渡されたファイルを開く（§4.3）

- **`-q`・`--no-init-file`**（起動の引数。2026-12-02・S-76。Emacs と同じ名前）: 3 の `custom.json`・5 の user package・6 の `init.js` を読まない（2・4・7・8 はする）。user package は中身を読まずに `nem.packages()` に `status: "disabled"`・`reason: "-q で起動しているので読まない"` で記録する。**`-q` の起動では `custom.json` に書かない**（`save-options`・`customize-save` は誤り `-q で起動しているので custom.json に保存しません`）。渡し方は固有: nem.mac は起動用のコマンド `nem -q [ファイル…]`（起動中の nem に渡さず `open -n` で新しい nem を起こし、`--args -q` を渡す）か `open -n -a nem.app --args -q`。nem.win は `nem -q`。
- 設定項目 `user-scripts-directory`・`package-load-list` は 5 より前に要るので、効くのは `custom.json` の値だけ（`init.js`・`set-option` で変えても次の起動から）。`user-scripts-directory` の `~/.nem` は状態の置き場（`NEM_HOME`）、ほかの `~` はホーム、相対は `~/.nem` からの相対。

- 2〜5 で起きた知らせは、起動の最後に **1 つにまとめて** エコー領域に出す（**必須**。エコーの文言なので commands.md §0）。この順に、あるものだけを全角の `／` でつなぐ:
  1. `読めなかったもの: <名前>, <名前>`（例 `macros.json: insert-ab, compile-commands.json`）
  2. `custom.json: 型の合わない値を飛ばしました: <名前>, <名前>`
  3. `JS の読み込みで誤り: <ファイル名>: <誤り> / <ファイル名>: <誤り>`（同梱の JS・user package・init.js。ファイルの間は半角の ` / `）
  4. `パッケージを読み込まなかった: <名前>（<理由>）, <名前>（<理由>）`（要求を満たさない・`Package-Requires` が読めない物。`-q`・`package-load-list` で意図して読まなかった物は出さない。2026-12-02）
  5. `型の合わない設定の値を捨てました: <名前>（<値の JSON> は <型> ではない）, …`
- 3 で取っておいた未登録の項目の値は、4〜6 でその項目が宣言された時点で型を検め、合わなければ捨てる（全体の値からも保存済みの記録からも消える。**必須**）。
- 読めないファイル（JSON でない・オブジェクトでない）は、その中身を使わずに続ける。ファイルが無いのは誤りではない（**必須**）。読めない `custom.json` も 1 の「読めなかったもの」に `custom.json` として並べ（例 `読めなかったもの: macros.json: insert-ab, custom.json`）、その起動の間は上書きしない（§1.4・options-modes.md §1.6。2026-12-02 に足した。追跡表 S-30）。
  （根拠: Sources/nem/AppDelegate.swift `applicationDidFinishLaunching`、Sources/NemScript/Scripting.swift `loadStartup`・`startupReport`・`loadDirectory`、Sources/NemCore/Options.swift `defineOption`）

### 1.4 `custom.json`（必須）

**形**: 鍵が設定項目の名前、値がその値（JSON の型は項目の型: integer・boolean・string・そのほか JSON）。特別な鍵 `"@faces"` に顔（色付けの色）を入れる。

```json
{
  "@faces": {
    "keyword": {"bold": true, "fg": "#c03030"},
    "comment": {"fg": 8, "italic": true}
  },
  "fill-column": 80,
  "tab-width": 4,
  "remote-allow-write": true
}
```

- **書く規則**: 全体の値（global）のうち **既定値と違うものだけ** を書く。登録されていない名前の値（読み込んだが、まだどのモードも宣言していない項目）も、そのまま書き戻す（共有の要。nem.win が知らない項目を nem.mac の custom.json に残しても消えない）。バッファごとの値（`set-option` の local）は書かない。
- **`@faces` の値**: 既定と違う顔だけ。オブジェクトの鍵は `fg`・`bg`（色）、`bold`・`italic`・`underline`・`strike`（真のときだけ書く）。色の書き方は次のどれか:
  - 整数 `0`〜`255`: 端末の 256 色の番号
  - 文字列 `"#rrggbb"`: 小文字の 16 進 6 桁（nem.mac は小文字で書く。読むときは大小どちらも受ける）
  - 文字列 `"@名前"`: OS のシステムの色（macOS の名前付きの色。例 `@link`）。**固有**: Windows で知らない名前は既定の色として扱うのを推す（案）
- **読めないファイルは上書きしない**（必須。2026-12-02。S-30）: 読み出せない・UTF-8 でない・JSON でない・オブジェクトでないファイルは、起動の知らせに出し、`save-options`・customize の保存を誤りにする（文言は options-modes.md §1.6）。BOM は読み飛ばし、空白だけは空のオブジェクト。
- **読む規則**: `@` で始まる鍵は設定項目として扱わない。登録済みの項目で型が合わない値は飛ばして名前を報告する。顔の値が読めない（色が範囲外・オブジェクトでない）ものは `@faces.<名前>` として報告する。
- **OS をまたぐときの注意**（共有の問題点。仕様ではなく事実）:
  - `font-family` はフォント名なので OS 依存（空文字ならシステムの等幅フォント）
  - 同梱の `grep.js` は ripgrep を見つけると `grep-command` の**既定値**を `"/opt/homebrew/bin/rg -n --no-heading --color=never -e"` のような絶対パスに変えて宣言し直す。全体の値ではないので custom.json には書かれない（2026-11-29 に直した。以前は全体の値を変え、`save-options` で mac のパスが保存された）
  （根拠: Sources/NemCore/Options.swift `saveCustomOptions`・`loadCustomOptions`、Sources/NemCore/Customize.swift `faceValue`・`faceStyle`・`parseColor`、Resources/modes/grep.js、Sources/nem-selftest/main.swift「custom.json round trip」）

### 1.5 `macros.json`（必須）

**形**: 鍵がマクロの名前（＝コマンド名）、値が `{name, args}` の配列（AD-2: マクロはキー列ではなくコマンドの呼び出しの列）。

```json
{
  "comment-line-js": [
    {"args": {"text": "// "}, "name": "self-insert-command"},
    {"args": {}, "name": "move-beginning-of-line"},
    {"args": {}, "name": "next-line"}
  ],
  "fix-quotes": [
    {"args": {"answers": "yyn!", "from": "“", "to": "\""}, "name": "query-replace"}
  ]
}
```

- `args` は **既定値と違う引数だけ** を入れたオブジェクト（記録の規則。features.md「キーボードマクロ」）。書くときは常に `args` を書く（空なら `{}`）。読むときは `args` が無くてもよい。
- **読む規則**: 値が配列でない名前は報告して飛ばす。配列の中で `name` の無い要素は黙って捨てる。**組み込みの（実装済みの）コマンドと同じ名前は登録せず**、`macros.json: <名前>（既にあるコマンド）` と報告する。
- 名前を付けたマクロは、読み込むとコマンドとして登録される。そのコマンドは引数 `count`（integer、既定 1。回数。0 以下なら誤りが出るまで最大 100000 回）を受ける。
- 最後に記録した無名のマクロ（C-x e で流すもの）は**保存しない**。
  （根拠: Sources/NemCore/Persist.swift、Sources/NemCore/Macros.swift、Sources/nem-selftest/main.swift「再起動しても残す」）

### 1.6 `compile-commands.json`（必須）

**形**: 鍵が「コマンドを走らせたディレクトリの絶対パス」（プロジェクトの根、またはプロジェクトが見つからなかったときのバッファのディレクトリ）、値がコマンドの文字列。

```json
{
  "/Users/me/work/ne.mac": "swift build -c release",
  "/Users/me/work/tool": "make all"
}
```

- `M-x compile` で走らせたコマンドが、そのディレクトリで覚えているものと違えば、覚え直してすぐ書く。
- 値が文字列でない鍵は黙って捨てる。
- **固有（Windows の案）**: 鍵は Windows の絶対パス（例 `C:\Users\me\work\tool`）。区切りの表記（`\`／`/`）と大小文字の正規化の規則は未決 W-10。nem.mac の鍵とは重ならないので、同じファイルに両方の項目が並んでよい（どちらも知らない鍵を消さない＝**必須**。nem.mac は読み込んだ全項目を書き戻すので満たしている）。
  （根拠: Sources/NemCore/Compile.swift `compile`・`compileDefaults`、Sources/NemCore/Persist.swift）

### 1.7 `history.json`（必須）

**形**: 鍵が履歴の名前、値が入力の文字列の配列（**古い順**。最新が末尾）。

```json
{
  "command": ["compile", "grep", "forward-char"],
  "file": ["~/work/ne.mac/README.md"],
  "grep": ["grep -rnHI --exclude-dir=.git -e TODO ."],
  "shell-command": ["ls -la"]
}
```

- 履歴の名前（nem.mac が使うもの）: `minibuffer`（既定）・`command`（M-x）・`file`・`buffer`・`option`・`compile`・`grep`・`shell-command`・`replace`・`replace-regexp`・`ai`・`llm-provider`・`llm-model`。名前の綴りは**必須**（共有すると混ざるため）。
- 1 つの名前につき最大 **100** 件。同じ入力は前の位置から除いて末尾へ足す。空の入力は足さない。
- 伏せ字の入力（API キーなど）は履歴に入らないので、ファイルにも書かれない（**必須**）。
- `savehist-mode` が nil のときは書かない（読むのは常に）。
- 起動時は「保存した履歴（古い側）＋この起動で増えたもの（新しい側）」を合わせ、100 件を超えた古い分を捨てる。
- `clear-minibuffer-history`（引数 `name`。省略で全部）は保存からも消す。全部が空になればファイルを消す。
  （根拠: Sources/NemCore/MinibufferHistory.swift、Sources/NemCore/Persist.swift、Sources/nem-selftest/main.swift「ミニバッファの履歴を残す」）

### 1.8 `nem.sock`（固有）

- 外の口（AD-3。nem-mcp がつなぐ）。手順（プロトコル）は別の章で決める。ここでは置き場所だけ: macOS は `~/.nem/nem.sock`（ソケットは 0600、ディレクトリは 0700 で作る）。環境変数 `NEM_SOCKET` で場所を変えられる。`remote-enabled` が nil なら開かない（変えたら起動し直す）。
- `~/.nem` を持ち運ぶとき、`*.sock` は写さない（旧い名前からの引き継ぎもソケットは写さない）。
- **Windows の案**: `%USERPROFILE%\.nem\nem.sock`（Windows 10 以降の AF_UNIX）か名前付きパイプ。未決 W-4（推奨は remote-mcp.md §6.2）。
  （根拠: Sources/nem/AppDelegate.swift、Sources/NemCore/RemoteServer.swift）

### 1.9 `~/.nem` の外にある状態（固有）

`~/.nem` を共有しても、次のものは運ばれない。

| もの | macOS での場所 | Windows の案 |
|---|---|---|
| LLM の選択（`llm.provider`・`llm.model.<提供元>`・`llm.ollama.host`） | UserDefaults（`app.nem.mac`） | 未決 W-3（推奨は両版とも `~/.nem/llm.json`） |
| API キー | キーチェーン（汎用パスワード。サービス `app.nem.mac.llm`、アカウントは提供元の名前） | 資格情報マネージャー。対象名 `app.nem.win.llm/<提供元>`（案。ai.md §2・platform.md §1） |
| API キー（環境変数の代わり） | `ANTHROPIC_API_KEY`・`OPENAI_API_KEY`・`GEMINI_API_KEY`／`GOOGLE_API_KEY`・`XAI_API_KEY`、`OLLAMA_HOST` | 同じ名前（**推奨**） |
| 最初の窓の位置と大きさ | NSWindow の自動保存名 `nem.main` | OS の作法で（案） |

（根拠: Sources/NemAssist/LLM.swift `LLMSettings`、Sources/nem/AppDelegate.swift `openWindow`）

---

## 2. 旧い名前 `~/.ne` からの引き継ぎ（固有・macOS のみ）

nem はもと ne という名前だった。nem.mac は起動のたびに次を確かめる（撮影の起動では行わない）。

1. `~/.nem` が**無く**、`~/.ne` がディレクトリとしてあれば: `~/.nem` を 0700 で作り、`~/.ne` の直下の項目を **`.sock` で終わるもの以外すべて** 写す（元は消さない）。写した `init.js` の中の文字列 `~/.ne/` を `~/.nem/` に置き換える。エコー領域に「`設定を ~/.ne から ~/.nem に写しました（~/.ne はそのまま残しています）`」。
2. UserDefaults に `llm.provider` が無く、旧いドメイン `app.ne.mac` があれば、`llm.` で始まる鍵をすべて写す。
3. API キーは読むときに、新しいサービス `app.nem.mac.llm` に無く旧い `app.ne.mac.llm` にあれば、新しい方へ写して使う。
4. JS の `ne.` は `nem.` の別名として当面動く（init.js を書き換えなくてよい）。

nem.win には旧い名前の利用者がいないので、この引き継ぎは**不要**。
（根拠: Sources/nem/AppDelegate.swift `migrateFromOldName`、Sources/NemAssist/LLM.swift）

---

## 3. ファイルの読み書き

### 3.1 バッファの中の表現（必須）

- バッファの中は常に **Unicode・改行は LF だけ**。文字コードと改行の種類はバッファごとの属性（coding）として持ち、保存のときに戻す。
- coding は 3 つの値の組: `encoding`（`utf-8` か `cp932`）・`lineEnding`（`lf` か `crlf`）・`bom`（真偽。UTF-8 のときだけ意味を持つ）。新しいバッファの既定は `utf-8`・`lf`・BOM なし。
- 対応する文字コードは **UTF-8 と CP932（Windows の Shift_JIS。Microsoft の拡張 ①・～ などを含む）だけ**。ほかは保留（docs/survival.md の師匠の決定）。
  （根拠: Sources/NemCore/Coding.swift）

### 3.2 読むときの判定の順（必須）

1. **BOM**: 先頭が `EF BB BF` なら取り除き、`bom = true` を覚える（文字コードを cp932 と指定して読み直すときは BOM を見ない）。
2. **文字コード**: 指定が無ければ **UTF-8 → CP932** の順に試し、最初に正しく読めたものにする。どちらでも読めなければ誤り「`文字コードが読めません（utf-8・cp932 のどれでもない）`」（find-file では「`Cannot read <パス>: …`」）。指定があればその 1 つだけを試す。
3. **改行**: 読んだ文字列に `CR LF` の並びが **1 つでもあれば** `crlf` とし、すべての `CR LF` を `LF` にする。無ければ `lf`。単独の `CR` はそのまま文字として残る。
   - したがって LF と CRLF が混ざったファイルは `crlf` と判定され、保存するとすべての行が CRLF になる（事実。Emacs と同じく混在は正規化される）。
4. 結果が CP932 なら `bom = false` にする。

空のファイルは UTF-8・LF になる。
（根拠: Sources/NemCore/Coding.swift `FileCoding.decode`、Sources/nem-selftest/main.swift「detect cp932 + crlf」「bom stripped and remembered」）

### 3.3 保存（必須）

- 改行が `crlf` なら `LF` をすべて `CR LF` にしてから、文字コードで符号化する。表せない文字があれば**保存しない**で誤り: 「`cp932 で表せない文字があります（😀）。M-x set-buffer-file-coding-system で utf-8 にしてください`」（括弧の中は最初の表せない文字）。バッファの変更の印は残る。
- `utf-8` で `bom = true` なら先頭に `EF BB BF` を付ける。
- 書き方は一時ファイルに書いて置き換える（atomic）。成功したら変更の印を外し、エコー領域に「`Wrote <絶対パス>`」、それから `after-save-hook` を走らせる。
- `save-buffer` は変更が無ければ書かずに「`(No changes need to be saved)`」。ファイルの無いバッファは対話なら保存先を尋ね（「`File to save in: `」）、構造化の呼び出しでは引数 `path` が要る（無ければ誤り「`Buffer has no file（path を与える）`」）。`path` を与えるとそのファイルにし、バッファ名をファイル名に変え（重なれば `名前<2>`）、モードをファイル名から決め直す。
- `write-file`（引数 `path`）は常にそのファイルへ保存し、以後そのファイルのバッファにする。
- **バックアップファイル（`file~`）は作らない**。自動保存（`#file#`）も作らない（docs/survival.md: Dired の `~` は保留「バックアップファイルを作らない」）。
- **保存前のフック（before-save-hook）は無い**。保存に関わるフックは `after-save-hook` だけ。
  （根拠: Sources/NemCore/Editor.swift `save`、Sources/NemCore/Builtins.swift `save-buffer`・`write-file`、Sources/NemCore/Coding.swift `encode`）

### 3.4 開く（必須）

- `find-file`（引数 `path`。`~` 可、相対ならいまのバッファのディレクトリから）。パスは正規化（`..`・`.` を解く）した絶対パスで比べ、**既に開いているファイルならそのバッファ** を返す。
- ディレクトリなら Dired で開く（features.md「Dired」）。
- **存在しないファイル**: 空の新しいバッファを作り、そのファイルに結び付ける（ファイルはまだ作らない）。エコー領域に「`(New file)`」。保存して初めてファイルができる。coding は既定（utf-8・lf）。
- 開いたら、ファイル名からメジャーモードを決め、`find-file-hook` を走らせる（存在しないファイルでも走る）。
- バッファ名はファイル名（重なれば `名前<2>`・`名前<3>` …）。戻り値はバッファ名。
  （根拠: Sources/NemCore/Editor.swift `findFile`、Sources/NemCore/Builtins.swift `find-file`）

### 3.5 フック（必須）

| フック | いつ | 引数 |
|---|---|---|
| `find-file-hook` | ファイルを開いた直後（モードを決めた後） | バッファ名 |
| `after-save-hook` | 保存に成功した直後 | バッファ名 |

- JS からは `nem.addHook(フック名, id, fn(bufferName))`／`nem.removeHook(フック名, id)` で付け外す（JS の API の詳細は別の章）。
- フックが誤りを投げたら、**そのフックを外して** エコー領域に「`<フック名> のフック <id> を外しました: <誤り>`」と出す（ほかのフックは続けて走る）。
  （根拠: Sources/NemCore/Modes.swift `runHooks`、Sources/NemScript/Scripting.swift の API の一覧）

### 3.6 文字コードのコマンド（必須）

引数の名前と受ける綴り:

| 引数 | 受ける値（大小を区別しない） | 意味 |
|---|---|---|
| `coding` | `utf-8`・`utf-8-with-signature`・`cp932`。別名 `sjis`・`shift_jis`・`shift-jis`・`windows-31j` は `cp932`。末尾に `-unix`・`-dos` を付けてよい（`describe-coding-system` の `name` をそのまま受ける。2026-11-29 に直した） | 文字コード（と BOM・改行） |
| `eol` | `lf`・`crlf`。別名 `unix`＝lf、`dos`＝crlf | 改行 |

- `coding` の読み方: 末尾の `-unix`／`-dos` を改行に（`eol` 引数があればそちらが勝つ）、続けて末尾の `-with-signature` を「BOM 付き」に、残りを文字コードにする。`-with-signature` は utf-8 だけ（cp932 に付けると誤り「`-with-signature（BOM）は utf-8 だけ: <値>`」）。
- ほかの値は誤り「`文字コードは utf-8・utf-8-with-signature・cp932 のどれか（末尾に -unix・-dos を付けてよい）: <値>`」「`改行は lf・crlf のどれか: <値>`」。

- **`set-buffer-file-coding-system`**（`C-x RET f`。引数 `coding`・`eol`、どちらも省略可＝変えない）: 保存のときの coding を変え、バッファに変更の印を付ける（保存し直させるため）。`coding` を与えたとき、`bom` は名前で決まる: `utf-8-with-signature…` なら付け、`utf-8…`・`cp932…` なら外す（Emacs と同じ。2026-11-29 に直した。以前は BOM を付ける手段が無く、`utf-8` を与えても読んだファイルの BOM を保っていた）。`coding` を省いて `eol` だけ変えるときは `bom` を変えない。どちらの場合も、変えた後の coding 全体を「保存の側で明示した coding」としてバッファに覚える（Emacs の `buffer-file-coding-system-explicit` の cdr。`revert-buffer` で消えない。2026-11-30 に直した）。エコー「`Coding system: <name>`」。
  - 対話では 1 つの文字列で尋ねる（補完の候補 `utf-8`・`utf-8-with-signature`・`cp932`・`utf-8-unix`・`utf-8-dos`・`utf-8-with-signature-unix`・`utf-8-with-signature-dos`・`cp932-unix`・`cp932-dos`）。末尾 `-dos`／`-unix` を eol に、残りを coding に割る。例: `cp932-dos` → `{coding: "cp932", eol: "crlf"}`、`-unix` だけなら eol だけ。
- **`revert-buffer-with-coding-system`**（`C-x RET r`。引数 `coding`、省略可）: `coding` を与えればファイルを**その文字コードで**読み直し（判定しない）、その文字コードを「読むときに明示した文字コード」としてバッファに覚える。省略（または空の入力）なら §3.2 の順（UTF-8 → CP932）で**判定し直して**読み、覚えた文字コードを忘れる。`coding` を与えたときは、保存の側で明示した coding も忘れ、読んだ coding で保存する（Emacs も明示を「読む側だけ」にし直す）。省略したときは保存の側の明示を保つ。`coding` に `-with-signature` を付けても BOM は §3.2 の 1 のとおりファイルで決まる。改行はどちらでも §3.2 の 3 で判定し直す。`eol` は対話で `-dos` を付けても使わない（無視される）。
- **`revert-buffer`**（special-mode の `g` も）: 一覧のバッファ（Dired・`*compilation*`・`*grep*`・`*Customize*`・`*Buffer List*`）ではそのバッファの読み直し方で作り直す。ファイルのバッファでは、**Emacs と同じく**、`revert-buffer-with-coding-system` で文字コードを指定して読んだバッファはその文字コードで読み直し、ほかは §3.2 の順で**判定し直す**（Emacs の `buffer-file-coding-system-explicit` の read の側。`set-buffer-file-coding-system` は保存の側だけを変えるので、読み直しには効かない）。読み直した後のバッファの coding（保存に使うもの・`describe-coding-system` が返すもの）は、保存の側で明示した coding があればそれ、無ければ判定した（読んだ）coding（Emacs と同じく保存の側の明示を保つ。2026-11-30 に直した。以前は判定した値で上書きし、`set-buffer-file-coding-system` の指定が消えた）。エコーの `<name>` は読んだ coding。2026-11-29 に直した（以前はいまの文字コードを指定して読み、判定し直さなかった）。編集は確かめずに捨てる。ポイントはできるだけ同じ位置（文字の番号を末尾で切る）に保つ。エコー「`Reverted <ファイル名> (<name>)`」。ファイルの無いバッファでは誤り「`このバッファは読み直せません`」。
- **`describe-coding-system`**（引数なし）: 戻り値

```json
{"coding": "cp932", "eol": "crlf", "bom": false, "name": "cp932-dos"}
```

  `name` は `<coding>[-with-signature]-<unix|dos>`（例 `utf-8-with-signature-unix`）。エコー「`Coding system: <name>`」。`name` は `set-buffer-file-coding-system` の `coding` にそのまま渡せる（往復できる。2026-11-29 に直した）。
- モードラインの印（**推奨**。Emacs と同じ）: 文字コード `U`（utf-8）／`S`（cp932）、改行 `:`（lf）／`\`（crlf）。例 `U:`・`S\`。
  （根拠: Sources/NemCore/Coding.swift `registerCodingCommands`・`revert`、Sources/nem-selftest/main.swift「C-x RET f cp932-dos」）

---

## 4. 起動の口（外からファイルを開く）

### 4.1 開く要求の形（必須）

外から届く「開く」はすべて次の 1 つの形に直してから処理する。

```
OpenRequest { path: 絶対パス, line: 整数か無し, column: 整数か無し }
```

処理（`open`）:
1. `path` がディレクトリなら Dired で開く。
2. そうでなければ `find-file` と同じ規則で開き（§3.4。無いファイルは新しいバッファ）、選んでいる窓に出す。
3. `line` があれば: 行は 1 始まり。`0` 以下は 1 行目、行数を超えれば最終行に丸める。桁は `column`（1 始まり、文字の数。省略で 1）で、行末を超えれば行末。その行を窓の中央に寄せる。
4. 誤り（読めない文字コードなど）はエコー領域に出して、残りの要求を続ける。

アプリの起動が終わる前に届いた要求は貯めておき、起動の最後（§1.3 の 7）にまとめて開く（**必須**）。
（根拠: Sources/NemCore/ExternalOpen.swift、Sources/nem/AppDelegate.swift `application(_:open:)`・`openPending`）

### 4.2 コマンド `nem`（起動用のコマンド）

```
nem [+行] ファイル [+行] ファイル ...
```

- `+N`（N は 10 進の整数）は**直後の 1 つのファイル**の行。次のファイルには引き継がない（Emacs と同じ）。
- 相対パスはコマンドを打ったディレクトリから絶対パスにする。
- **既に nem が起動していれば、その nem で開く**（新しいプロセスを作らない）。起動していなければ起動して開く。
- ファイルを 1 つも与えなければ、nem を起動する（または前に出す）だけ。
- **コマンドが nem を起動したときは、`*scratch*` のカレントディレクトリはコマンドを打ったディレクトリ**（必須。ファイルを与えた起動でも同じ。2026-12-01 に直した。以前は `~/` になった）。起動中の nem のバッファのディレクトリは変えない。
- 存在しないファイルでもよい（新しいバッファになる）。

**macOS の実装（固有）**: `nem` は zsh の小さなスクリプト（`scripts/nem-launcher.zsh` を install.sh が `@APP@` を置き換えて置く）。ファイルごとに `open -a <nem.app> "nemac://open?path=<符号化した絶対パス>[&line=N]" --args --cwd "$PWD"` を呼ぶ（ファイルが無ければ URL を省く）。`open` で起こしたアプリのカレントディレクトリは `/` になるので、打ったディレクトリを引数 `--cwd` で渡し、アプリは最初のバッファを作る前に当てる（`--args` は新しく起動するときだけ届く）。単一インスタンスは LaunchServices（`open -a`）が保証する。`open -a nem.app ファイル` を使わないのは、存在しないファイルを渡すと起動の前に止まるため。
- パスの符号化: 英数字と `. / ~ _ -` 以外の各バイトを `%XX`（大文字 16 進）にする（UTF-8 のバイト単位）。
- 絶対パスにするとき、zsh の `:A` 修飾でシンボリックリンクも解く（参考）。
- スクリプトは `-` で始まる引数を区別しない（パスとして渡る）。

**アプリ本体を直接引数付きで起動したとき**（`nem.app/Contents/MacOS/nem +3 x.txt` など）も同じ規則で読む。ただし `-` で始まる引数（`-NSxxx` のような OS のフラグ）は飛ばす。フラグの値（例 `-NSDocumentRevisionsDebugMode YES` の `YES`）は飛ばさずファイルとして開く（selftest がこの振る舞いを確かめている）。

**Windows の案（固有）**: platform.md §1 の案と同じ。`nem.exe [+行] ファイル ...` を同じ意味で受け、**`nem.exe` 自身が起動の口を兼ねる**（別の起動用コマンドは置かない）。起動中の nem を名前付きのミューテックスで見つけ、要求を外部操作の口か `WM_COPYDATA` で渡して自分は終わる。無ければ自分が起動する。渡し方を決めるのは W-23（platform.md §4）。
（根拠: scripts/nem-launcher.zsh、Sources/NemCore/ExternalOpen.swift `openRequests(fromArguments:cwd:)`、Sources/nem-selftest/main.swift「arguments with +line」）

### 4.3 URL スキーム `nemac://`

```
nemac://open?path=<パーセント符号化した絶対パス>&line=<行>&column=<桁>
```

| 部分 | 規則 |
|---|---|
| スキーム | `nemac`（大小を区別しない） |
| ホスト | `open` だけ（大小を区別しない）。**ほかのホストは捨てる**（例 `nemac://run?command=kill-buffer` は何もしない） |
| `path` | 必須。パーセント符号化を解いた結果が **`/` で始まる絶対パス** でなければ捨てる |
| `line` | 任意。10 進の整数。読めなければ無いものとして扱う |
| `column` | 任意。同上 |

- **URL で受けるのは「開く」だけ**。ほかのコマンドは走らせない（Web ページから呼ばれても安全なように）。これは**必須**。
- 例: `nemac://open?path=%2FUsers%2Fme%2F%E6%97%A5%E6%9C%AC%E8%AA%9E%20hoge.txt&line=12&column=5`
- `file://` の URL（Finder・`open` コマンド・ドロップ）も同じ口で受け、`path` だけの要求にする。
- macOS では Info.plist の `CFBundleURLTypes`（名前 `app.nem.mac.open`・スキーム `nemac`）で登録し、install.sh が `lsregister -f` で知らせる。文書の種類は `public.text`・`public.data`（役割 Editor・順位 Alternate）。
- **Windows の案（固有）**: スキーム名は同じ `nemac` を推す（同じリンクがどちらでも開く）。登録は `HKCU\Software\Classes\nemac`。`path` の絶対パスの判定を Windows では「ドライブ文字（`C:\`・`C:/`）か UNC（`\\server\share`）で始まる」にする。区切りの扱いは**未決 W-10**。
  （根拠: Sources/NemCore/ExternalOpen.swift `openRequest(from:)`、Resources/Info.plist、install.sh、Sources/nem-selftest/main.swift「parse nemac URL」「only open is accepted」「relative path rejected」）

### 4.4 AppleScript などの外部操作の口

- **AppleScript（sdef）は未実装**。ソース・リソースにスクリプト辞書も Apple Event の処理も無い（docs/os-integration.md では「⬜ 優先」）。
- 現在の外部操作の口は §4.2・§4.3（開くだけ）と、`nem.sock`（AD-3。コマンドを名前で呼ぶ。既定は読むだけ）の 2 つ。
- コアとプラグインの分離（CLAUDE.md）により、Siri・ショートカットなどのプラグインはこれらの口を呼ぶ薄いつなぎにとどめる。Windows での相当物（COM・URL・PowerShell からの操作など）は未決（W-20）。
  （根拠: Sources/NemCore/ExternalOpen.swift 冒頭の注記、docs/os-integration.md、Sources/ 全体の検索）

---

## 5. インストール

### 5.1 macOS: `install.sh`（固有）

```
./install.sh [-InstallDir <dir>] [-AppDir <dir>]
```

| 置くもの | 置き先の決め方 |
|---|---|
| `nem.app` | `-AppDir` ＞ 既定 `~/Applications` |
| `nem`（起動用のスクリプト。§4.2） | `-InstallDir` ＞ 環境変数 `AGENT_INSTALL_DIR` ＞ 既定 `~/.local/bin` |
| `nem-mcp`（標準入出力の MCP サーバー。AD-3） | 同上 |

手順（止まった場所が分かるよう `[n/5]` を出す）:
1. `[1/5] toolchain`: `swift` が無ければ `FATAL` で終了（`xcode-select --install` を促す）。
2. `[2/5]` 稼働中の nem（旧 ne）を確かめる。**起動中なら止めずに** `FATAL` で終了（利用者が作業中かもしれない）。
3. `[3/5] selftest`: `swift run -c release nem-selftest`。失敗なら `FATAL`。
4. `[4/5] build nem.app`（`scripts/build-app.sh release`）。
5. `[5/5] install`: nem.app を消してから写し、`lsregister -f` で URL スキームを登録。`nem` を置いて実行可能にする。`nem-mcp` は**上書きせず、消してから置く**（署名つきの実行ファイルを同じ場所へ上書きすると macOS が起動時に止める〈終了コード 137〉ため）。
- 旧い名前で入れたもの（`ne.app`〈バンドル ID `app.ne.mac` を確かめてから〉・`ne`〈中に `nemac://` を含むものだけ〉・`ne-mcp`〈MCP の挨拶に名前 `ne` で答えるか、答えないもの〉）を片付ける。
- 最後に `OK:` の行と、Claude Code への登録の例（`claude mcp add nem -- <dir>/nem-mcp`）を出す。置き先が PATH に無ければ `WARN`。
- 必須の手順（toolchain・稼働中の確認・selftest・nem.app のビルド・nem-mcp のビルドと配置）が失敗したら 0 以外で終わる（`set -euo pipefail`）。
  （根拠: install.sh）

### 5.2 Windows: `install.bat`（案・固有）

CLAUDE.md の全プロジェクト共通の規則（install.bat の作法・exe の置き場所の決定順）に従う案:

| 置くもの | 置き先の決め方 |
|---|---|
| `nem.exe`（本体） | 置き場所は未決 W-23（`%LOCALAPPDATA%\Programs\nem` などを推す） |
| 起動用の `nem`（`nem.exe` 自身が兼ねるなら不要。§4.2） | 1) `-InstallDir <パス>` 2) 環境変数 `AGENT_INSTALL_DIR` 3) 既定 `%USERPROFILE%\.local\bin` |
| `nem-mcp.exe` | 同上 |

- リポジトリの根に `install.bat` を置く。先頭で `cd /d "%~dp0"`。手順を `[n/N]` で出す。必須の手順の失敗は `exit /b 1`。
- 稼働中の `nem.exe` があれば**止めずに**失敗で終える。
- selftest を通してからビルドし、置く。実行ファイルは上書きでなく消してから置く（macOS と同じ考え。Windows では使用中のファイルを置き換えられないこともある）。
- URL スキーム `nemac` を `HKCU\Software\Classes\nemac` に登録する。
- バッチは ASCII・CRLF（`.gitattributes` で `*.bat text eol=crlf`）。
- `C:\bin` のようなマシン固有の置き先を既定に焼き込まない（`AGENT_INSTALL_DIR` で各自が与える）。
  （根拠: install.sh の対応、CLAUDE.md「exe のインストール先」「環境は install.bat で作る」）

---

## 気になる点（ソースで見つけたもの。仕様にはしていない）

1. （2026-11-29 に直した）grep-command が絶対パスで保存されえた → `grep.js` は既定値を変えるだけになり、custom.json に書かれない（§1.4）。`~/.cargo/bin/rg` の候補は `nem.fileExists` が `~` を展開して確かめ、値には `~` のまま入る（シェルが展開するので動く。Windows のシェルでは未決 W-11）。
2. **docs/os-integration.md が古い**: URL スキームを「`ne://open?path=...&line=` ⬜ 優先」としているが、実装は `nemac://` で済んでいる。AppleScript の行の `nem.app/Contents/MacOS/ne`・`ne.sdef` も旧い名前。
3. （2026-11-29 に直した）`describe-coding-system` の `name` を `set-buffer-file-coding-system` が受けず、BOM を付ける手段も無かった → `coding` が name をそのまま受け、`utf-8-with-signature` で BOM を付ける（§3.6）。
4. `revert-buffer-with-coding-system` の対話は `-dos`／`-unix` を受け付けるが、`eol` を捨てる（改行は読み直しで判定し直す）。
5. （2026-11-29 に直した）`revert-buffer` がいまの文字コードで読み直し、判定し直さなかった → Emacs と同じく、指定して読んだ文字コードだけを覚え、ほかは判定し直す（§3.6）。
7. （2026-11-29 に直した。66fbd44）install.sh の nem-mcp の手順が `&&` の連なりで失敗を見逃した → 手順を分け、`set -e` が効く。
8. （2026-11-30 に直した）`revert-buffer` が `set-buffer-file-coding-system` で指定した保存の文字コードを判定した値で上書きした → 保存の側の明示を読む側とは別に持ち、読み直しても保つ（§3.6）。
6. アプリ本体を直接起動したとき、`-NSxxx YES` のようなフラグの値がファイルとして開かれる（selftest が意図として確かめている）。
