# ne.mac — プロジェクトの指示

macOS 専用・ネイティブの Emacs 系エディタ。方針（2026-11-28 師匠の決定）:

- **Swift + AppKit**（描画は CoreText で自前。SwiftUI は使わない）
- **拡張言語は JavaScript（JavaScriptCore）**。Elisp との互換は狙わない
- **コアと JS の境界は AD-5**（2026-11-29 師匠・confirmed。2026-11-28 の「コア機能はすべて Swift、JS は利用者の拡張用」を改めた）: 一打ごと・描画ごとに走るもの、処理の本体、OS・秘密・プロセスに触れるものは Swift。宣言（設定値・文法・キー割り当て・テーマ）と、たまにしか走らない変化の多い処理（言語モード・インデント・LLM のプロンプトとモデルの使い分け）は JS
- **macOS ネイティブとして、OS とアプリの連携機能（Spotlight・Siri など）にはすべて対応する**（2026-11-28 師匠の宣言・confirmed。一覧と状態は `docs/os-integration.md`）
- **LLM API にはネイティブ対応する**: Ollama・Anthropic・OpenAI・Gemini・Grok（＋端末内の Apple Intelligence）。外部 SDK は使わず URLSession で直接呼ぶ。API キーはキーチェーン（2026-11-28 師匠の宣言・confirmed）
- 軽快・軽量・快速が第一。依存を増やさない（SwiftPM の外部パッケージは入れない）

## アーキテクチャの要（docs/architecture.md）

- **AD-1: エディタの操作は名前付きコマンドの登録簿に集める**（2026-11-28 師匠）。キー・M-x・JS・AppleScript/URL・将来の LLM ツールコールは、どれもコマンドを名前で呼ぶだけ。新機能はまずコマンドとして登録し、doc を付け、対話なしでも呼べる形を目指す（引数の宣言・戻り値は今後）
- **AD-2: キーボードマクロと AI のツールは同じコマンドの集合**（2026-11-28 師匠）。カーソル移動などのプリミティブも含め、全コマンドをツールとして定義する（引数の宣言・戻り値・doc）。マクロはキー列ではなく `{コマンド名, 解決済みの引数}` の列で記録する。したがってマクロの前に、コマンド呼び出しの構造化を入れる
- **AD-3: ne は MCP サーバーになり、クライアントは外に置く**（2026-11-28 師匠・**後回し**）。OS → ne の連携は ne 本体に作る（MacMCP では代われない）
- **AD-4: バッファの中でターミナルが動き、その中で CLI の Coding agent が動く**（2026-11-28 師匠・要件確定）。設計確定: ①端末の画面を普通のバッファに映す（vterm 型・バッファに属性を持たせる） ②端末エミュレータは自前のネイティブ実装 ③キーはほぼ全部を端末へ（C-x・M-x・⌘ だけ残す。C-c C-j / C-c C-k で切り替え）
- **AD-5: コアと JS の境界は「何度も走るか」**（2026-11-29 師匠・確定）。Swift は仕組み（処理の本体・ホットパス・OS/秘密/プロセス）、JS は宣言とたまにしか走らない処理。界面の一覧（設定項目・モード・色付け・フック・LLM・JS コマンド ほか）は docs/architecture.md。customize の前に設定項目・モードの仕組み・色付けの分担を作る
- AI 関係は疎通まで確認済み。**当面これ以上は進めない**（師匠 2026-11-28「AI関係は疎通まで確認できたら後回し」）

## 基本の操作（2026-11-29 師匠の決定）

- **「基本の Emacs 操作」は `docs/survival.pdf`（GNU Emacs Survival Card v31）に載っている操作とキー**。対応状況は `docs/survival.md`。キーをカードと違えるときは師匠の判断を取る

## 作業の約束

- 作る順序は UI ファースト。キーやコマンドの口を先に作り、中身が無いものは `defineUnimplemented` で「未実装: 名前」と答えさせる
- `NECore` は AppKit に依存させない（テストできる中核を保つ）
- 変更したら `swift run ne-selftest` を通す。画面に関わる変更は `scripts/snapshot.sh` で撮って確かめる
- 環境は `./install.sh`（Mac 版の install.bat）。CommandLineTools だけでビルド・テストが通ること（Xcode のライセンスや XCTest に依存しない）
- **コアとプラグインの分離**（2026-11-28 師匠の決定・confirmed）: コア（`ne.app` 本体）は CommandLineTools だけでビルドできる範囲に限る。Xcode のツールチェーンが要る機能（App Intents による Siri・ショートカット・Spotlight アクションなど）は、`ne.app/Contents/PlugIns/` に入れる**プラグイン**（`.appex`）として別にビルドする。プラグインが無くてもコアは完全に動く
- プラグインは別プロセス。エディタの状態には触れず、コアが出す**外部操作の口**（AppleScript・URL スキーム。ネイティブ・CLT で作る）を呼ぶ薄いつなぎにとどめる。機能の本体は常にコア側に置く
- `CLAUDE.md` と `GEMINI.md` は同じ内容に保つ
- 区切りごとに commit して `origin`（GitHub `ne.mac`）へ push する。作業の前に pull（2026-11-28 師匠: リモート決定）

## スプリントの現在地は作業ツリーごと

`.pair-agent/current/<鍵>-*.json`。鍵は `ホスト名 + git rev-parse --show-toplevel` の SHA-1 先頭 8 桁。
