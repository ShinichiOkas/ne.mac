# 外部操作の口と MCP（AD-3）

この章は、起動中の nem を外のプログラム（MCP クライアント・スクリプト）から操作する口を定める。
二つの部品からなる。

- **nem 本体のソケット**（以下「ソケット」）: nem が待ち受け、1 行 1 JSON でコマンドを受ける。
- **nem-mcp**: 標準入出力で MCP を話す小さな実行ファイル。MCP クライアント（Claude Code など）が起動し、nem-mcp がソケットへ取り次ぐ。

```
Claude Code ──(stdio・JSON-RPC)── nem-mcp ──(~/.nem/nem.sock・1 行 1 JSON)── nem.app
```

規範の強さ: **必須**（揃えないと互換が壊れる）／**推奨**／**固有**（OS ごとに違ってよい）。

---

## 1. 位置づけ — AD-6 の三つの道

（根拠: docs/architecture.md AD-3・AD-6）

nem で AI を使う道は三つあり、この章は ② を受け持つ。

| 道 | 中身 | 位置づけ |
|---|---|---|
| ① `M-x ai` | nem が LLM を直接呼び、コマンドをツールにする（ai.md） | 汎用・手軽。本格的なコーディングエージェントには育てない |
| ② 外のエージェント ＋ nem の MCP | Claude Code などが nem-mcp を通して起動中の nem を操作する | **本格的な作業はこちら**。nem は利用者が見ている編集の場 |
| ③ 端末の中の CLI エージェント | バッファの中の端末で claude などを動かす（AD-4） | いつものエージェントを nem の中で |

- **必須**: nem は MCP の**サーバー**側になる（ツールを出す）。クライアントは nem の外に置く。
- **必須**: MCP のツールは nem のコマンドそのもの（AD-1・AD-2）。ツール専用の別の API を作らない。ツールの宣言はコマンドの宣言（`schema`）から機械的に作る（§3.2）。
- 参考: nem は常駐する側なので、stdio しか話せないクライアントのために、つなぐだけの中継（nem-mcp）を別の実行ファイルとして置く。

---

## 2. ソケット（nem 本体）

（根拠: Sources/NemCore/RemoteServer.swift、Sources/nem/AppDelegate.swift）

### 2.1 場所・権限・開く条件

| 項目 | 値 | 強さ |
|---|---|---|
| 既定の場所 | `~/.nem/nem.sock` | 必須（Windows は §6） |
| 場所の上書き | 環境変数 `NEM_SOCKET`（nem 本体・nem-mcp の両方が読む） | 必須 |
| 種類 | Unix ドメインソケット（`AF_UNIX`, `SOCK_STREAM`） | 固有（Windows は §6） |
| ソケットの権限 | `0600`（本人だけ読み書き） | 必須（意味として: 本人以外はつなげない） |
| 親ディレクトリ | 無ければ `0700` で作る | 必須（意味として） |
| listen の backlog | 8 | 参考 |

開く・閉じる手順:

1. 親ディレクトリを作る（`0700`）。
2. **既にあるソケットに、つないでみる。** 応答があれば、別の nem が生きて受けている。この場合は奪わずに誤り「ほかの nem が <path> で受けています」とする（**必須**）。応答が無ければ前回の残骸なので消す（`unlink`）。
3. `socket` → `bind` → `chmod 0600` → `listen`。
4. パスが `sockaddr_un.sun_path` に入らないとき（macOS では 104 バイト未満でないとき）は誤り「ソケットのパスが長すぎます: <path>」。
5. 開けないときは nem は起動を続け、エコー領域に「外からの口を開けません: <理由>」と出す（**推奨**: 起動は止めない。文言は必須〈commands.md §0〉）。
6. 終了時（`stop`）: 全クライアントを閉じ、ソケットのファイルを消す。

開く条件（起動時に 1 回だけ判定）:

- `NEM_SOCKET` が与えられていれば、**`remote-enabled` に関係なく**その場所で開く。
- 与えられていなければ、設定項目 `remote-enabled` が `t`（既定 `t`）のときだけ `~/.nem/nem.sock` で開く。
- 撮影（スナップショット）モードでは、`NEM_SOCKET` を与えたときだけ開く。
- 読み込み順: 既定値 → `~/.nem/custom.json` → 同梱モード（JS）→ `~/.nem/init.js` → **ソケットを開く**。したがって `init.js` で `remote-enabled` を `nil` にすれば開かない。
- **必須**: `remote-enabled` を後から変えても、開いている・閉じている状態は変わらない（doc: 「変えたら nem を起動し直す」）。

