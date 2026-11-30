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
| 秘密（API キー） | キーチェーン。サービス `app.nem.mac.llm`、アカウントは提供元の名前（`anthropic` など） | 資格情報マネージャー（CredWrite／CredRead、CRED_TYPE_GENERIC）。対象名は `app.nem.win.llm/<提供元>`、UserName は提供元の名前を案とする（ai.md §2.3） | 秘密を `~/.nem` や設定のファイルに書かない。提供元の名前（ai.md） |
| LLM の設定 | UserDefaults（`llm.provider`・`llm.model.<提供元>`・`llm.ollama.host`） | `HKCU\Software\nem` の同じ名前の値を案とする（未決 W-3: 両版とも `~/.nem/llm.json` へ寄せるか） | キーの名前と意味（ai.md） |
| 状態の置き場 | `~/.nem`（旧 `~/.ne` から初回に引き継ぐ） | `%USERPROFILE%\.nem`（案。W-23） | 中のファイルの名前と JSON の形（files-state.md） |
| 外部操作の口 | Unix ソケット `~/.nem/nem.sock`（0600） | 未決 W-4。案は remote-mcp.md（AF_UNIX `%USERPROFILE%\.nem\nem.sock` か、名前付きパイプ） | 1 行 1 JSON の手順・許可・nem-mcp のツール名の変換（remote-mcp.md） |
| 端末（PTY） | openpty＋fork。`TERM=xterm-256color`・`COLORTERM=truecolor` | ConPTY（CreatePseudoConsole）。ConPTY が VT を出す | 端末のコマンド・キー・バッファへの写し方・`terminal-screen` の形（terminal.md） |
| 既定のシェル | `$SHELL`（無ければ `/bin/zsh`）。M-!・M-|・compile・grep は `$SHELL -l -c` で `TERM=dumb`。端末・`M-! … &` は `$SHELL`（コマンド行は `-c` へそのまま） | 未決 W-11（推奨: 端末は `pwsh.exe`〈無ければ `powershell.exe`、それも無ければ `%ComSpec%`〉、M-!・M-|・compile・grep・`M-! … &` は `cmd.exe /d /s /c`） | 出力の行き先・タイムアウト・終了コードの扱い（features.md） |
| grep | 外の `grep`（`grep-command` の既定 `grep -rnHI --exclude-dir=.git -e`） | 標準の grep が無い。既定値を `findstr /s /n` にするか、`git grep -n` にするか（未決 W-5） | M-x grep の結果の書式 `file:line:text` と grep-mode の振る舞い（features.md）。道具（`grep-command`）と出力の読み方（`grep-result-regexp`）は 1 組で、どちらも設定項目（features.md §3 の頭）。この 2 つの既定値は固有（違えたものは spec-diff の allow に入れる） |
| 起動の口 | ランチャー `~/.local/bin/nem`（zsh）→ URL `nemac://open?path=&line=` → 起動中のアプリへ | 案: `nem.exe` 自身が起動の口を兼ね、起動中の nem を名前付きの mutex で見つけて渡す（外部操作の口か WM_COPYDATA）。無ければ自分が起動する（files-state.md §4.2。決めるのは W-23） | `nem [+行] ファイル…` の引数の意味・無いファイルは新しいバッファで開く（files-state.md） |
| URL スキーム | `nemac://open?path=…&line=…`（CFBundleURLTypes） | 案: 同じ `nemac:` を `HKCU\Software\Classes\nemac` に登録する（未決 W-6: 名前を両版共通の `nem:` に改めるか） | クエリの名前（`path`・`line`）と意味 |
| インストール | `./install.sh` が `nem.app`（/Applications か ~/Applications）・`nem`・`nem-mcp`（~/.local/bin）を置く | リポジトリの根に `install.bat`。exe の置き先は ① `-InstallDir` ② 環境変数 `AGENT_INSTALL_DIR` ③ 既定 `%USERPROFILE%\.local\bin`（師匠の全プロジェクト共通ルール） | `nem`・`nem-mcp` という実行ファイルの名前（Windows は `.exe` 付き） |
| プラグイン | Xcode が要る機能は `.appex`（App Intents など）。コアは CommandLineTools だけでビルドする | MSIX のパッケージ拡張など。コアは素のツールチェーンだけでビルドできるようにする | 「プラグインが無くてもコアは完全に動く」・プラグインは外部操作の口を呼ぶだけ |
| 端末内の AI | 提供元 `apple`（Apple Intelligence・FoundationModels）。`M-x siri` は同梱の JS の派生（`llm {provider: "apple"}`）で両版共通 | 未決 W-7: Windows AI の API（Phi Silica。Copilot+ PC のみ）で提供元を作るか | `llm` と同じ「領域を渡して応答で置き換える」振る舞い |
| OS 連携 | docs/os-integration.md（Spotlight・Siri・Finder・Dock …） | 同じ方針で Windows の連携に全部対応する: エクスプローラーの「プログラムから開く」・ジャンプリスト・ドラッグ＆ドロップ・Windows の検索・共有・通知・ダーク/ライト | 対応表を nem.win 側に作る（OS 連携は全部対応する、という方針を揃える） |
| 自己検査 | `swift run nem-selftest`（536 件）・`scripts/snapshot.sh`（撮影） | 同じ考えの selftest と撮影。台本の考え方は conformance.md | 振る舞いの台本（conformance.md）を両版で通す |

