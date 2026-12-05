# アーキテクチャの実装メモ（実装の現状・根拠）

この文書は仕様ではない。[docs/architecture.md](../architecture.md)（AD-1〜AD-6。OS ニュートラルな共通仕様）の決定について、この実装（nem.mac）が今どこまで作ったか・どのソースが担うか・確かめた結果を記録する。決定そのものは architecture.md が正で、ここは実装の進み具合に合わせて更新する。macOS の差分は [docs/osdepend/architecture.md](../osdepend/architecture.md)。

## AD-1 いまの状態

- AI（`M-x llm`・`M-x siri`・6 つの提供元）は疎通まで確認済み（2026-11-28）。**これ以上は後回し**
- **コマンド呼び出しの構造化は入った（2026-11-28 S002）**。仕組みは下の「AD-2 実装」を見る

## AD-2 実装（S002・2026-11-28）

| 部品 | 場所 | 役 |
|---|---|---|
| `Value` | `NemCore/Value.swift` | 引数・戻り値の値。JSON と同じ形（null・bool・int・string・list・object） |
| `Param` | 同上 | 引数の宣言（名前・型・説明・省略時の値。省略時の値が無ければ必須） |
| `Invocation` | 同上 | 1 回の呼び出し `{name, args}`。マクロの記録とツールコールの単位 |
| `Command` | `NemCore/CommandSystem.swift` | doc・params・returns・recordable・interactive・body |
| `Editor.define` | 同上 | コマンドを定義する。body は `(Editor, Args) throws -> Value` |
| `Editor.call(name, args)` | 同上 | **構造化した呼び出し**（ツール・マクロ再生・JS の `ne.call`）。型を確かめ、誤りは投げる。対話しない |
| `Editor.run(name)` | 同上 | **対話の呼び出し**（キー・M-x）。C-u を count に入れ、足りない引数は `interactive` がミニバッファで集め、同じ body を実行する |
| `invocationObserver` | 同上 | 対話で実行された、記録してよいコマンドの、いちばん外側の呼び出しを `{name, 解決済み args}` で流す |
| `commandSchemas()` | 同上 | 全コマンドのツール定義（`name`・`description`・`input_schema`）。Anthropic のツール定義の形 |
| `Builtins.swift` | `NemCore/` | 組み込みコマンド 69 件（実装済み）。読む操作（point・buffer-string・buffer-info・region・window-list など）を含む |

状態: 土台は入った（S002）。記録の口 `invocationObserver` が `{name, args}` を流し、`call` で再生すると同じ結果になることを selftest で確かめている。

### キーボードマクロ（2026-11-29）

- C-x ( / C-x ) / C-x e・F3 / F4。記録は `{コマンド名, 既定値でない引数}` の列（`Macros.swift`）。続けて打った文字は 1 つの `self-insert-command` にまとめる
- isearch は `search-forward` / `re-search-forward`、query-replace は応答の列ごと `query-replace {from, to, answers}` として記録され、再生で同じ結果になる
- `name-last-kbd-macro` で名前を付けると、そのままコマンドになり、`commandSchemas` に載る（AI のツール）

## AD-3 実装（2026-11-29）

- 利用者の問い「今開いてる ne のバッファってあなたから参照できる？」から。推奨の形（ソケット＋ MCP・既定は読むだけ）で進めた
- **nem.app**（`NemCore/RemoteServer.swift`）: `~/.nem/nem.sock`（0600・ディレクトリ 0700）で 1 行 1 JSON を受ける。`{"command", "args"}` でコマンドを呼び、`{"method": "tools"}` で呼べるコマンドの宣言（commandSchemas）を返す。既定は読むだけの 25 コマンド（buffer-list・buffer-lines・search-lines・sleep-for など）。`remote-allow-write` が t なら書き換えるコマンドも（終了・API キーなどは常に閉じる。call-command で包んでも同じ）。`remote-enabled` で開くかを決める。撮影・検証では `NEM_SOCKET` を与えたときだけ。ほかの nem が生きて受けていれば奪わない
- **nem-mcp**（`Sources/nem-mcp`）: 標準入出力の MCP サーバー（JSON-RPC 1 行 1 メッセージ）。initialize・tools/list・tools/call を nem のソケットへ取り次ぐ。nem が起動していなければそう答える。`install.sh` が `~/.local/bin/nem-mcp` に置く
- Claude Code への登録: `claude mcp add nem -- ~/.local/bin/nem-mcp`

## AD-4 実装（S003・2026-11-28）