### 2.2 枠（フレーミング）

- **必須**: 1 行 1 JSON オブジェクト。区切りは LF（`0x0A`）。要求・応答とも UTF-8。
- **必須**: 一つの接続で複数の要求を順に送ってよい。各行に 1 つの応答行を返す。
- **必須**: 応答の順序は要求の順と同じとは限らない（`sleep-for` は後から返る。§2.5）。クライアントは `id` で対応づける。
- **必須**: 複数のクライアントが同時につないでよい。各接続は独立。処理はすべて nem の主スレッド（UI スレッド）で 1 件ずつ行う（コマンドの実行は直列）。
- 行の長さ: 上限は設けていない（受けた分を溜め、LF が来るまで待つ。読み込みは 64 KiB ずつ）。応答も 1 行で、長さの上限は無い。**推奨**: nem.win も上限を設けない。設けるなら 16 MiB 以上にし、超えたら `{"ok":false,"error":...}` を返して接続を切る（未決 W-20）。
- 相手が閉じた（read が 0 以下）ら、その接続を片付ける。

### 2.3 要求と応答

要求は 2 種類。

**コマンドを呼ぶ**

```json
→ {"id": 1, "command": "buffer-lines", "args": {"start": 1, "count": 20}}
← {"id": 1, "ok": true, "result": "1| first line\n2| ..."}
```

**呼べるコマンドの宣言を得る**

```json
→ {"id": 2, "method": "tools"}
← {"id": 2, "ok": true, "write": false, "result": [
     {"name": "buffer-info", "description": "…\n戻り値: …",
      "input_schema": {"type": "object", "properties": {…}, "required": […]}},
     …
   ]}
```

規則（すべて**必須**）:

- `id` は任意の JSON 値。そのまま応答に写す。無ければ応答の `id` は `null`。
- `method: "tools"` があれば、`command` より優先してツールの一覧を返す。
  - `result` は、**今この時点で外から呼べる**（§2.4 の `allowed`）コマンドの宣言を**名前の昇順**に並べた配列。
  - `write` は `remote-allow-write` の今の値（真偽）。
- 宣言の形はコマンド登録簿の `schema`（commands.md 参照）と同じ:
  - `name`: コマンド名
  - `description`: コマンドの doc。戻り値の説明があれば `"\n戻り値: " + returns` を足す
  - `input_schema`: `{"type":"object","properties":{引数名: {"description", "type"?, "default"?}}, "required":[既定値の無い引数]}`
    - `type` は `integer`・`string`・`boolean`・`array`・`object`。型が `any` の引数は `type` を出さない。
    - `default` は既定値が `null` 以外のときだけ出す。既定値が `null` の引数は省略可能（`required` に入らない）。
- `args` はオブジェクト。省略・`null` は `{}`。
- 応答は成功なら `{"id", "ok": true, "result": <戻り値>}`、失敗なら `{"id", "ok": false, "error": "<文>"}`。戻り値が無いコマンドの `result` は `null`。
- コマンドの実行は**非対話**（`Editor.call`: ミニバッファで尋ねない。前置引数は使わない）。引数の検査は登録簿と同じ（知らない引数・型違い・必須の欠けは誤り）。
- 実行の後、画面を描き直す。
- 数は整数だけを受ける。整数の `1.0` は整数 1 として受ける。`args` がオブジェクトでない、または整数でない数（例 `1.5`）を含むときは、誤り「<name>: args が読めません（オブジェクトで、数は整数だけ）」を返す（**必須**。黙って `{}` にしない）。
- `call-command` を呼ばれたときは、中の `name` のコマンドにも同じ許可（§2.4）を当てる。許されないものは誤り「<name> は外からは呼べません」（**必須**。`call-command` で包んで never のコマンドを通さない）。

誤りの文（**必須**: 文言を揃える〈commands.md §0。エージェントが読んで直す面〉。ただしクライアントは `ok` で判定し、処理の分岐を文言に依存させないこと。台本 17 が応答を丸ごと比べる）:

