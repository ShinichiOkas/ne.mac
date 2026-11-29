# Mac と Windows の対応（固有のもの）

この章は「**固有**」のもの（OS ごとに違ってよいもの）を一覧にし、Windows での案を示す。名前・形・振る舞いで揃えるもの（**必須**）は他の章が定める。ここでは、固有の実装の上で、その必須をどう守るかを書く。

## 1. 部品の対応

| 部品 | nem.mac（正） | nem.win の案 | 揃えること（必須） |
|---|---|---|---|
| 言語・UI | Swift ＋ AppKit（SwiftUI は使わない） | ネイティブの Win32（＋必要なら WinUI の部品）。言語は nem.win 側で決める（未決 W-1） | 中核（コマンド・バッファ・モード）を UI に依存させない。nem.mac の `NemCore` が AppKit に依存しないのと同じ |
| 描画 | CoreText で自前 | DirectWrite ＋ Direct2D で自前 | 等幅の格子・全角は 2 桁・顔（face）の見た目の意味 |
| 外観 | 動的な NSColor で明暗に追従。`named` 色（link・secondary・blue …）は表示側が決める | `named` 色を Windows の明暗テーマと UISettings のアクセント色に割り当てる | 顔の名前・16 色番号の意味・`named` の色名の集合（options-modes.md） |
| 既定のフォント | システムの等幅（`font-family` が空のとき） | 空のときは `Cascadia Mono`、日本語の代替は `BIZ UDGothic` か `MS Gothic` を案とする | `font-family`・`font-size` の名前と意味（空＝システムの既定） |
| JS エンジン | JavaScriptCore（OS 同梱） | 未決 W-2。案は QuickJS-ng（小さい・ES2023・埋め込み）、V8、WebView2 | js-api.md の API と意味。同梱の JS を同じファイルのまま読める |
| キー | NSEvent。Option＝Meta、⌘ はメニュー用 | WM_KEYDOWN／WM_SYSKEYDOWN。Alt＝Meta、Win キーは OS に残す | キー名の文法と割り当て（keys.md）。`C-x`・`M-x` が同じ指で動く |
| ⌘ のキー | ⌘ はキー名にならず、メニューのショートカットとしてだけ働く（メニュー項目はコマンドを名前で呼ぶ） | ⌘ に当たる修飾は置かない。Ctrl と Alt はすべて Emacs のキー（`C-`・`M-`）に使う。メニューは同じコマンドを呼ぶ項目として作り、アクセラレータ（Ctrl+S など）は付けない。メニューへは F10・マウスで入る（keys.md §3） | Emacs のキーを OS の標準キーより優先する。CUA（Ctrl+C／Ctrl+V）は持たない |
| IME | NSTextInputClient。①前置きキー（ESC・C-x など）の直後の 1 打は IME を通さず、英字配列で物理キーを読む ②補完が英字だけのミニバッファ（M-x のコマンド名・設定項目の名前）の間は入力ソースを英字に切り替え、終わったら戻す（TIS） | ① は WM_KEYDOWN の仮想キーを英字配列で読み、IME に渡さない ② は TSF（または IMM32 の ImmSetOpenStatus）で IME を閉じ、終わったら戻す | ①②の場面の規則（keys.md §7） |
| クリップボード | NSPasteboard | Win32 クリップボード（CF_UNICODETEXT） | kill と yank がクリップボードとつながる規則（concepts.md） |
| ゴミ箱 | `FileManager.trashItem` | IFileOperation（FOFX_RECYCLEONDELETE）でごみ箱へ | `delete-by-moving-to-trash` の意味 |
| 秘密（API キー） | キーチェーン。サービス `app.nem.mac.llm`、アカウントは提供元の名前（`anthropic` など） | 資格情報マネージャー（CredWrite／CredRead、CRED_TYPE_GENERIC）。対象名は `nem.llm/<提供元>` を案とする | 秘密を `~/.nem` や設定のファイルに書かない。提供元の名前（ai.md） |
| LLM の設定 | UserDefaults（`llm.provider`・`llm.model.<提供元>`・`llm.ollama.host`） | `HKCU\Software\nem` の同じ名前の値を案とする（未決 W-3: 両版とも `~/.nem/llm.json` へ寄せるか） | キーの名前と意味（ai.md） |
| 状態の置き場 | `~/.nem`（旧 `~/.ne` から初回に引き継ぐ） | `%USERPROFILE%\.nem` | 中のファイルの名前と JSON の形（files-state.md） |
| 外部操作の口 | Unix ソケット `~/.nem/nem.sock`（0600） | 未決 W-4。案は remote-mcp.md（AF_UNIX `%USERPROFILE%\.nem\nem.sock` か、名前付きパイプ） | 1 行 1 JSON の手順・許可・nem-mcp のツール名の変換（remote-mcp.md） |
| 端末（PTY） | openpty＋fork。`TERM=xterm-256color`・`COLORTERM=truecolor` | ConPTY（CreatePseudoConsole）。ConPTY が VT を出す | 端末のコマンド・キー・バッファへの写し方・`terminal-screen` の形（terminal.md） |
| 既定のシェル | `$SHELL`（無ければ `/bin/zsh`）。M-! と compile は `$SHELL -l -c` で `TERM=dumb` | 端末は `pwsh.exe`（無ければ `powershell.exe`）、M-! と compile は `cmd.exe /d /s /c` を案とする | 出力の行き先・タイムアウト・終了コードの扱い（features.md） |
| grep | 外の `grep`（`grep-command` の既定 `grep -rnHI --exclude-dir=.git -e`） | 標準の grep が無い。既定値を `findstr /s /n` にするか、`git grep -n` にするか（未決 W-5） | M-x grep の結果の書式 `file:line:text` と grep-mode の振る舞い（features.md）。`grep-command` の既定値は固有（spec-diff の allow に入れる） |
| 起動の口 | ランチャー `~/.local/bin/nem`（zsh）→ URL `nemac://open?path=&line=` → 起動中のアプリへ | `nem.exe` 自身が、起動中の nem を探して渡す（名前付きの mutex＋外部操作の口か WM_COPYDATA）。無ければ自分が起動する | `nem [+行] ファイル…` の引数の意味・無いファイルは新しいバッファで開く（files-state.md） |
| URL スキーム | `nemac://open?path=…&line=…`（CFBundleURLTypes） | 案: 同じ `nemac:` を `HKCU\Software\Classes\nemac` に登録する（未決 W-6: 名前を両版共通の `nem:` に改めるか） | クエリの名前（`path`・`line`）と意味 |
| インストール | `./install.sh` が `nem.app`（/Applications か ~/Applications）・`nem`・`nem-mcp`（~/.local/bin）を置く | リポジトリの根に `install.bat`。exe の置き先は ① `-InstallDir` ② 環境変数 `AGENT_INSTALL_DIR` ③ 既定 `%USERPROFILE%\.local\bin`（師匠の全プロジェクト共通ルール） | `nem`・`nem-mcp` という実行ファイルの名前（Windows は `.exe` 付き） |
| プラグイン | Xcode が要る機能は `.appex`（App Intents など）。コアは CommandLineTools だけでビルドする | MSIX のパッケージ拡張など。コアは素のツールチェーンだけでビルドできるようにする | 「プラグインが無くてもコアは完全に動く」・プラグインは外部操作の口を呼ぶだけ |
| 端末内の AI | `M-x siri`（Apple Intelligence・FoundationModels） | 未決 W-7: Windows AI の API（Phi Silica。Copilot+ PC のみ）で同じ形のコマンドを作るか。名前を `siri` のままにするか | `llm` と同じ「領域を渡して応答で置き換える」振る舞い |
| OS 連携 | docs/os-integration.md（Spotlight・Siri・Finder・Dock …） | 同じ方針で Windows の連携に全部対応する: エクスプローラーの「プログラムから開く」・ジャンプリスト・ドラッグ＆ドロップ・Windows の検索・共有・通知・ダーク/ライト | 対応表を nem.win 側に作る（OS 連携は全部対応する、という方針を揃える） |
| 自己検査 | `swift run nem-selftest`（536 件）・`scripts/snapshot.sh`（撮影） | 同じ考えの selftest と撮影。台本の考え方は conformance.md | 振る舞いの台本（conformance.md）を両版で通す |

