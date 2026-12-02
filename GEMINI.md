# ne.mac — プロジェクトの指示

macOS 専用・ネイティブの Emacs 系エディタ。名前は **nem**（2026-11-29 師匠の決定。旧名 ne は「ne, the nice editor」〈GPL・Homebrew にある〉とぶつかるため。条件は「2〜3 文字・左右の手で交互に打てる」。n〈右〉e〈左〉m〈右〉、native emacs）。GitHub のリポジトリは nem.mac（2026-11-29 師匠が改名）、手元のフォルダは ne.mac のまま。旧い ne の設定（~/.ne・UserDefaults・キーチェーン）は初回に引き継ぎ、JS の `ne.` は当面 `nem.` の別名。

方針（2026-11-28 師匠の決定）:

- **Swift + AppKit**（描画は CoreText で自前。SwiftUI は使わない）
- **拡張言語は JavaScript（JavaScriptCore）**。Elisp との互換は狙わない
- **コアと JS の境界は AD-5**（2026-11-29 師匠・confirmed。2026-11-28 の「コア機能はすべて Swift、JS は利用者の拡張用」を改めた）: 一打ごと・描画ごとに走るもの、処理の本体、OS・秘密・プロセスに触れるものは Swift。宣言（設定値・文法・キー割り当て・テーマ）と、たまにしか走らない変化の多い処理（言語モード・インデント・LLM のプロンプトとモデルの使い分け）は JS
- **macOS ネイティブとして、OS とアプリの連携機能（Spotlight・Siri など）にはすべて対応する**（2026-11-28 師匠の宣言・confirmed。一覧と状態は `docs/osdepend/os-integration.md`）
- **LLM API にはネイティブ対応する**: Ollama・Anthropic・OpenAI・Gemini・Grok（＋端末内の Apple Intelligence）。外部 SDK は使わず URLSession で直接呼ぶ。API キーはキーチェーン（2026-11-28 師匠の宣言・confirmed）
- 軽快・軽量・快速が第一。依存を増やさない（SwiftPM の外部パッケージは入れない）

## アーキテクチャの要（docs/architecture.md）

- **AD-1: エディタの操作は名前付きコマンドの登録簿に集める**（2026-11-28 師匠）。キー・M-x・JS・AppleScript/URL・将来の LLM ツールコールは、どれもコマンドを名前で呼ぶだけ。新機能はまずコマンドとして登録し、doc を付け、対話なしでも呼べる形を目指す（引数の宣言・戻り値は今後）
- **AD-2: キーボードマクロと AI のツールは同じコマンドの集合**（2026-11-28 師匠）。カーソル移動などのプリミティブも含め、全コマンドをツールとして定義する（引数の宣言・戻り値・doc）。マクロはキー列ではなく `{コマンド名, 解決済みの引数}` の列で記録する。したがってマクロの前に、コマンド呼び出しの構造化を入れる
- **AD-3: nem は MCP サーバーになり、クライアントは外に置く**（2026-11-28 師匠・2026-11-29 実装）。nem.app が `~/.nem/nem.sock` でコマンドを受け、`nem-mcp`（標準入出力の MCP）が取り次ぐ。既定は読むだけ（`remote-allow-write` で書き換えも）。OS → nem の連携は nem 本体に作る（MacMCP では代われない）
- **AD-4: バッファの中でターミナルが動き、その中で CLI の Coding agent が動く**（2026-11-28 師匠・要件確定）。設計確定: ①端末の画面を普通のバッファに映す（vterm 型・バッファに属性を持たせる） ②端末エミュレータは自前のネイティブ実装 ③キーはほぼ全部を端末へ（C-x・M-x・⌘ だけ残す。C-c C-j / C-c C-k で切り替え）
- **AD-5: コアと JS の境界は「何度も走るか」**（2026-11-29 師匠・確定）。Swift は仕組み（処理の本体・ホットパス・OS/秘密/プロセス）、JS は宣言とたまにしか走らない処理。界面の一覧（設定項目・モード・色付け・フック・LLM・JS コマンド ほか）は docs/architecture.md。customize の前に設定項目・モードの仕組み・色付けの分担を作る
- **AD-6: AI を使う三つの道**（2026-11-29 師匠・確定）: ① `M-x ai`（nem の中のハーネス。汎用・手軽。**本格的なコーディングエージェントには育てない**）／② 外のエージェント（Claude Code など）＋ nem の MCP（AD-3。本格的な作業はこちら）／③ nem の端末の中の CLI エージェント（AD-4）。力を入れるのはコマンドの集合・② の口・③ の端末