| 場合 | error |
|---|---|
| 行が JSON オブジェクトでない | `JSON が読めません`（`id` は付かない） |
| `command` も `method:"tools"` も無い | `command が要ります` |
| 登録簿に無い | `<name> は定義されていません` |
| 許されていない | `<name> は外からは呼べません（読むだけのコマンドに限っています。書き換えを許すなら nem で M-x set-option remote-allow-write t）` |
| コマンドが投げた | そのコマンドの誤りの文（例 `未実装: foo`、`buffer-lines: 引数 start は integer です（"a"）`） |

### 2.4 許可の仕組み

（根拠: Sources/NemCore/RemoteServer.swift `allowed`・`readCommands`・`neverCommands`）

あるコマンド `name` を外から呼べるのは、次の**すべて**を満たすとき（**必須**）:

1. 登録簿にある。
2. 実装済み（`defineUnimplemented` で「未実装」の口だけのものは不可。一覧にも出ない）。
3. `neverCommands` に入っていない。
4. `readCommands` に入っている、**または** 設定 `remote-allow-write` が `t`。

**readCommands**（既定で外から呼べる・読むだけ。**必須**: この 26 個の名前を揃える。`buffer-string` は 2026-11-29 に足した）:

```
buffer-list buffer-info buffer-lines search-lines buffer-substring buffer-name point region
window-list frame-list current-message mode-info describe-command get-option list-options
project-info dired-list kbd-macro-contents ai-status pwd terminal-screen minibuffer-history
completing-read-candidates describe-coding-system sleep-for buffer-string
```

**neverCommands**（書き換えを許しても外からは呼ばせない。**必須**）:

```
save-buffers-kill-terminal   （終了）
llm-set-api-key              （秘密）
ui-key-event ui-mouse-event  （検証用の事象の合成。nem.app が撮影・検証のために登録するもの）
```

registry.json の `remote.never` には、このうち**登録されたコマンドだけ**を出す（`ui-key-event`・`ui-mouse-event` は nem.app の表示側が登録するので、画面なしで作る登録簿には出ない）。

設定項目（**必須**。options.md にも載る）:

| 名前 | 型 | 既定 | 意味 |
|---|---|---|---|
| `remote-allow-write` | boolean | `nil` | `t` なら readCommands 以外（書き換えるコマンド）も外から呼べる。**呼ぶたびに判定**するので、変えるとすぐ効く |
| `remote-enabled` | boolean | `t` | 起動時にソケットを開くか。起動し直すまで効かない |

例: 書き換えを許す

```
M-x set-option RET remote-allow-write RET t RET
```

- 参考（AD-3 のメモ）: 「書き込み系を外から呼ばせるときの承認は nem の画面で尋ねる」案はあるが、**未実装**（今は `remote-allow-write` の一括の切り替えだけ）。

### 2.5 非同期のコマンド — sleep-for

（根拠: Sources/NemCore/RemoteServer.swift `read`、Sources/NemCore/PartialEdit.swift）

`sleep-for {seconds}` は「タイマーやアニメーションが進むのを待ってから確かめる」ためのコマンド。ソケット経由では特別に扱う（**必須**）:

- 行を読んだ時点で `command == "sleep-for"` なら、`allowed` の判定や登録簿の実行を通さず、**nem の主スレッドを止めずに** `seconds` 秒後に `{"id", "ok": true, "result": null}` を返す。待つあいだも他の接続の要求・タイマー・描画は進む。
- `seconds` は整数。`0〜10` に丸める。省略・整数でない値は `1`。
- このため同じ接続で `sleep-for` の後に送った要求の応答が、`sleep-for` の応答より先に返ることがある（§2.2）。

```json
→ {"id": 7, "command": "sleep-for", "args": {"seconds": 3}}
→ {"id": 8, "command": "current-message"}
← {"id": 8, "ok": true, "result": "…"}
← {"id": 7, "ok": true, "result": null}        （3 秒後）
```

- 参考: 登録簿の `sleep-for` 本体（キー・M-x・JS から呼ぶとき）は、主ループを回しながら待つ同期の実装。ソケットと `M-x ai` だけが非同期に扱う。

---

## 3. nem-mcp（標準入出力の MCP サーバー）

（根拠: Sources/nem-mcp/main.swift）

### 3.1 手順の枠