## 2. パスの書き方

- `~` は利用者のホームに展開する（Windows は `%USERPROFILE%`）。**必須**
- バッファ名・モードラインに出すパスは、ホームの下なら `~` で始めて短く書く（`abbreviatingWithTildeInPath`）。**推奨**
- Windows では区切りを `\` で表示する。入力では `/` も受ける。ドライブ文字（`C:`）と UNC（`\\server\share`）を受ける。**固有**
- JSON（custom.json など）にパスを書くときの規則は files-state.md による。両版で持ち運べるよう、ホームの下は `~/` で書くことを推奨する。

## 3. 改行と文字コードの既定

- 新しいファイルの既定は **UTF-8・LF**（両版で同じ。Windows でも CRLF を既定にしない）。**必須**
- 既存のファイルは判定した文字コード・改行を保って保存する（files-state.md）。**必須**

## 4. 未決の判断（師匠に聞く）

| 番号 | 問い | 推奨 |
|---|---|---|
| W-1 | nem.win の実装言語と UI の土台 | Win32＋DirectWrite を土台に、言語は軽さと保守性で選ぶ（C++／Rust／C#） |
| W-2 | JS エンジン | QuickJS-ng を同梱する。軽い・依存が 1 つ・ES2023・同梱の JS がそのまま動く |
| W-3 | LLM の設定の置き場 | 両版とも `~/.nem/llm.json` に寄せる（持ち運べる・秘密は入れない）。当面は nem.mac が UserDefaults のままでも、nem.win は llm.json で始める |
| W-4 | 外部操作の口の通り道 | remote-mcp.md の推奨に従う |
| W-5 | grep の既定 | `git grep` があればそれを使い、無ければ `findstr /s /n` を使う。`grep-command` の既定値は固有として allow に入れる |
| W-6 | URL スキームの名前 | 互換のため両版とも `nemac:` を残す（名前は macOS 由来だが、改名で壊すほどの益が無い） |
| W-7 | 端末内の AI（`M-x siri` の相当） | 当面は nem.win に作らない（未実装として登録する）。Windows AI の API が普通の PC に来たら作る |
| W-8 | 端末の中で Ctrl+V をどうするか（mac は ⌘V が貼り付け、C-v は端末へ送る） | Ctrl+V は `C-v` として端末へ送る（Emacs 流・mac と同じ）。貼り付けは Shift+Insert と `C-y` に置く（terminal.md） |
