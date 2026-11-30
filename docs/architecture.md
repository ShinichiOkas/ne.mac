# アーキテクチャ上の決定

> この文書の AD-1〜AD-6 は、nem.mac と nem.win の共通仕様の一部である（docs/spec/README.md「仕様の範囲」）。決定を変えたら docs/spec の該当の章も直す。

## AD-1 エディタの操作は「コマンド」という 1 つの面に集める（2026-11-28 師匠）

**師匠の言葉（原文）**: 「AI関係は疎通まで確認できたら後回し。基本的に後でこのエディターを操作するツールを定義してAPIからツールコールでエディターを操作できるようにする。アーキテクチャ上重要なことなので記録しておいて。」

### 目標（後で作る）
LLM API のツールコールで nem を操作する。エディタの操作をツールとして定義し、LLM がそれを呼んでバッファ・窓・ファイルを読み書きする。

### いまから守る制約
外から nem を操作する口は、どれも同じコマンドの面を通す。

```
            ┌───────────── 外からの操作の口 ─────────────┐
 キー入力   M-x   JS (ne.*)   AppleScript / URL   LLM ツールコール
    │        │        │              │                 │
    └────────┴────────┴──────┬───────┴─────────────────┘
                             ▼
                 Editor.commands（名前付きコマンドの登録簿）  ← 唯一の操作の面
                             ▼
                   NemCore（Buffer・Window・Layout …）
```

1. **機能はまずコマンドとして登録する。** キー・メニュー・JS・AppleScript・URL・LLM ツールは、登録簿のコマンドを名前で呼ぶだけ。口ごとに別の実装を持たない
2. **コマンドは対話なしでも呼べるようにする。** いまの `find-file` などはミニバッファで尋ねる。ツールコールでは引数を構造化して渡し、結果を構造化して返す必要がある。そこで、コマンドには「引数の宣言（名前・型・説明）」と「戻り値」を持たせる方向に育てる（対話版はその引数をミニバッファで集める薄い層にする）
3. **コマンドに説明（doc）を必ず付ける。** そのままツールの description になる
4. **読むための操作も揃える。** ツールでは見ることが要る（バッファの一覧・内容・ポイント・領域・窓の並び）。書く操作だけでなく、状態を返す操作をコマンドとして持つ
5. **非同期を前提にする。** LLM の応答待ちの間も編集は続く。位置は目印（Marker）で持ち、ツールの適用はメインスレッドで、取り消し 1 回で戻せる単位にする

### いまの状態
- AI（`M-x llm`・`M-x siri`・6 つの提供元）は疎通まで確認済み（2026-11-28）。**これ以上は後回し**
- **コマンド呼び出しの構造化は入った（2026-11-28 S002）**。仕組みは下の「実装」を見る

## AD-2 キーボードマクロと AI のツールは同じ操作の集合（2026-11-28 師匠）

**師匠の言葉（原文）**: 「キーボードマクロの実装もこれから行うが、AIが呼ぶツールとこのキーボードマクロが操作できるツールが同じであることが望ましい。従ってカーソル移動のようなプリミティブなものも全てツール定義することになる。」

### 決定
- **ツール ＝ コマンド**。AI が呼べる操作と、キーボードマクロが記録・再生する操作は、同じコマンドの集合である
- カーソル移動・1 文字挿入・削除・マーク設定のような**プリミティブも含め、すべてのコマンドをツールとして定義する**（引数の宣言・戻り値・doc を持つ）
- キーボードマクロは**キー列ではなく「コマンド名＋解決済みの引数」の列**として記録する。再生はその列を順に呼ぶ。同じ列を AI が組み立てて渡しても同じ結果になる

```
 キー入力 ──▶ キーマップ ──▶ コマンド呼び出し {name, args} ──▶ 実行
                                    │
                                    ├──▶ マクロの記録（{name, args} の列）── 再生 ──┐
                                    │                                             │
 LLM ツールコール {name, args} ─────┴─────────────────────────────────────────────┴──▶ 実行
```

