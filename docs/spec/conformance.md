# 揃っていることの確かめ方（適合）

nem.mac と nem.win が仕様を揃えているかは、目で比べず**機械で確かめる**。2 つの段がある。

| 段 | 確かめること | 道具 | 規範 |
|---|---|---|---|
| 1. 登録簿の突き合わせ | 名前と形: コマンド・引数・設定項目・モード・キー・顔・外から呼べる集合 | `registry.json` ＋ `scripts/spec-diff.py` | **必須** |
| 2. 振る舞いの台本 | 振る舞い: 位置の単位・kill と yank・取り消し・前置引数・引数の検査・検索と置換・部分編集・文字コードと改行・バッファ名・窓・設定とモード・マクロ・レジスタ | `docs/spec/conformance/*.json` ＋ 各版の台本の実行器 | **必須** |

どちらも、nem.mac の側がいつも基準を通っている状態に保つ。

- `swift run nem-spec` で registry.json を作り直したときは、差分がないことを確かめる。
- `swift run nem-spec --conformance` は「全件合格」になっていること。

nem.win は CI でこの 2 つを回す。

## 1. 登録簿の突き合わせ

### registry.json の形（`format: "nem-registry/1"`）

```jsonc
{
  "format": "nem-registry/1",
  "implementation": "nem.mac",            // nem.win は "nem.win"
  "commands": [{
    "name": "buffer-lines",
    "doc": "…", "returns": "…",           // 文言は比べない
    "params": [{"name": "start", "type": "integer", "doc": "…", "required": false, "default": 1}],
    "implemented": true,                   // false なら「未実装: 名前」と答える骨格
    "recordable": false,                   // キーボードマクロに記録するか
    "interactive": true,                   // 対話で引数を集めるか（参考）
    "remote": "read",                      // read: 既定で外から呼べる / write: remote-allow-write のとき / never
    "keys": ["C-x C-f", "q (special-mode)"] // 参考（キーの比較は keymaps で行う）
  }],
  "options":    [{"name", "type", "default", "doc", "scope": "global|buffer", "group"}],
  "majorModes": [{"name", "parent", "lighter", "doc", "readOnly", "indent", "syntax", "preview",
                  "electricChars", "optionDefaults", "filePatterns", "keymap": [{"key", "command"}]}],
  "minorModes": [{"name", "lighter", "doc", "global", "derived", "keymap"}],
  "keymaps":    {"global": [{"key", "command"}], "minibuffer": [...], "terminal": [...]},
  "faces":      [{"name", "style": {"fg": {"indexed": 2} | {"named": "link"} | "#rrggbb", "bg", "bold", "italic", "underline", "strike", "dim", "inverse"}}],
  "hooks":      ["after-change-major-mode-hook", "after-save-hook", "find-file-hook", "<mode>-hook", ...],
  "remote":     {"read": [...], "never": [...]}
}
```

- 型の名前は `integer`・`string`・`boolean`・`array`・`object`・`any`。JSON Schema の名前と同じにしてある。
- **nem.win は同じ形の registry.json を出す道具を持つ**（必須）。
  - 出し方（実行ファイルのオプション・テスト用の実行器など）は固有。
  - 中身は、nem.win を画面なしで組み立て、同梱の JS を読み込んだ後の登録簿にする。
  - 利用者の `~/.nem/init.js` は読み込まない。

### 比べ方

```sh
python3 scripts/spec-diff.py docs/spec/generated/registry.json <nem.win が出した registry.json> --allow allow-win.json
```

**MUST**（食い違うと終了コード 1）になるもの:

- コマンドの欠け
- 引数の名前・型・必須・既定値の違い
- `recordable`・`remote` の違い
- 設定項目の型・既定値・範囲の違い
- メジャーモードの親・ファイル名の規則の違い
- キー割り当ての違い
- 顔の欠け
- 外から呼べる集合の違い

**info**（報告するだけ）になるもの:

- 比べる側にだけあるもの（拡張は許す）
- 比べる側で未実装のもの