- **必須**: 標準入力から JSON-RPC 2.0 のメッセージを 1 行 1 つ読み、標準出力に 1 行 1 つ書く（MCP の stdio トランスポート）。
- **必須**: `id` の無いメッセージ（通知。`notifications/initialized` など）には答えない。JSON として読めない行は飛ばす。
- 標準入力が閉じたら終わる。
- **必須**: 対応するメソッドは `initialize`・`ping`・`tools/list`・`tools/call` の 4 つ。それ以外は

```json
{"jsonrpc":"2.0","id":<id>,"error":{"code":-32601,"message":"Method not found: <method>"}}
```

- 状態を持たない（ツール名の対応表を除く。§3.4）。ソケットへは **要求ごとに新しく接続**し、1 件送って 1 件受けて閉じる。ソケットへ送る `id` は常に `1`。

### 3.2 initialize

要求の `params.protocolVersion` をそのまま返す（無ければ `"2025-06-18"`）。**必須**: 版の交渉はしない（クライアントの版をそのまま受ける）。

```json
← {"jsonrpc":"2.0","id":1,"result":{
    "protocolVersion":"2025-06-18",
    "capabilities":{"tools":{"listChanged":false}},
    "serverInfo":{"name":"nem","version":"0.1.0"},
    "instructions":"These tools are the commands of \"nem\", an Emacs-like editor the user has open on macOS. They act on the user's live editor state (buffers, windows). Read large buffers partially with buffer-lines {start, count, buffer} and search-lines {regexp, buffer}; buffer-list shows open buffers. Write commands appear only when the user allowed them (M-x set-option remote-allow-write t in nem)."}}
```

- **必須**: `serverInfo.name` は `"nem"`（`install.sh` は旧版の見分けにこの名前を使う。旧名は `"ne"`）。
- **推奨**: `instructions` は上の英文と同じ。nem.win では `on macOS` を `on Windows` に変える（**固有**）。
- `capabilities.tools.listChanged` は `false`（§3.6）。resources・prompts は出さない。

`ping` には `{"jsonrpc":"2.0","id":<id>,"result":{}}`。

### 3.3 tools/list

1. ソケットに `{"id":1,"method":"tools"}` を送る。
2. 返った `result` の各宣言を MCP のツールに写す:

| ソケットの宣言 | MCP のツール |
|---|---|
| `name` | `name`（§3.4 で変換） |
| `description` | `description`（無ければ `""`） |
| `input_schema` | `inputSchema`（無ければ `{"type":"object"}`） |

3. `{"tools":[…]}` を返す。ページ分け（`cursor`）はしない。

ソケットにつなげないときは JSON-RPC の誤りで返す（**必須**）:

```json
{"jsonrpc":"2.0","id":2,"error":{"code":-32000,"message":"nem が起動していないか、外からの口が閉じています（/Users/you/.nem/nem.sock）"}}
```

### 3.4 ツール名の変換

MCP（とその先の LLM の API）のツール名は `[A-Za-z0-9_-]{1,64}` に限られるので、コマンド名を変換する（**必須**: 同じ規則にする）。

1文字ずつ:

- `+` → `plus`
- ASCII の英字・数字・`_`・`-` → そのまま
- それ以外（`.`・`/`・`*`・空白・非 ASCII など）→ `_`

最後に先頭 64 文字で切る。

例: `c++-mode` → `cplusplus-mode`、`buffer-lines` → `buffer-lines`

逆変換（**必須**）:

- `tools/list` のたびに「MCP の名前 → コマンド名」の表を作り直す（前の表は捨てる）。
- `tools/call` では、表にあればコマンド名に戻し、無ければ受けた名前をそのまま使う。
- 変換後の名前がぶつかった場合は、後から来た方が表を上書きする（区別の規則は無い。未決 W-20）。

### 3.5 tools/call

1. `params.name` を逆変換し、`params.arguments`（無ければ `{}`）とともにソケットへ `{"id":1,"command":<名前>,"args":<arguments>}` を送る。
2. 応答を MCP の結果に写す。**必須**: 誤りも JSON-RPC の `error` ではなく `isError: true` の結果で返す（LLM に見せるため）。

```json
← {"jsonrpc":"2.0","id":5,"result":{"content":[{"type":"text","text":"<本文>"}],"isError":false}}
```

本文（`text`）の作り方（**必須**）:

| ソケットの応答 | text | isError |
|---|---|---|
| `ok: true`, `result` が文字列 | その文字列 | false |
| `ok: true`, `result` が `null`（または無い） | `ok` | false |
| `ok: true`, `result` が配列・オブジェクト | キーを整列した JSON（`/` はエスケープしない） | false |
| `ok: true`, `result` が数・真偽 | その文字表現（数は 10 進、真偽は `true`・`false`。**必須**） | false |
| `ok: false` | `error` の文（無ければ `失敗しました`） | true |
| ソケットにつなげない | `nem が起動していないか、外からの口が閉じています（<path>）` | true |
| 応答が来ない・読めない | `nem から応答がありません` | true |

- 受信の待ち時間は 60 秒（`SO_RCVTIMEO`）。過ぎたら「応答がありません」。**推奨**: 揃える。`sleep-for` の上限 10 秒より長いこと。
- 構造化した出力（`structuredContent`）は出さない。

### 3.6 書き換えを許したときにツールの一覧が変わる扱い

- `remote-allow-write` を `t` にすると、ソケットの `method:"tools"` が返す一覧が増える（`nil` にすれば減る）。
- nem-mcp は `listChanged: false` を宣言し、`notifications/tools/list_changed` を送らない。クライアントが一覧を取り直す（Claude Code ならセッションを始め直す・MCP をつなぎ直す）までは古い一覧のまま。
- 古い一覧に載っていても、呼んだ時点で許されていなければソケットが拒み、`isError: true` で「外からは呼べません…」が返る。逆に、新しく許されたコマンドは一覧に無くても、名前を直接指定すれば呼べる（逆変換の表に無ければ名前をそのまま使うため）。
- **必須**: 許可の判定はソケット側（nem 本体）で呼ぶたびに行う。nem-mcp は判定しない。
- 未決（W-20）: `listChanged: true` にして変化を通知するか。

### 3.7 nem が起動していないとき

- nem-mcp 自体は起動し、`initialize`・`ping` には普通に答える（ソケットにつながなくても答えられるため）。
- `tools/list` は JSON-RPC の誤り（`-32000`）、`tools/call` は `isError: true`。文はどちらも「nem が起動していないか、外からの口が閉じています（<path>）」。
- nem を後から起動すれば、次の要求から使える（要求ごとに接続し直すため）。

---

## 4. Claude Code への登録

（根拠: install.sh）

`install.sh` が nem-mcp を `-InstallDir` ＞ `$AGENT_INSTALL_DIR` ＞ `~/.local/bin` に置く。

```sh
claude mcp add nem -- ~/.local/bin/nem-mcp
```

- **推奨**: MCP のサーバー名は `nem`（クライアントから見たツールは `mcp__nem__buffer-lines` などになる）。
- 置き方（参考・macOS）: 実行ファイルは上書きせず、消してから置く（署名つきの実行ファイルを `cp` で上書きすると macOS が起動時に止める。終了コード 137 の実例）。
- 旧名 `ne-mcp` の片付け: `initialize` を送り、`"name":"ne"` が返るか、答えないときだけ消す。登録も `claude mcp remove ne; claude mcp add nem -- …` で替える。
- ソケットの場所を変えて使う（検証など）:

```sh
claude mcp add nem-test -e NEM_SOCKET=/tmp/nem-test.sock -- ~/.local/bin/nem-mcp
```

---

## 5. 例: 素のソケットで試す

```sh
# 読むだけ
printf '%s\n' '{"id":1,"command":"buffer-list"}' | nc -U ~/.nem/nem.sock
# 一覧
printf '%s\n' '{"id":2,"method":"tools"}' | nc -U ~/.nem/nem.sock
# nem-mcp を直接
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
              '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"pwd","arguments":{}}}' | nem-mcp
```

---

## 6. Windows（nem.win）での対応案（固有）

### 6.1 選べる口

