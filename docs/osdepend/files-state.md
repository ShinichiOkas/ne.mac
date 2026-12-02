# files-state の macOS 差分（nem.mac）

この文書は `docs/spec/files-state.md` の OS 差分のうち、macOS（nem.mac）の分だけを書く（Windows の差分は nem.win の `docs/osdepend/files-state.md`）。節番号は仕様の章に合わせる。

## 1.1 状態の置き場の場所

- 状態の置き場は `~/.nem/`（`$HOME/.nem`）。実装済み。
- 自分だけが読み書きできる権限は `0700`。nem.mac は外の口（ソケット）を開くときと、旧い `~/.ne` から写すときにだけ 0700 で作る。ほかの書き込みは権限を指定せずに作る。
- `NEM_HOME` を与えたときの `nem.sock` は `NEM_HOME` の中（`NEM_SOCKET` を与えればそこ）。旧い `~/.ne` からの引き継ぎはしない。
- `scripts/`（user package の既定）は `~/.nem/scripts`（設定項目 `user-scripts-directory` の既定）。`~` はホーム。

## 1.2 `nem.sock` の種類

- `nem.sock` は Unix ドメインソケット（実行中だけのもの）。`nem.app` が起動時に作る。

## 1.3 `-q` の渡し方

- `nem -q [ファイル…]`（起動用のコマンド）か `open -n -a nem.app --args -q`。起動中の nem に渡さず、`open -n` で新しい nem を起こして `--args -q` を渡す。

## 1.4 `@名前` の色・`grep-command`

- `@名前` は macOS の名前付きの色（例 `@link`）。
- `grep.js` が ripgrep を見つけたときの `grep-command` の既定値の例: `"/opt/homebrew/bin/rg -n --no-heading --color=never -e"`（絶対パスつき。全体の値ではないので custom.json には書かれない）。

## 1.6 `compile-commands.json` の鍵の例

```json
{
  "/Users/me/work/ne.mac": "swift build -c release",
  "/Users/me/work/tool": "make all"
}
```

鍵は macOS の絶対パス。

## 1.7 `history.json` の例

```json
{
  "file": ["~/work/ne.mac/README.md"],
  "grep": ["grep -rnHI --exclude-dir=.git -e TODO ."],
  "shell-command": ["ls -la"]
}
```

## 1.8 `nem.sock`（外の口）

- 置き場所: `~/.nem/nem.sock`。ソケットは `0600`、ディレクトリは `0700` で作る。環境変数 `NEM_SOCKET` で場所を変えられる。通信路の種類は Unix ドメインソケット（`AF_UNIX`・`SOCK_STREAM`）。
- `~/.nem` を持ち運ぶとき、`*.sock` は写さない。

## 1.9 状態の置き場の外にある状態

| もの | macOS での場所 |
|---|---|
| LLM の選択（`llm.provider`・`llm.model.<提供元>`・`llm.ollama.host`） | UserDefaults（`app.nem.mac`）。推奨は両実装とも `~/.nem/llm.json`（nem.win は llm.json で始めている） |
| API キー | キーチェーン（汎用パスワード。サービス `app.nem.mac.llm`、アカウントは提供元の名前） |
| 最初の窓の位置と大きさ | NSWindow の自動保存名 `nem.main` |

## 2. 旧い名前 `~/.ne` からの引き継ぎ（macOS のみ）

nem はもと ne という名前だった。nem.mac は起動のたびに次を確かめる（撮影の起動では行わない）。

1. `~/.nem` が**無く**、`~/.ne` がディレクトリとしてあれば: `~/.nem` を 0700 で作り、`~/.ne` の直下の項目を **`.sock` で終わるもの以外すべて** 写す（元は消さない）。写した `init.js` の中の文字列 `~/.ne/` を `~/.nem/` に置き換える。エコー領域に「`設定を ~/.ne から ~/.nem に写しました（~/.ne はそのまま残しています）`」。
2. UserDefaults に `llm.provider` が無く、旧いドメイン `app.ne.mac` があれば、`llm.` で始まる鍵をすべて写す。
3. API キーは読むときに、新しいサービス `app.nem.mac.llm` に無く旧い `app.ne.mac.llm` にあれば、新しい方へ写して使う。
4. JS の `ne.` は `nem.` の別名として当面動く（init.js を書き換えなくてよい）。

nem.win には旧い名前の利用者がいないので、この引き継ぎは不要。

## 3.3 バックアップ・自動保存

- 作らないファイル: バックアップ `file~`・自動保存 `#file#`（仕様どおり。docs/survival.md の保留）。