基準の側で未実装のものは比べない。説明文・表示名・戻り値の説明の言い回しは比べない。

### 意図して違えるもの（allow）

OS 固有のものだけを、理由を添えて allow に書く。

```json
{
  "commands": ["siri"],
  "options":  ["grep-command"],
  "keys":     [],
  "modes":    [],
  "_why": {
    "siri": "端末内の AI は Apple Intelligence。Windows は未決 W-7（platform.md）",
    "grep-command": "既定値が OS で違う（未決 W-5）"
  }
}
```

allow は「未実装で困っている」逃げ道にしない。未実装のものは `implemented: false` で登録する。そうすれば info に出るので、そのまま進捗の一覧になる。

## 2. 振る舞いの台本

### 台本の形

`docs/spec/conformance/NN-名前.json`。1 本ごとに、新しいエディタで始める。

```json
{
  "name": "08-partial-edit",
  "doc": "部分編集: buffer-lines・search-lines・replace-text・apply-patch",
  "setup": {"files": {"a.txt": "text", "sjis.txt": "base64:k/qWew0K"}},
  "steps": [
    {"type": "日本語"},
    {"keys": "C-a C-k"},
    {"call": "buffer-lines", "args": {"start": 2, "count": 2}, "expect": "*scratch*: 2-3 行目 / 全 6 行\n2| two\n3| three\n"},
    {"call": "replace-text", "args": {"old": "o", "new": "0"}, "error": true},
    {"readFile": "a.txt", "expect": "<中身の base64>"}
  ]
}
```

### 実行器が守ること（必須）

1. **始まりの状態**
   - 台本ごとに、新しいエディタを組み立てる。
   - 同梱の JS を読み込み、AI のコマンドも登録する。利用者の `~/.nem` は読まない。
   - 空の一時ディレクトリを作り、`setup.files` を置いてから `cd` でそこへ移る。
   - いまのバッファは `*scratch*` で、中身を空、point を 0 にしておく。
2. **`setup.files`**: 値が `base64:` で始まれば、残りをバイト列として書く。ほかは UTF-8 の文字列として書く。サブディレクトリも作る。
3. **段の種類**
   - `{"type": s}`: IME などで確定した文字列の入力（nem.mac の `insertText`）。前置キーの途中なら、1 文字はキーとして扱う。
   - `{"keys": "C-x C-f"}`: キー列を 1 つずつ流す（`feedKeys`）。キーの書き方は keys.md。
   - `{"call": name, "args": {...}}`: 構造化して呼ぶ（`call`。対話しない）。
   - `{"readFile": path}`: 一時ディレクトリからの相対パスのファイルを読み、中身を base64 にして `expect` と比べる。
4. **判定**
   - `"error": true` のとき: 誤りになれば合格。誤りの文言は比べない。
   - `"expect"` のとき: 戻り値を JSON の値として比べる。オブジェクトのキーの順は問わない。数は整数として比べる。
   - どちらも無いとき: 誤りにならなければ合格。
5. **`{tmp}` の置き換え**
   - 戻り値の文字列の中の一時ディレクトリのパスは `{tmp}` に置き換えてから比べる。
   - `args` の中の `{tmp}` は、一時ディレクトリのパスに置き換えてから渡す。
   - Windows では、パスの区切りを `/` にそろえてから置き換える（未決: パスの比較の正規化。nem.win の実装の最初に決める）。
6. **報告**: 落ちた段を `FAIL <台本> #<段の番号>: …` の形で出す。1 本でも落ちれば終了コード 1。

nem.mac の実行器は `swift run nem-spec --conformance [ディレクトリ]` である（`Sources/nem-spec/Conformance.swift`）。

### 台本の足し方

- 台本の `expect` は手で書かない。次の手順で作る。
  1. 段だけを書き、`expect` を `null` にしておく。
  2. `swift run nem-spec --conformance --record` で nem.mac の結果を書き込む。
  3. 書き込まれた結果を**目で確かめてから**コミットする。