## 2. パスの書き方

- `~` は利用者のホームに展開する（Windows は `%USERPROFILE%`）。**必須**
- バッファ名・モードラインに出すパスは、ホームの下なら `~` で始めて短く書く（`abbreviatingWithTildeInPath`）。**推奨**
- Windows では区切りを `\` で表示する。入力では `/` も受ける。ドライブ文字（`C:`）と UNC（`\\server\share`）を受ける。**固有**。戻り値・JSON・台本に出すパスの表記（区切り・ドライブ文字の大小・`~` の縮め方）は未決 W-10
- JSON（custom.json など）にパスを書くときの規則は files-state.md による。両版で持ち運べるよう、ホームの下は `~/` で書くことを推奨する。

## 3. 改行と文字コードの既定

- 新しいファイルの既定は **UTF-8・LF**（両版で同じ。Windows でも CRLF を既定にしない）。**必須**
- 既存のファイルは判定した文字コード・改行を保って保存する（files-state.md）。**必須**

## 4. 未決の判断（師匠に聞く）

各章の「未決」はここを指す。決めたら行を「決定」に書き換え、該当の章を直す。

| 番号 | 問い | 推奨 |
|---|---|---|
| W-1 | nem.win の実装言語と UI の土台 | Win32＋DirectWrite を土台に、言語は軽さと保守性で選ぶ（C++／Rust／C#） |
| W-2 | JS エンジン | QuickJS-ng を同梱する。軽い・依存が 1 つ・ES2023・同梱の JS がそのまま動く |
| W-3 | LLM の設定の置き場 | 両版とも `~/.nem/llm.json` に寄せる（持ち運べる・秘密は入れない）。当面は nem.mac が UserDefaults のままでも、nem.win は llm.json で始める |
| W-4 | 外部操作の口の通り道 | remote-mcp.md §6.2 の推奨（AF_UNIX `%USERPROFILE%\.nem\nem.sock` を既定、名前付きパイプは代わり） |
| W-5 | grep の既定 | `git grep` があればそれを使い、無ければ `findstr /s /n` を使う。`grep-command` の既定値は固有として allow に入れる。道具を決めるときは `grep-result-regexp` の既定も組で決める |
| W-6 | URL スキームの名前 | 互換のため両版とも `nemac:` を残す（名前は macOS 由来だが、改名で壊すほどの益が無い） |
| W-7 | 端末内の AI（提供元 `apple` の相当） | 当面は nem.win に作らない（`llm {provider: "apple"}` は使えない理由の誤りを返す。`siri` は同梱の JS なので在る）。Windows AI の API が普通の PC に来たら作る |
| W-8 | 端末の中で Ctrl+V をどうするか（mac は ⌘V が貼り付け、C-v は端末へ送る） | Ctrl+V は `C-v` として端末へ送る（Emacs 流・mac と同じ）。貼り付けは Shift+Insert と `C-y` に置く（terminal.md） |
| W-9 | 同梱の JS（`Resources/modes/*.js`）を nem.win へどう取り込むか（仕様の一部・必須。README「仕様の範囲」） | nem.win のリポジトリに nem.mac の `Resources/modes/` を git の submodule（または subtree）で取り込み、手で写さない。nem.win の CI で「同梱の JS が nem.mac の版と同じ」を確かめる。OS で違う中身は `nem.platform` の分岐として nem.mac 側のファイルに足す |
| W-10 | パスの正規化と外へ出す表記（戻り値・JSON・台本の `{tmp}`・バッファ名・`*grep*` の行） | 中では OS の表記で持ち、外へ出すときも OS の表記（Windows は `\`・ドライブ文字は大文字）。台本の実行器だけが比べる前に `/` へ揃える。`~` の縮めはどちらも `~/`＋残りを OS の区切りで |
| W-11 | Windows のシェル・引用・出力の文字コード（M-!・M-|・compile・grep・`M-! … &`・端末を 1 つの方針に） | 端末は対話のシェル `pwsh.exe`（無ければ `powershell.exe`→`%ComSpec%`）。それ以外（M-!・M-|・compile・grep・`&`）はすべて `cmd.exe /d /s /c "<コマンド行>"` に揃える（同梱の project-types.js の `gradlew.bat build`・`cmake … && …` がそのまま動く）。引用は cmd の `"…"`（中の `"` は `\"`、`%` は `%%`）。出力は両版と同じく UTF-8 → CP932 の判定で読み、子には `chcp 65001` 相当を先に当てる |
| W-12 | 場所の行の正規表現（`compilation-error-regexp`・`grep-result-regexp`。features.md）を、両版で Windows のパス（`C:\a.c:12:5`）と MSVC の形（`a.c(12,5): error`。compile 用）に広げるか | 両版で広げる（同梱の JS の既定値なので、直せば両版に効く。mac でも MSVC の出力を読むことがあるため）。決めるまでは今の正規表現のまま |
| W-13 | ICU と Unicode の版（書記素の境界・正規表現の文字クラス） | 「OS の ICU を使い、版は揃えない」。台本には版で変わる文字（新しい絵文字の ZWJ 列など）を入れない |
| W-14 | CP932 の変換表（0x8160 〜・0x815F・0x817C などの WAVE DASH 系、NEC/IBM 拡張） | Windows の CP932（MultiByteToWideChar の表）に両版で揃える（nem.mac の `CFStringEncoding` の windows-31j の表と食い違う字を台本 16 に足して確かめる） |
| W-15 | Windows で OS に残すキー（Alt+F4・Alt+Space・F10）と W-8 の両立（端末の char モードで貼る道） | Alt+F4・Alt+Space は OS に残す（`M-<f4>`・`M-SPC` はキー名にしない）。F10 はメニューに使う（`<f10>` を割り当てない）。char モードの貼り付けは Shift+Insert と `C-y` |
| W-16 | 既知の「現状」を両版でどちらに揃えるか: 取り消しで modified を下ろさない（concepts.md §2.6）・位置のレジスタがバッファを名前で覚える（§11）・`kill-buffer` が確かめない（§2.5）・連続入力の結合に上限が無い（§6.1）・誤った呼び出しもマクロに残る／再生の中で直前のコマンドが変わらない（commands.md §9）・JS の型の変換の切り捨て（js-api.md §3.0）・isearch の向き替えを 2 つの呼び出しで再生したときのマーク（commands.md §9.3）（2026-11-30 に nem.mac を Emacs に寄せて直し、この行から外した: 検索と scroll が前置引数を捨てる〈concepts.md §12〉・isearch の向き替えの記録〈commands.md §9.3〉・revert-buffer が保存の文字コードの指定を上書きする〈files-state.md §3.6〉・query-replace の最後の y の後のポイント〈features.md §8〉） | すべて Emacs に寄せて nem.mac を直す（modified を下ろす・バッファを閉じたら位置を失う・確かめる・20 文字で区切る・誤ったら記録しない・再生でも直前のコマンドを変える・型違いは例外）。直すまでは nem.mac の現状が仕様で、nem.win もそれに合わせる |
| W-17 | 非同期のツールが終わったときに書く対象のバッファ（`M-x ai` でも `call-command` の中の名前に never を当てるかは、2026-11-30 に当てる側で nem.mac を直して決着。ai.md §5.4） | 非同期のツールは呼んだ時点のバッファを目印で覚え、そのバッファへ書く |
| W-18 | 端末内 AI の提供元の名前（`apple` を Windows で何と呼ぶか） | 提供元は `local-os`（仮）を両版に足し、mac では `apple` の別名にする。そのとき同梱の JS の `siri` を `local-os` に向ける |
| W-19 | Dired の Windows の権限の欄と自然順 | 権限は読み取り専用なら `r-xr-xr-x`、ほかは `rwxrwxrwx` を出す（属性は出さない）。自然順は `StrCmpLogicalW`。mac の自然順（`localizedStandardCompare`）と食い違う名前は台本に入れない |
| W-20 | 細かいもの: 入口（挿入・貼り付け）で CRLF を LF に直すか（concepts.md §3.3）・クリップボードの改行（§5.3）・`*Messages*` を作るか（§2.2）・mark ring と `C-u C-SPC`（§4.2）・`nem.setBufferText` を取り消しに残すか（js-api.md）・init.js の BOM（js-api.md §5）・AltGr の判別（keys.md §3）・`<help>`／Insert の扱い（keys.md）・単発と ai の anthropic の要求の違い・`nem-agent` の終了コード・gemini のツールコール（ai.md）・MCP の細部（行の長さの上限・ツール名のぶつかり・`listChanged`・二つ目の nem の口。remote-mcp.md）（2026-11-30 に直して外した: ツールの結果の一番外の真偽を `M-x ai` も MCP と同じ `true`／`false` に〈commands.md §3.3〉・`where-is` がいまのバッファで実際に効くキーだけを返す〈commands.md §11.5〉） | 入口で LF に直す・Windows のクリップボードは CRLF で書き LF で読む・`*Messages*` は作らない・mark ring は作らない・`setBufferText` は取り消しに残さない・BOM は読み飛ばす・AltGr で文字が出るなら文字入力・Insert は `<insert>`。AI の 3 つは nem.mac で揃えてから決める |
| W-21 | `macros.json` の名前付きマクロと JS のコマンドの名前のぶつかり（起動時は macros.json が先に読まれ、後から同梱の JS・init.js が同じ名前を定義すると黙って置き換わる） | JS の定義が勝つのは今のまま（後勝ち）。ただし置き換えたときは起動のまとめの文言に「マクロ <名前> を JS のコマンドが置き換えました」を足す |
| W-22 | Ctrl+Shift+文字のキー名（Windows では Ctrl+Shift+A が届く。mac は Shift を文字に畳む） | `C-S-a` とは書かず、mac と同じく Shift を落とした `C-a` として扱う（keys.md §2 の「Shift は文字に畳む」に揃える）。char モードの端末だけ `C-S-…` を残す |
| W-23 | Windows の状態の置き場と起動の口 | 状態は `%USERPROFILE%\.nem`。起動の口は `nem.exe` 自身が兼ね、起動中の nem へは外部操作の口（W-4）で `find-file` を送る（口が無ければ WM_COPYDATA） |

### 保留している AD-5 の整理（両版で後でまとめてやる・2026-11-30 師匠「nem.winを現状の仕様で作り始めてしまったので今変更すると混乱するDEは後でやる」）

AD-5 の線では同梱の JS の宣言になるが、**今はコアの宣言のまま**にするもの。nem.win は今の仕様どおりコア（ネイティブ）で宣言してよい。移すときは両版を同時に直し、変更の記録に書く。

| # | もの | いまの正 |
|---|---|---|
| D | 全体・ミニバッファのキー割り当て（Survival Card のキーほか） | `generated/keys.md`・registry.json |
| E | 組み込みの顔の既定の見た目（テーマ） | `generated/modes.md`「既定の顔」・registry.json |