## 4.2 起動用のコマンド `nem`（macOS の実装）

- `nem` は zsh の小さなスクリプト（`scripts/nem-launcher.zsh` を install.sh が `@APP@` を置き換えて置く）。ファイルごとに `open -a <nem.app> "nemac://open?path=<符号化した絶対パス>[&line=N]" --args --cwd "$PWD"` を呼ぶ（ファイルが無ければ URL を省く）。`open` で起こしたアプリのカレントディレクトリは `/` になるので、打ったディレクトリを引数 `--cwd` で渡し、アプリは最初のバッファを作る前に当てる（`--args` は新しく起動するときだけ届く）。単一インスタンスは LaunchServices（`open -a`）が保証する。`open -a nem.app ファイル` を使わないのは、存在しないファイルを渡すと起動の前に止まるため。
- パスの符号化: 英数字と `. / ~ _ -` 以外の各バイトを `%XX`（大文字 16 進）にする（UTF-8 のバイト単位）。
- 絶対パスにするとき、zsh の `:A` 修飾でシンボリックリンクも解く（参考）。
- スクリプトは `-` で始まる引数を区別しない（パスとして渡る）。
- アプリ本体を直接引数付きで起動したとき（`nem.app/Contents/MacOS/nem +3 x.txt` など）も同じ規則で読む。ただし `-` で始まる引数（`-NSxxx` のような OS のフラグ）は飛ばす。フラグの値（例 `-NSDocumentRevisionsDebugMode YES` の `YES`）は飛ばさずファイルとして開く（selftest がこの振る舞いを確かめている）。

## 4.3 URL スキーム `nemac://`

- `path` は **`/` で始まる絶対パス**でなければ捨てる。例: `nemac://open?path=%2FUsers%2Fme%2F%E6%97%A5%E6%9C%AC%E8%AA%9E%20hoge.txt&line=12&column=5`
- `file://` の URL は Finder・`open` コマンド・ドロップから来る。
- Info.plist の `CFBundleURLTypes`（名前 `app.nem.mac.open`・スキーム `nemac`）で登録し、install.sh が `lsregister -f` で知らせる。文書の種類は `public.text`・`public.data`（役割 Editor・順位 Alternate）。

## 4.4 AppleScript などの外部操作の口

- **AppleScript（sdef）は未実装**。ソース・リソースにスクリプト辞書も Apple Event の処理も無い（docs/os-integration.md では「⬜ 優先」）。
- Siri・ショートカットなどのプラグインは、§4.2・§4.3 の口と `nem.sock` を呼ぶ薄いつなぎにとどめる。

## 5.1 `install.sh`

```
./install.sh [-InstallDir <dir>] [-AppDir <dir>]
```

| 置くもの | 置き先の決め方 |
|---|---|
| `nem.app` | `-AppDir` ＞ 既定 `~/Applications` |
| `nem`（起動用のスクリプト。§4.2） | `-InstallDir` ＞ 環境変数 `AGENT_INSTALL_DIR` ＞ 既定 `~/.local/bin` |
| `nem-mcp` | 同上 |

手順（止まった場所が分かるよう `[n/5]` を出す）:
1. `[1/5] toolchain`: `swift` が無ければ `FATAL` で終了（`xcode-select --install` を促す）。
2. `[2/5]` 稼働中の nem（旧 ne）を確かめる。**起動中なら止めずに** `FATAL` で終了（利用者が作業中かもしれない）。
3. `[3/5] selftest`: `swift run -c release nem-selftest`。失敗なら `FATAL`。
4. `[4/5] build nem.app`（`scripts/build-app.sh release`）。
5. `[5/5] install`: nem.app を消してから写し、`lsregister -f` で URL スキームを登録。`nem` を置いて実行可能にする。`nem-mcp` は**上書きせず、消してから置く**（署名つきの実行ファイルを同じ場所へ上書きすると macOS が起動時に止める〈終了コード 137〉ため）。
- 旧い名前で入れたもの（`ne.app`〈バンドル ID `app.ne.mac` を確かめてから〉・`ne`〈中に `nemac://` を含むものだけ〉・`ne-mcp`〈MCP の挨拶に名前 `ne` で答えるか、答えないもの〉）を片付ける。
- 最後に `OK:` の行と、Claude Code への登録の例（`claude mcp add nem -- <dir>/nem-mcp`）を出す。置き先が PATH に無ければ `WARN`。
- 必須の手順（toolchain・稼働中の確認・selftest・nem.app のビルド・nem-mcp のビルドと配置）が失敗したら 0 以外で終わる（`set -euo pipefail`）。