| 部品 | 場所 | 役 |
|---|---|---|
| `TerminalEmulator` | `NemCore/TerminalEmulator.swift` | xterm 互換の解析と画面（CSI の移動・消去・挿入削除・スクロール領域、SGR 16/256/フルカラー、代替画面、bracketed paste、アプリカーソル、DSR・DA・OSC 10/11 への返事、全角幅、履歴 5000 行） |
| `PTYProcess` | `NemCore/PTYProcess.swift` | forkpty でログインシェル（または `シェル -c コマンド`）を起動。出力はメインスレッドへ |
| `TerminalSession` | `NemCore/TerminalSession.swift` | 画面と履歴を普通のバッファへ写す（文字＋ text properties）。カーソル＝ポイント。キー → バイト列 |
| `Buffer.styles` | `NemCore/Buffer.swift` | 文字ごとの見た目（`StyleTable` の番号）。構文の色付けにも使う |
| コマンド | `NemCore/TerminalCommands.swift` | `terminal {command}`・`terminal-send-key {key}`・`terminal-send-string {text}`・`terminal-paste`・`terminal-interrupt`（C-c C-c）・`terminal-copy-mode`（C-c C-j）・`terminal-char-mode`（C-c C-k）・`terminal-screen`（画面を読む） |

- 性能: 骨格段階の `[Character]` のバッファは、`Buffer.styles` の導入などで差し替えた
- 確かめたこと（この Mac）: 利用者が実機のキーボードで Claude Code・agy を使い、色・レイアウト・日本語入力とも概ね問題なし（2026-11-28）。AI の自己検証: zsh（コマンド・日本語・色・`stty size`・終了）、Claude Code v2.1.332 の起動画面と日本語入力、Gemini CLI の信頼確認ダイアログ（OSC 11 に答えて明るい背景の配色になる）

## AD-5 状態（S004・2026-11-29）

| # | 実装 | 場所 |
|---|---|---|
| 2' | モードの基本の形（Emacs と同じ・2026-11-29「その形で進めて」）: fundamental-mode（根。親を書かなければ自動で）→ special-mode（読み取り専用。q・g〈revert-buffer。一覧は自分の読み直し方〉・SPC・DEL・< >・h）／ text-mode（.txt）／ prog-mode（C-x C-; / M-; でコメント）。dired・compilation・customize・help・completion-list は special-mode の子、c-mode は prog-mode の子。フックは親 → 子、最後に after-change-major-mode-hook。マイナーモードは バッファごと・全体（global）・自分で状態を答える（read-only-mode）の 3 種。実例: read-only-mode（C-x C-q）・auto-fill-mode | `NemCore/ModeBasics.swift`・`Modes.swift` |
| 3' | 色付けの広がり（Markdown のため・2026-11-29）: システムの色（`@link`・`@accent`・`@code-bg` など。外観に合わせる）、正規表現の組ごとの顔（`faces: {1: "markup", 2: "bold"}`）、先に当たった規則を優先（`exclusive`）、コードブロックの中を言語のモードの規則で色付けして背景を重ねる（`codeBlock`。行の状態に言語の番号を入れる）、`nem.highlight(code, lang)`（同じ規則で HTML に）。プレビューはモードの `preview`（JS で HTML を作る）を WebKit の窓に出し、打つと追従（`changeTick`） | `Highlight.swift`・`Preview.swift`・`Resources/scripts/markdown.js` |
| 1' | M-x customize（*Customize* のバッファ・⌘,）: 設定項目と顔を並べて変え、custom.json（顔は "@faces"）に保存。状態（既定・変更（未保存）・保存済み）を出す | `NemCore/Customize.swift` |
| 1 | 設定項目の登録簿（型・既定値・全体／バッファごと）。`set-option`・`get-option`・`describe-option`・`list-options`・`save-options`。読み込み順は 既定値 → `~/.nem/custom.json` → `~/.nem/init.js`。JS: `ne.defineOption`・`setOption`・`getOption`。コアの項目: `font-size`・`font-family`・`tab-width`・`indent-tabs-mode` | `NemCore/Options.swift` |
| 2 | メジャー／マイナーモードの登録簿・親子・キーの優先順位（ミニバッファ → 端末 → マイナー → メジャー → 親 → 全体）・ファイル名の表・モードを変えるとバッファごとの値を消す・フック（誤りを出したフックは外す）・TAB/RET/electric の字下げ（字下げの桁は JS、空白の書き換えは Swift）。JS: `ne.defineMajorMode`・`defineMinorMode`・`addHook` | `NemCore/Modes.swift` |
| 3 | 色付けの処理本体（行ごとの状態を持ち、見えている行まで付ける jit-lock。変更の行から付け直す）。規則は JS の宣言（コメント・文字列・キーワード・正規表現）で、定義の時点で正規表現を検める。顔は 16 色の番号（外観に合わせる）。JS: `ne.setFace` | `NemCore/Highlight.swift` |
| 同梱 | C 系のモード（c・c++・java・js・swift）を JS で | `Resources/scripts/c-family.js` → `nem.app/Contents/Resources/scripts/` |
| 8 | M-x compile: プロジェクトの根を探す・裏で走らせる・エラーの行へ飛ぶ処理は Swift。プロジェクトの種類と既定のコマンド（`nem.defineProjectType`）・場所の行の正規表現（compile は設定項目 `compilation-error-regexp`、grep は `grep-result-regexp`。受ける側は別）・`*compilation*`／`*grep*` の色付けの規則（`nem.setModeSyntax`）は JS（2026-11-30） | `NemCore/Compile.swift`・`Resources/scripts/project-types.js` |

