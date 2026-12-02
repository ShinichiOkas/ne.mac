# remote-mcp.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/remote-mcp.md` の各節が、どのソースに基づくかを示す。

## 1. 位置づけ — AD-6 の三つの道

- 根拠: docs/architecture.md AD-3・AD-6

## 2. ソケット（nem 本体）

- 根拠: Sources/NemCore/RemoteServer.swift、Sources/nem/AppDelegate.swift

### 2.4 許可の仕組み

- 根拠: Sources/NemCore/RemoteServer.swift `allowed`・`readCommands`・`neverCommands`

### 2.5 非同期のコマンド — sleep-for

- 根拠: Sources/NemCore/RemoteServer.swift `read`、Sources/NemCore/PartialEdit.swift

## 3. nem-mcp（標準入出力の MCP サーバー）

- 根拠: Sources/nem-mcp/main.swift

## 4. Claude Code への登録

- 根拠: install.sh

## 仕様から移した実装メモ（修正の履歴・現状）

- §2.2: nem.mac の受信は 64 KiB ずつ読み、LF が来るまで溜める。行の長さの上限は設けていない。
- §2.3: コマンドの実行は `Editor.call`（ミニバッファで尋ねない・前置引数は使わない）。
- §2.4: `defineUnimplemented` で「未実装」の口だけにしたコマンドは外から呼べず、一覧にも出ない。`ui-key-event`・`ui-mouse-event` は nem.app の表示側が登録する。`buffer-string` を readCommands に足した（2026-11-29）。
- §3.5: nem-mcp の受信の待ちは `SO_RCVTIMEO` で 60 秒。

## 未決・気になる点（ソースから。仕様から移した）

- 2026-11-30 に nem.mac で直した: `M-x ai` のツールも never を当てる（`call-command` の中の名前にも）・ツールの結果の文字列の規則（文字列はそのまま・null は `ok`・一番外の真偽は `true`／`false`）を nem-mcp と `M-x ai` で同じにした（ai.md §5.4・commands.md §3.3）。
- 2026-11-29 に nem.mac で直した（仕様は直した後の振る舞いを書いている）: `call-command` で包むと never のコマンドが通った／生きているソケットを二つ目の nem が奪った／整数でない数の `args` が黙って `{}` になった／nem-mcp が真偽を `1`・`0` の文字で返した（いまは `true`・`false`）。
- 2026-11-29 に直した（中核の不具合）: `buffer-string` は読むだけなので readCommands に入れた。`describe-command` は外から呼ぶと窓を変えずに説明の文を返す（以前は `*Help*` を出して窓を分けた。commands.md §11.4）。
- 変換後のツール名がぶつかる件・行の長さの上限・`listChanged`・二つ目の nem の口は未決（nem.win の W-20）。