- 結果がおかしければ、それは nem.mac のバグである。台本を合わせずに nem.mac を直す。
  - 例: 修飾の無い `SPC` で空白が入らなかった不具合は、この方法で見つかった（2026-11-29）。
- 未実装のコマンドは `"error": true` で書き、台本の `doc` にそう添える。実装したら記録し直す。
- 文言（メッセージ・`buffer-lines` の見出しなど）も `expect` に入る。文言は日本語のまま揃える（推奨より強く、台本に入ったものは必須とする）。
  - 理由: AI のツールの戻り値は、エージェントにとっての画面であり、両版で同じに見えるべきだから。

### いまの台本（16 本）

| 台本 | 確かめること |
|---|---|
| 01-position-units | 位置は 0 始まりの書記素（grapheme）単位、行は 1 始まり、範囲外の goto-char は端に寄せる |
| 02-motion-and-kill | C-p C-e・C-a C-k（行の中身 → 改行）・C-y・kill の結合 |
| 03-undo | 連続する文字入力は 1 つの取り消し単位、insert は別の単位、SPC は空白 |
| 04-prefix-arg | C-u 3・C-u（4）・C-u C-u（16）、端を越える移動は誤り |
| 05-mark-region | C-SPC・M-w で領域が解ける・set-mark・C-w |
| 06-args-validation | 型違い・必須の欠け・知らない引数・知らないコマンドは誤り、null は省略と同じ、call-command は入れ子にできない |
| 07-search-replace | search-forward の count・re-search-backward・見つからなければ誤りで point は動かない・query-replace の answers・ICU の後方参照 `$1` |
| 08-partial-edit | buffer-lines・search-lines の書式、replace-text は 1 か所に限る（all で全部）、apply-patch の照合 |
| 09-files-coding | CRLF・CP932・BOM 付き UTF-8 の判定と保存、無いファイルを開く、set-buffer-file-coding-system |
| 10-buffers-windows | 同じ名前のファイルは `<2>`、相対パスはいまのバッファのディレクトリから、窓の分割と選択、kill-buffer |
| 11-options-modes | 設定項目の型の検査・ファイル名からのモード・モードの既定値・マイナーモードの arg・読み取り専用 |
| 12-macros | マクロは `{name, args}` の列、既定値の引数は省く、count で繰り返す、名前付け |
| 13-registers-misc | レジスタ（位置・文字列）・forward-word・未実装のコマンドは誤り |
| 14-remote-surface | where-is・apropos-command・completing-read-candidates の形 |
| 15-patch-dashes | apply-patch: 塊の中の `--- x`・`+++ x` は中身・塊の間のファイルの見出しは飛ばす・ずれは元の行で数える（2026-11-29） |
| 16-coding-names | describe-coding-system の name を set-buffer-file-coding-system が受ける・BOM 付き・revert-buffer は指定した文字コードを覚え、ほかは判定し直す（2026-11-29） |

### これから足す台本（未着手）

- 端末: terminal-screen の形、制御列の解釈。PTY を使わずに、エミュレータに列を食わせる段 `{"terminal-feed": "..."}` を足す。
- 色付け: 顔の割り当てを読むコマンドが要る（未実装）。
- Dired・compile・grep: 一時ディレクトリのファイルを使う。外のコマンドに頼るものは OS 固有になるので、出力の解析だけを台本にする。
- JS: `eval-expression` と `load-file` で拡張を読み込み、`nem.*` の API の振る舞いを確かめる。
- ミニバッファの補完・履歴: 対話の経路（`keys`）で流す。

## 3. 画面の確かめ（参考）

画面は OS で描き方が違うので、台本では比べない。各版で撮影の台本を持ち、AI が自分で撮って確かめる。

- nem.mac: `scripts/snapshot.sh <台本.js> <出力.png>`。`NEM_SCRIPT` の JS を流して PNG に書き出す。
- nem.win: 同じ考えで作る（固有）。
- 撮影の台本の JS（`Tests/ui/*.js`）は `nem.*` の API で書いてある。そのため、同じものを nem.win でも流せることを目標にする。