### これで決まること（設計の帰結）
1. **AD-1 の「引数の宣言と戻り値」は、マクロの前提になる**（後回しにできない）。マクロを作る前に、コマンドの呼び出しを `{name, args}` で表せるようにする
2. **対話で集めた引数は、解決済みの値として記録する。** 例: `C-x C-f` でミニバッファに入力したパスは、`find-file {path: "..."}` として記録する。再生ではミニバッファを開かない
3. **文字入力もコマンド。** `self-insert-command {text: "あ"}`。IME で確定した文字列もこの形で記録する
4. **モードのある操作はコマンドに分解する。** インクリメンタル検索は、対話の途中経過ではなく、結果を `search-forward {string: "..."}` などの形で記録する（Emacs と同じ扱い）
5. **前置引数（C-u）は引数の一部にする。** `forward-char {count: 4}`
6. **マクロの記録・再生のコマンドそのもの**（`kmacro-start` など）は記録しない

### 状態
土台は入った（S002）。記録の口 `invocationObserver` が `{name, args}` を流し、`call` で再生すると同じ結果になることを selftest で確かめている。キーボードマクロの UI（C-x ( 、C-x )、C-x e）は未着手。

## 実装（S002・2026-11-28）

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

記録の規則:
- ミニバッファの中での操作（文字入力・RET）は記録しない。ミニバッファで集めた値は、そのコマンドの引数として記録する
- `M-x 名前` は、`execute-extended-command` ではなく、実行されたコマンドとして記録する
- インクリメンタル検索は `search-forward {string, count}` として記録する（count は C-s で進んだ回数＋1）
- 記録しないもの（recordable: false）: 状態を読むだけの操作、ミニバッファ・前置引数・C-g・M-x・isearch の入口・終了

### キーボードマクロ（2026-11-29）
- C-x ( / C-x ) / C-x e・F3 / F4。記録は `{コマンド名, 既定値でない引数}` の列（`Macros.swift`）。続けて打った文字は 1 つの `self-insert-command` にまとめる
- isearch は `search-forward` / `re-search-forward`、query-replace は応答の列ごと `query-replace {from, to, answers}` として記録され、再生で同じ結果になる
- `name-last-kbd-macro` で名前を付けると、そのままコマンドになり、`commandSchemas` に載る（AI のツール）

## AD-3 ne は MCP サーバーになる。クライアントは外に置く（2026-11-28 師匠・2026-11-29 実装「その形でAD-3を進めて」）

**師匠の言葉（原文）**: 「なるほど、neをMCPサーバーにするのはありかも、その場合のクライアントを外部に実装する感じね？そう言うことにして後回しにしておくと言うのはあり」

### 決定
- nem は自分のコマンドを **MCP のツールとして公開するサーバー**になる。ツール定義は `commandSchemas()`（AD-1・S002）をそのまま使う
- **クライアントは nem の外に実装する**（Claude Code・Claude Desktop・Mnemo・拡張した MacMCP など）。外の LLM から nem を操作できるようになる
- **後回し**。いま作らない

### 経緯（検討したこと）
- 「OS 連携を `../MacMCP` で済ませられないか」→ `docs/os-integration.md` の大半は、ne 本体でしかできない（IME・作文ツール・VoiceOver・印刷など、ne のビューやプロセスの中で OS とやりとりするもの）か、ne の名義で OS に登録すべきもの（Finder から開く・サービス・Dock メニュー・URL・AppleScript）。別プロセスの MacMCP では代われない
- 「MacMCP を双方向に」→ MCP のサーバー→クライアント方向は sampling・elicitation・roots だけで、クライアントのツールを呼ぶ仕組みは無い。双方向にするなら、ne がサーバーになり、外がクライアントになる形になる（＝この決定）
- MacMCP を常駐アプリにして Siri・ショートカットの入口を持たせる案は、名義が MacMCP になり、Xcode が要るので見送り。必要になった時点で、nem の `.appex` プラグインにするか MacMCP 側にするかを決める

### 作るときのメモ
- 外のクライアントから届くには、nem は常駐している側なので stdio ではなく待ち受けの口（Unix ドメインソケットか localhost の HTTP）が要る。stdio しか話せないクライアント向けには、つなぐだけの小さな中継の実行ファイルを置く
- 書き込み系のツールを外から呼ばせるときの承認は、nem の画面（ミニバッファ）で尋ねる
- MCP の実装はネイティブ（外部パッケージを入れない方針）

