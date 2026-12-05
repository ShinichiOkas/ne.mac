# アーキテクチャの OS 差分（macOS）

この文書は macOS の差分だけを書く。決定そのものは [docs/architecture.md](../architecture.md)（OS ニュートラルな共通仕様）が正で、ここは AD ごとに、macOS ではどう実現しているかを記す。実装の現状・根拠のソースは [docs/impl/architecture.md](../impl/architecture.md)。連携の一覧は [os-integration.md](os-integration.md)。

## 共通の言い換えの対応（macOS）

| 共通仕様の言い方 | macOS での実体 |
|---|---|
| ネイティブ | Swift（`NemCore`）。UI は AppKit |
| アプリ本体 | `nem.app`（実行ファイル `Contents/MacOS/ne`） |
| 状態の置き場 | `~/.nem/` |
| 同梱の JS の置き場 | `nem.app/Contents/Resources/scripts/` |
| ローカルの通信路 | Unix ドメインソケット `~/.nem/nem.sock` |
| 資格情報の保管庫 | キーチェーン |
| OS のスクリプトの口 | AppleScript（Apple Events。`nem.sdef`） |
| URL の口 | URL スキーム `nemac://`（`CFBundleURLTypes`） |
| OS 標準のコマンドキー | ⌘ |
| JS エンジン | JavaScriptCore |
| OS のウェブ表示の窓（プレビュー） | WebKit |

## AD-1 外からの操作の口

- 図の「OS のスクリプト・URL の口」は、AppleScript（`tell application "nem"`。スクリプト辞書 `nem.sdef`）と URL スキーム `nemac://open?path=…&line=&column=` に当たる。どちらもコマンドの登録簿を名前で呼ぶ
- 状態: URL スキームの `open` は実装済み（起動の口 `nem` が使う）。AppleScript は未実装（優先。[os-integration.md](os-integration.md)）
- ショートカット.app からは「AppleScript を実行」「URL を開く」でコアの口を直接呼べる。App Intents（Siri・ショートカット・Spotlight アクション）はプラグインで、①②（AppleScript・URL）を呼ぶだけの薄いつなぎにする（[os-integration.md](os-integration.md)「コアとプラグインの分離」）

## AD-3 MCP サーバー

- 待ち受けの口: `~/.nem/nem.sock`（ソケットは 0600・ディレクトリは 0700。自分だけが読み書きできる）
- 中継の実行ファイル `nem-mcp` は `install.sh` が `~/.local/bin/nem-mcp` に置く
- Claude Code への登録: `claude mcp add nem -- ~/.local/bin/nem-mcp`
- 検証・撮影では環境変数 `NEM_SOCKET` を与えたときだけソケットを開く
- 経緯（macOS 固有）: 「OS 連携を別プロセスの `../MacMCP` で済ませられないか」→ 連携の大半は本体の中でしかできない（IME・作文ツール・VoiceOver・印刷など）か、本体の名義で OS に登録すべきもの（Finder から開く・サービス・Dock メニュー・URL・AppleScript）なので、別プロセスの MacMCP では代われない。MacMCP を常駐アプリにして Siri・ショートカットの入口を持たせる案は、名義が MacMCP になり、Xcode が要るので見送り。必要になった時点で、nem の `.appex` プラグインにするか MacMCP 側にするかを決める

## AD-4 端末

- PTY は `forkpty` で起こす。子はログインシェル（`$SHELL -l`。または `$SHELL -l -c コマンド`）
- エディタに残すキーは C-x・M-x と、OS 標準のコマンドキー ⌘
- 検証の記録（zsh・Claude Code・Gemini CLI）は [docs/impl/architecture.md](../impl/architecture.md)

## AD-5 コアと JS の境界

- ネイティブ（コア）の言語は Swift。「コアの改修」は Swift の改修に当たる
- 資格情報の保管庫はキーチェーン。JS はキーを読めず、コアが差し込む
- 状態の置き場 `~/.nem/` の構成: `custom.json`・`init.js`・`nem.sock` など（LLM の設定は UserDefaults）。同梱の JS は `nem.app/Contents/Resources/` 下
- 端末内の AI の提供元 `apple`（FoundationModels。端末内のモデル）はコアが持ち、`siri` は同梱の `ai-presets.js` が `llm {provider: "apple"}` の派生として定義する（2026-11-30）
- JS エンジンは JavaScriptCore。Markdown などのプレビューは WebKit の窓に出す
- システムの色（`@link`・`@accent`・`@code-bg` など）は外観（ダークモード・アクセントカラー）に追従する

## AD-6 AI を使う三つの道

- ③ の端末で動かす CLI のエージェントは、ログインシェルから起動する（AD-4 の macOS の差分）
- ② の登録は上の AD-3 の `claude mcp add` を参照