## 基本の操作（2026-11-29 師匠の決定）

- **「基本の Emacs 操作」は GNU Emacs Survival Card v31（GNU の refcards: https://www.gnu.org/software/emacs/refcards/ 。一時的に参考にしただけでリポジトリには置かない・2026-11-29 師匠）に載っている操作とキー**。対応状況は `docs/survival.md`。キーをカードと違えるときは師匠の判断を取る
- **カードの項目でも、Emacs の流儀が古くて今の流儀に合わないものは無理せず保留する**（2026-11-29 師匠。ispell は保留）。該当しそうなものは推奨つきの問いにして師匠が判断する
- カードと違える点（2026-11-29 師匠）: **C-h は DEL のまま、ヘルプの前置きは `<f1>`**／**Mail は基本から外す**／**正規表現は今の書き方（ICU）に統一し、Emacs 流は保留**／**文字コードは UTF-8・CP932、改行は LF・CRLF に対応**。保留した項目の一覧は docs/survival.md

## 作業の約束

- 作る順序は UI ファースト。キーやコマンドの口を先に作り、中身が無いものは `defineUnimplemented` で「未実装: 名前」と答えさせる
- `NemCore` は AppKit に依存させない（テストできる中核を保つ）
- **共通仕様 docs/spec を保つ**（2026-11-29 師匠: Windows ネイティブ版 nem.win を同じコンセプトで作る。移植ではないが仕様はできる限り揃える）。コマンド・引数・設定項目・モード・キーを変えたら `swift run nem-spec` で docs/spec/generated を作り直してコミットする（手で直さない）。振る舞いを変えたら該当の章を直し、`swift run nem-spec --conformance` を通す（台本の expect は `--record` で作り、目で確かめる）。結果がおかしければ台本でなく nem.mac を直す
- **版の番号**は根の `version.txt`（`大版.小版.修正番号`。docs/spec/features.md §22）。コア（Swift）を変えて nem.app を作り直して配るときだけ修正番号を上げ、`Resources/Info.plist`・`Sources/NemCore/Version.swift`・nem-mcp の `serverInfo.version` もそろえる（selftest が確かめる）。**JS だけの追加・更新では上げない**（2026-12-02 nem.win で師匠の決定）
- 変更したら `swift run nem-selftest` を通す。画面に関わる変更は `scripts/snapshot.sh` で撮って確かめる
- 環境は `./install.sh`（Mac 版の install.bat）。CommandLineTools だけでビルド・テストが通ること（Xcode のライセンスや XCTest に依存しない）
- **コアとプラグインの分離**（2026-11-28 師匠の決定・confirmed）: コア（`nem.app` 本体）は CommandLineTools だけでビルドできる範囲に限る。Xcode のツールチェーンが要る機能（App Intents による Siri・ショートカット・Spotlight アクションなど）は、`nem.app/Contents/PlugIns/` に入れる**プラグイン**（`.appex`）として別にビルドする。プラグインが無くてもコアは完全に動く
- プラグインは別プロセス。エディタの状態には触れず、コアが出す**外部操作の口**（AppleScript・URL スキーム。ネイティブ・CLT で作る）を呼ぶ薄いつなぎにとどめる。機能の本体は常にコア側に置く
- `CLAUDE.md` と `GEMINI.md` は同じ内容に保つ
- 区切りごとに commit して `origin`（GitHub `ShinichiOkas/nem.mac`）へ push する。作業の前に pull（2026-11-28 師匠: リモート決定）

## スプリントの現在地は作業ツリーごと

`.pair-agent/current/<鍵>-*.json`。鍵は `ホスト名 + git rev-parse --show-toplevel` の SHA-1 先頭 8 桁。