### 実装（2026-11-29）
- 師匠の問い「今開いてるneのバッファってあなたから参照できる？」から。推奨の形（ソケット＋ MCP・既定は読むだけ）に「その形でAD-3を進めて」
- **nem.app**（`NemCore/RemoteServer.swift`）: `~/.nem/nem.sock`（0600・ディレクトリ 0700）で 1 行 1 JSON を受ける。`{"command", "args"}` でコマンドを呼び、`{"method": "tools"}` で呼べるコマンドの宣言（commandSchemas）を返す。既定は読むだけの 25 コマンド（buffer-list・buffer-lines・search-lines・sleep-for など）。`remote-allow-write` が t なら書き換えるコマンドも（終了・API キーなどは常に閉じる。call-command で包んでも同じ）。`remote-enabled` で開くかを決める。撮影・検証では `NEM_SOCKET` を与えたときだけ。ほかの nem が生きて受けていれば奪わない
- **nem-mcp**（`Sources/nem-mcp`）: 標準入出力の MCP サーバー（JSON-RPC 1 行 1 メッセージ）。initialize・tools/list・tools/call を nem のソケットへ取り次ぐ。nem が起動していなければそう答える。`install.sh` が `~/.local/bin/nem-mcp` に置く
- Claude Code への登録: `claude mcp add nem -- ~/.local/bin/nem-mcp`

## AD-4 バッファの中でターミナルが動き、その中で Coding agent が動く（2026-11-28 師匠・確定）

**師匠の言葉（原文）**: 「バッファ管理が一つの肝なので決めておきたい。まずEmacsの特徴である、shellモードは必須。バッファ内でターミナルが動く。そしてそのなかでCLI版のCoding agentを動かしたい。」

### 要件（確定）
- シェルのモードは必須。**バッファの中でターミナルが動く**
- その中で **CLI 版の Coding agent**（Claude Code・Codex・Gemini CLI など）が動く

### 要件から決まること
- 行単位の comint（Emacs の shell-mode）では足りない。Coding agent は全画面の TUI（カーソル移動・256 色／フルカラー・生のキー入力・bracketed paste・窓の大きさの変更の通知・日本語の全角幅）を使うので、**xterm 互換の端末エミュレータ**（Emacs の vterm・term に当たるもの）が要る
- バッファは**プロセス（擬似端末 PTY）を持てる**ようにする。出力はメインスレッドで反映し、窓の大きさを端末の大きさとして伝える
- ターミナルの操作もコマンドにする（AD-1・AD-2）: 例 `terminal`（開く）、`terminal-send-string {text}`、`terminal-send-key {key}`、画面を読む操作。これで LLM のツールやマクロから Coding agent を操作できる
- 日本語 IME の確定文字列は端末へ UTF-8 で送る。未確定の文字列は端末のカーソル位置に表示する
- 性能: Coding agent は描き直しが多い。いまの `[Character]` のバッファ（骨格段階の仮置き）は差し替えが要る

### 設計（確定 2026-11-28 師匠「1A 2A 3A　全部推奨」）
1. **画面とバッファの関係: 端末の画面と履歴を、普通のバッファの文字列として映す**（vterm と同じ）。検索・領域・コピー・マクロ・LLM のツールが、そのまま端末の出力にも効く。そのためにバッファに色などの属性（text properties）を持たせる（構文の色付けにも使う）。端末の状態（セルの格子・カーソル・モード）は端末エミュレータが持ち、バッファはその写し
2. **端末エミュレータ: 自前のネイティブ実装**（外部パッケージを入れない方針どおり）。Coding agent が使う範囲（カーソル移動・SGR の色・消去・スクロール領域・代替画面・bracketed paste・窓の大きさ・全角幅）から作り、Claude Code などを実際に動かして足りないものを足す
3. **キーの行き先: ほぼ全部を端末へ**。エディタに残すのは C-x・M-x・⌘ だけ。C-c C-j でエディタ操作の状態（読み取り専用で移動・検索・コピー）に切り替え、C-c C-k で端末へ戻る（Emacs の term と同じ）

