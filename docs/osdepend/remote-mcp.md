# remote-mcp の macOS 差分（nem.mac）

この文書は `docs/spec/remote-mcp.md` の OS 差分のうち、macOS（nem.mac）の分だけを書く（Windows の差分は nem.win の `docs/osdepend/remote-mcp.md`）。節番号は仕様の章に合わせる。

## 構成図

```
Claude Code ──(stdio・JSON-RPC)── nem-mcp ──(~/.nem/nem.sock・1 行 1 JSON)── nem.app
```

## 2.1 場所・権限・開く条件

| 項目 | 値 |
|---|---|
| 既定の場所 | `~/.nem/nem.sock` |
| 種類 | Unix ドメインソケット（`AF_UNIX`, `SOCK_STREAM`） |
| ソケットの権限 | `0600`（本人だけ読み書き） |
| 親ディレクトリ | 無ければ `0700` で作る |
| listen の backlog | 8 |

- 手順: 親ディレクトリを `0700` で作る → 既にあるソケットにつないでみる（応答が無ければ前回の残骸なので `unlink`）→ `socket` → `bind` → `chmod 0600` → `listen`。
- パスが `sockaddr_un.sun_path` に入らないとき（macOS では 104 バイト未満でないとき）は誤り「ソケットのパスが長すぎます: <path>」。
- 終了時は全クライアントを閉じ、ソケットのファイルを `unlink` する。
- 読み込み順の中の置き場は `~/.nem/custom.json`・`~/.nem/init.js`。`NEM_SOCKET` の値は常にパス。
- 受信は 64 KiB ずつ読む。

## 3.2 `instructions`

- `<OS>` は `macOS`（`on macOS`）。`install.sh` は旧版の見分けに `serverInfo.name` を使う（旧名 `"ne"`）。

## 3.3 つなげないときの文

- 例: `nem が起動していないか、外からの口が閉じています（/Users/you/.nem/nem.sock）`

## 3.5 待ち時間

- 受信の待ち時間は `SO_RCVTIMEO` で 60 秒。

## 4. Claude Code への登録

`install.sh` が nem-mcp を `-InstallDir` ＞ `$AGENT_INSTALL_DIR` ＞ `~/.local/bin` に置く。

```sh
claude mcp add nem -- ~/.local/bin/nem-mcp
claude mcp add nem-test -e NEM_SOCKET=/tmp/nem-test.sock -- ~/.local/bin/nem-mcp
```

- 実行ファイルは上書きせず、消してから置く（署名つきの実行ファイルを `cp` で上書きすると macOS が起動時に止める。終了コード 137 の実例）。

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

## 6. 通信路の種類

### 6.1・6.2 選べる口と既定

- macOS は Unix ドメインソケット（`~/.nem/nem.sock`）だけ。名前付きパイプに当たるものは使わない。

### 6.3 つなぎ先の決め方

1. 環境変数 `NEM_SOCKET` があればそのパス（nem.mac では常にパス）。
2. 無ければ `~/.nem/nem.sock`。