速さ（release・この Mac・10,000 行の C）: 見える 60 行の初回 1.9ms、全行 63ms、1 打で 61 行を付け直して 1.3ms（1 コマ 16ms に収まる）。描画中に JS は呼ばない。

### 2026-11-30 の整理（実装の記録）

- JS へ移した: `siri`（`llm {provider: "apple"}` の派生。同梱の `ai-presets.js`）・`M-x llm` の指示（`llm-instructions`）・提供元ごとの既定モデル（`llm-default-models`）・compile と grep の出力の読み方と色付け・Survival Card の一覧（`nem.setSurvivalCard`）
- **保留**（利用者「実装を現状の仕様で作り始めてしまったので今変更すると混乱する D・E は後でやる」）: D 全体のキー割り当て・E 顔の既定（テーマ）
- コアのままでよいと判断: Dired・compilation・grep・help などの機能の処理の本体（名前付きコマンド）、外の口・端末・文字コード・資格情報の保管庫・LLM の API の形。機能のモードのキーの割り当てはコアに置かず JS の宣言（`bindings.js`。2026-12-03 に改めた。AD-1）
- AD-5 の界面 11 の ES modules、界面 6 の引数の宣言付き `defineCommand`、界面 12 の時間の上限は、現状では未実装（js-api の仕様の章の既知の問題を見る）

## 決定の原文（利用者の言葉）

architecture.md は決定の趣旨を中立な言葉で書く。原文は経緯の記録としてここに残す。

- **AD-1**（2026-11-28）: 「AI関係は疎通まで確認できたら後回し。基本的に後でこのエディターを操作するツールを定義してAPIからツールコールでエディターを操作できるようにする。アーキテクチャ上重要なことなので記録しておいて。」
- **AD-2**（2026-11-28）: 「キーボードマクロの実装もこれから行うが、AIが呼ぶツールとこのキーボードマクロが操作できるツールが同じであることが望ましい。従ってカーソル移動のようなプリミティブなものも全てツール定義することになる。」
- **AD-3**（2026-11-28・2026-11-29 実装「その形でAD-3を進めて」）: 「なるほど、neをMCPサーバーにするのはありかも、その場合のクライアントを外部に実装する感じね？そう言うことにして後回しにしておくと言うのはあり」
- **AD-4**（2026-11-28・確定。設計は「1A 2A 3A　全部推奨」）: 「バッファ管理が一つの肝なので決めておきたい。まずEmacsの特徴である、shellモードは必須。バッファ内でターミナルが動く。そしてそのなかでCLI版のCoding agentを動かしたい。」
- **AD-5**（2026-11-29・確定）: 「c-mode, java-modeのような言語モードはJSで作るべきだと思う。M-x siri のようなLLM呼び出しについて M-x ai のような一般呼び出しをコアで用意して、モデル派生をJSするなど変化の多いところをJSにすべきのような気もする。」→ 基準の提案に「その基準でOK、AD-5として記録して。」
- **AD-6**（2026-11-29・確定）: 「これで位置付けがクリアになってきました。直接ollamaなどからLLMを呼ぶのは汎用性が高いが、まともに使うにはJSなどでハーネスを作り込む必要がある。これをまともなコーディングエージェントに育てることはしない。まともなコーディングエージェントはNEのMCP経由で使うとより高度なことができる。…そして、第３の道としてterminalでcliのコーディングエージェントを使える。用途と趣味によって三つの道があるということになりますね」

AD-3 の経緯の検討（2026-11-28）:

- 「OS 連携を `../MacMCP` で済ませられないか」→ `docs/osdepend/os-integration.md` の大半は、ne 本体でしかできない（IME・作文ツール・VoiceOver・印刷など、ne のビューやプロセスの中で OS とやりとりするもの）か、ne の名義で OS に登録すべきもの（Finder から開く・サービス・Dock メニュー・URL・AppleScript）。別プロセスの MacMCP では代われない
- 「MacMCP を双方向に」→ MCP のサーバー→クライアント方向は sampling・elicitation・roots だけで、クライアントのツールを呼ぶ仕組みは無い。双方向にするなら、ne がサーバーになり、外がクライアントになる形になる（＝この決定）
- MacMCP を常駐アプリにして Siri・ショートカットの入口を持たせる案は、名義が MacMCP になり、Xcode が要るので見送り。必要になった時点で、nem の `.appex` プラグインにするか MacMCP 側にするかを決める