### 実装（S003・2026-11-28）
| 部品 | 場所 | 役 |
|---|---|---|
| `TerminalEmulator` | `NemCore/TerminalEmulator.swift` | xterm 互換の解析と画面（CSI の移動・消去・挿入削除・スクロール領域、SGR 16/256/フルカラー、代替画面、bracketed paste、アプリカーソル、DSR・DA・OSC 10/11 への返事、全角幅、履歴 5000 行） |
| `PTYProcess` | `NemCore/PTYProcess.swift` | forkpty でログインシェル（または `シェル -c コマンド`）を起動。出力はメインスレッドへ |
| `TerminalSession` | `NemCore/TerminalSession.swift` | 画面と履歴を普通のバッファへ写す（文字＋ text properties）。カーソル＝ポイント。キー → バイト列 |
| `Buffer.styles` | `NemCore/Buffer.swift` | 文字ごとの見た目（`StyleTable` の番号）。構文の色付けにも使う |
| コマンド | `NemCore/TerminalCommands.swift` | `terminal {command}`・`terminal-send-key {key}`・`terminal-send-string {text}`・`terminal-paste`・`terminal-interrupt`（C-c C-c）・`terminal-copy-mode`（C-c C-j）・`terminal-char-mode`（C-c C-k）・`terminal-screen`（画面を読む） |

確かめたこと（この Mac）: 師匠が実機のキーボードで Claude Code・agy を使い、色・レイアウト・日本語入力とも概ね問題なし（2026-11-28）。AI の自己検証: zsh（コマンド・日本語・色・`stty size`・終了）、Claude Code v2.1.332 の起動画面と日本語入力、Gemini CLI の信頼確認ダイアログ（OSC 11 に答えて明るい背景の配色になる）。

## AD-5 コアと JS の境界: 何度も走るものは Swift、宣言とたまにしか走らない処理は JS（2026-11-29 師匠・確定）

**師匠の言葉（原文）**: 「c-mode, java-modeのような言語モードはJSで作るべきだと思う。M-x siri のようなLLM呼び出しについて M-x ai のような一般呼び出しをコアで用意して、モデル派生をJSするなど変化の多いところをJSにすべきのような気もする。」→ 基準の提案に「その基準でOK、AD-5として記録して。」

2026-11-28 の方針「コア機能はすべて Swift、JS は利用者の拡張用だけ」を、この基準で**改める**。

### 決定（線を引く基準）
- **コア（Swift）＝仕組み**: 処理の本体と最小単位の操作、**一打ごと・描画ごとに走るもの**（描画・色付けの処理本体・キー入力・補完・検索）、OS・秘密の情報（API キー）・プロセスに触れるもの。軽快さはここで担保する
- **JS＝宣言と、たまにしか走らない処理**: 設定値、文法の規則・キーワード、キーの割り当て、テーマなどの**宣言（データ）**。インデントの計算（TAB・RET のときだけ）、利用者や同梱のコマンド、LLM のプロンプトの組み立てとモデルの使い分け、compile の出力の読み方などの**変化の多い方針**
- 基準は「機能かパラメータか」ではなく「何度も走るか」。パラメータだけを JS に出すと、モードや LLM の使い方を足すたびに Swift の改修と作り直しが要り、変化の多いところを JS に置く狙いが果たせない
- **nem.app に同梱する JS**（標準の言語モードなど）は配布物の一部だが、層としては拡張。利用者は同梱のモードと同じ API で自分のモードを書ける