| 案 | 中身 | 長所 | 短所 |
|---|---|---|---|
| A. AF_UNIX ソケット | Windows 10 1803 以降の `AF_UNIX`（`SOCK_STREAM`）。`%USERPROFILE%\.nem\nem.sock` | 手順・場所の考え方・`NEM_SOCKET` の意味が mac と完全に同じ。nem-mcp の作りもほぼ同じ。ファイルとして見えるので「開いているか」が分かりやすい | `chmod` が効かない（ACL で守る）。`sun_path` は 108 バイトまで。1803 より前・一部の言語処理系の標準ライブラリでは使いにくい |
| B. 名前付きパイプ | `\\.\pipe\nem-<user>` | Windows で最も素直な口。ACL をパイプの作成時に付けられる。残骸のファイルが残らない | 場所の考え方が mac と違う（ファイルではない）。別のユーザーが同じ名前を先に作る乗っ取り（squatting）を防ぐ手当てが要る（`FILE_FLAG_FIRST_PIPE_INSTANCE`・所有者の確認） |

### 6.2 推奨: A（AF_UNIX）を既定にする

理由:

- 仕様の多くを「場所が違うだけ」で共有できる。`~/.nem/` を `%USERPROFILE%\.nem\` に読み替えるだけで、`NEM_SOCKET`・残骸の削除・1 行 1 JSON の枠をそのまま書ける。
- nem.win の対象（Windows 10 1803 以降・Windows 11）なら使える。
- 守りは**ディレクトリの ACL** で行う。`%USERPROFILE%\.nem` を本人（と SYSTEM）だけに限る（mac の `0700`・`0600` に当たる）。ソケットのファイルにも同じ ACL を付ける。

B は、AF_UNIX が使えない環境のための代わりの口として**推奨**（任意）にとどめる。

### 6.3 つなぎ先の決め方（必須として揃える）

nem 本体（待ち受け）と nem-mcp（接続）は、次の同じ規則でつなぎ先を決める。

1. 環境変数 `NEM_SOCKET` があれば、それを使う。
   - 値が `\\.\pipe\` で始まれば名前付きパイプ、そうでなければ AF_UNIX のパス（nem.mac では常にパス）。
2. 無ければ既定:
   - mac: `~/.nem/nem.sock`
   - win: `%USERPROFILE%\.nem\nem.sock`（AF_UNIX）

規則:

- 本体は `NEM_SOCKET` を与えられたら `remote-enabled` に関係なく開く（§2.1 と同じ）。
- 名前付きパイプを既定にする実装を選ぶ場合も、名前は `\\.\pipe\nem-<USERNAME>` に固定する。nem-mcp は「AF_UNIX の既定パスにつなげなければ、そのパイプを試す」順で探す（推奨）。
- 枠・要求・応答・許可・`sleep-for` の扱い（§2.2〜2.5）は口の種類によらず同じ（**必須**）。

### 6.4 そのほか Windows で揃えること

- `instructions` の `on macOS` → `on Windows`（§3.2）。
- 登録: `claude mcp add nem -- %USERPROFILE%\.local\bin\nem-mcp.exe`（置き先の決め方は全プロジェクト共通の規則: `-InstallDir` ＞ `AGENT_INSTALL_DIR` ＞ `~/.local/bin`）。
- `ui-key-event`・`ui-mouse-event` に当たる検証用のコマンドを作るなら、同じ名前にして neverCommands に入れる。

---

## 7. 未決・気になる点（ソースから）

- 2026-11-30 に nem.mac で直した: `M-x ai` のツールも never を当てる（`call-command` の中の名前にも）・ツールの結果の文字列の規則（文字列はそのまま・null は `ok`・一番外の真偽は `true`／`false`）を nem-mcp と `M-x ai` で同じにした（ai.md §5.4・commands.md §3.3）。
- 2026-11-29 に nem.mac で直した（この章は直した後の振る舞いを書いている）: `call-command` で包むと never のコマンドが通った／生きているソケットを二つ目の nem が奪った／整数でない数の `args` が黙って `{}` になった／nem-mcp が真偽を `1`・`0` の文字で返した（いまは `true`・`false`）。
- 2026-11-29 に直した（中核の不具合）: `buffer-string` は読むだけなので readCommands に入れた。`describe-command` は外から呼ぶと窓を変えずに説明の文を返す（以前は `*Help*` を出して窓を分けた。commands.md §11.4）。
- **`sleep-for` の秒数**: ソケットの特別扱いは `seconds` を整数としてだけ読む（`1.5` は `1` 秒）。
- 二つ目の nem は、外からの口を開けずに起動を続ける（エコー領域に理由を出す）。二つ目の口をどうするか（別の名前で開くか）は未決（W-20）。