### 界面（決めておくもの。customize の前に 0〜3）
| # | 界面 | コア（Swift） | JS |
|---|---|---|---|
| 1 | 設定項目（defcustom） | 型付きの登録簿（名前・型・既定値・説明・効く範囲: 全体／バッファごと／モードごと）、保存、読み込みの順序 | 項目の宣言、値の設定。customize の画面は JSON に書き、手書きの init.js が後から上書きする |
| 2 | モードの仕組み | メジャー／マイナーモードの登録簿、モードごとのキー割り当てと優先順位、フック、ファイル名 → モードの表、バッファごとの値 | 各モードの定義（c-mode・java-mode など） |
| 3 | 色付け・インデント | 色付けの処理本体（規則を行に当てる。差分で・まとめて） | 文法の**データ**を渡す。インデントの関数は JS でよい。描画のたびに JS を呼ばない。tree-sitter は外部依存になるので使わない |
| 4 | フック・事象 | 出す事象の一覧（変更の前後・開いた／保存した・モードに入った・コマンドの前後・何もしていない間のタイマー）、同期／非同期、JS の例外はそのフックだけを外してエディタは止めない | 事象を受ける |
| 5 | LLM | 通信・ストリーミング・キーチェーン・汎用の `M-x ai`・ツールコールを回す仕組み（AD-2 の `commandSchemas`）。**JS は API キーを読めない**（コアが差し込む） | プロンプトの雛形・プリセット・モデルの使い分け・派生のコマンド（`siri` は同梱の ai-presets.js が `llm {provider: "apple"}` の派生として定義。2026-11-30） |
| 6 | JS のコマンド | 引数の検査・記録の口 | `defineCommand` に引数と戻り値の宣言を持たせる（AD-1・AD-2: JS のコマンドも自動でマクロと AI のツールになる） |
| 7 | 補完の表 | 補完の処理本体 | 候補の出し方（`completingRead`） |
| 8 | プロセス | PTY・プロセスを起こす口 | 出力の読み方（compile・grep の飛び先） |
| 9 | 見た目 | face の名前付き登録簿・描画 | テーマ |
| 10 | モードライン・メニュー | 差し込み口 | 中身（後回し） |
| 11 | 読み込みと配置 | `~/.nem/` の構成、同梱（`nem.app/Contents/Resources/` 下）と利用者の分け方 | ES modules |
| 12 | 暴走対策・版 | JS の処理に時間の上限を設けて打ち切る | `ne.*` の API に版を付け、外部との契約として扱う |

### 2026-11-30 の整理（AD-5 を決める前からコアに残っていたもの）
- JS へ移した: `siri`（`llm {provider: "apple"}` の派生）・`M-x llm` の指示（`llm-instructions`）・提供元ごとの既定モデル（`llm-default-models`）・compile と grep の出力の読み方と色付け・Survival Card の一覧（`nem.setSurvivalCard`）
- **保留**（師匠「nem.winを現状の仕様で作り始めてしまったので今変更すると混乱するDEは後でやる」）: D 全体のキー割り当て・E 顔の既定（テーマ）
- コアのままでよいと判断: Dired・compilation・grep・help などの機能のモードとそのキー（処理の本体と一体）、外の口・端末・文字コード・キーチェーン・LLM の API の形

### 状態（S004・2026-11-29）
| # | 実装 | 場所 |
|---|---|---|
| 2' | モードの基本の形（Emacs と同じ・2026-11-29 師匠「その形で進めて」）: fundamental-mode（根。親を書かなければ自動で）→ special-mode（読み取り専用。q・g〈revert-buffer。一覧は自分の読み直し方〉・SPC・DEL・< >・h）／ text-mode（.txt）／ prog-mode（C-x C-; / M-; でコメント）。dired・compilation・customize・help・completion-list は special-mode の子、c-mode は prog-mode の子。フックは親 → 子、最後に after-change-major-mode-hook。マイナーモードは バッファごと・全体（global）・自分で状態を答える（read-only-mode）の 3 種。実例: read-only-mode（C-x C-q）・auto-fill-mode | `NemCore/ModeBasics.swift`・`Modes.swift` |
| 3' | 色付けの広がり（Markdown のため・2026-11-29）: システムの色（`@link`・`@accent`・`@code-bg` など。外観に合わせる）、正規表現の組ごとの顔（`faces: {1: "markup", 2: "bold"}`）、先に当たった規則を優先（`exclusive`）、コードブロックの中を言語のモードの規則で色付けして背景を重ねる（`codeBlock`。行の状態に言語の番号を入れる）、`nem.highlight(code, lang)`（同じ規則で HTML に）。プレビューはモードの `preview`（JS で HTML を作る）を WebKit の窓に出し、打つと追従（`changeTick`） | `Highlight.swift`・`Preview.swift`・`Resources/modes/markdown.js` |
| 1' | M-x customize（*Customize* のバッファ・⌘,）: 設定項目と顔を並べて変え、custom.json（顔は "@faces"）に保存。状態（既定・変更（未保存）・保存済み）を出す | `NemCore/Customize.swift` |
| 1 | 設定項目の登録簿（型・既定値・全体／バッファごと）。`set-option`・`get-option`・`describe-option`・`list-options`・`save-options`。読み込み順は 既定値 → `~/.nem/custom.json` → `~/.nem/init.js`。JS: `ne.defineOption`・`setOption`・`getOption`。コアの項目: `font-size`・`font-family`・`tab-width`・`indent-tabs-mode` | `NemCore/Options.swift` |
| 2 | メジャー／マイナーモードの登録簿・親子・キーの優先順位（ミニバッファ → 端末 → マイナー → メジャー → 親 → 全体）・ファイル名の表・モードを変えるとバッファごとの値を消す・フック（誤りを出したフックは外す）・TAB/RET/electric の字下げ（字下げの桁は JS、空白の書き換えは Swift）。JS: `ne.defineMajorMode`・`defineMinorMode`・`addHook` | `NemCore/Modes.swift` |
| 3 | 色付けの処理本体（行ごとの状態を持ち、見えている行まで付ける jit-lock。変更の行から付け直す）。規則は JS の宣言（コメント・文字列・キーワード・正規表現）で、定義の時点で正規表現を検める。顔は 16 色の番号（外観に合わせる）。JS: `ne.setFace` | `NemCore/Highlight.swift` |
| 同梱 | C 系のモード（c・c++・java・js・swift）を JS で | `Resources/modes/c-family.js` → `nem.app/Contents/Resources/modes/` |
| 8 | M-x compile: プロジェクトの根を探す・裏で走らせる・エラーの行へ飛ぶ処理は Swift。プロジェクトの種類と既定のコマンド（`nem.defineProjectType`）・場所の行の正規表現（compile は設定項目 `compilation-error-regexp`、grep は `grep-result-regexp`。受ける側は別）・`*compilation*`／`*grep*` の色付けの規則（`nem.setModeSyntax`）は JS（2026-11-30） | `NemCore/Compile.swift`・`Resources/modes/project-types.js` |

速さ（release・この Mac・10,000 行の C）: 見える 60 行の初回 1.9ms、全行 63ms、1 打で 61 行を付け直して 1.3ms（1 コマ 16ms に収まる）。描画中に JS は呼ばない。

## AD-6 AI を使う三つの道（2026-11-29 師匠・確定）

**師匠の言葉（原文）**: 「これで位置付けがクリアになってきました。直接ollamaなどからLLMを呼ぶのは汎用性が高いが、まともに使うにはJSなどでハーネスを作り込む必要がある。これをまともなコーディングエージェントに育てることはしない。まともなコーディングエージェントはNEのMCP経由で使うとより高度なことができる。…そして、第３の道としてterminalでcliのコーディングエージェントを使える。用途と趣味によって三つの道があるということになりますね」

| 道 | 中身 | 位置付け |
|---|---|---|
| ① `M-x ai`（nem の中のハーネス） | nem が Ollama などを直接呼び、コマンドをツールにする（AD-2。指示とツールの組は JS・AD-5） | 汎用・手軽。**本格的なコーディングエージェントには育てない**。作り込むなら利用者が JS で |
| ② 外のエージェント ＋ nem の MCP（AD-3） | Claude Code などが nem-mcp を通して起動中の nem を操作する | 本格的な・高度な作業はこちら。nem は利用者が見ている編集の場 |
| ③ nem の端末の中の CLI エージェント（AD-4） | バッファの中の端末で claude などを動かす | いつものエージェントを nem の中で |

**これで決まること**: ne が力を入れるのは「コマンドの集合（AD-1・AD-2）を良くすること」と「② の口（MCP・部分ごとの読み書き・確かめに使える読み取りのコマンド）」と「③ の端末」。① のハーネスは、壊れにくさ（誤りが見える・待てる・部分ごとに書ける）を保つ程度にとどめ、計画・記憶・長い作業の管理などの機能は足さない。
