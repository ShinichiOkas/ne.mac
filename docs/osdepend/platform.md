# platform.md の macOS 差分（nem.mac）

この文書は nem.mac が macOS で選んだ実装の具体である。共通仕様 [`docs/spec/platform.md`](../spec/platform.md) の「固有（実装が決める）の一覧」の各行に対応する。仕様ではなく、**macOS の差分だけ**を書く（Windows の差分は nem.win の `docs/osdepend/platform.md`）。節番号は仕様の章に合わせる。

## 1. 部品ごとの実装（macOS）

| 部品 | nem.mac（正） |
|---|---|
| 言語・UI | Swift ＋ AppKit（SwiftUI は使わない）。`NemCore` が AppKit に依存しない |
| 描画 | CoreText で自前 |
| 外観 | 動的な NSColor で明暗に追従。`named` 色（link・secondary・blue …）は表示側が決める |
| 既定のフォント | システムの等幅（`font-family` が空のとき） |
| JS エンジン | JavaScriptCore（OS 同梱） |
| キー入力 | NSEvent。Option＝Meta、⌘ はメニュー用 |
| OS 標準のショートカットの修飾 | ⌘ はキー名にならず、メニューのショートカットとしてだけ働く（メニュー項目はコマンドを名前で呼ぶ） |
| IME | NSTextInputClient。①前置きキー（ESC・C-x など）の直後の 1 打は IME を通さず、英字配列で物理キーを読む ②補完が英字だけのミニバッファ（M-x のコマンド名・設定項目の名前）の間は入力ソースを英字に切り替え、終わったら戻す（TIS） |
| クリップボード | NSPasteboard |
| ごみ箱相当 | `FileManager.trashItem` |
| 資格情報の保管庫（API キー） | キーチェーン。サービス `app.nem.mac.llm`、アカウントは提供元の名前（`anthropic` など） |
| LLM の設定の置き場 | UserDefaults（`llm.provider`・`llm.model.<提供元>`・`llm.ollama.host`） |
| 状態の置き場 | `~/.nem`（旧 `~/.ne` から初回に引き継ぐ） |
| 外部操作の口 | Unix ソケット `~/.nem/nem.sock`（パーミッション 0600） |
| 端末（PTY） | openpty＋fork。`TERM=xterm-256color`・`COLORTERM=truecolor` |
| 既定のシェル | `$SHELL`（無ければ `/bin/zsh`）。M-!・M-|・compile・grep は `$SHELL -l -c` で `TERM=dumb`。端末・`M-! … &` は `$SHELL`（コマンド行は `-c` へそのまま） |
| grep | 外の `grep`（`grep-command` の既定 `grep -rnHI --exclude-dir=.git -e`） |
| 起動の口 | ランチャー `~/.local/bin/nem`（zsh）→ URL `nemac://open?path=&line=` → 起動中のアプリへ |
| URL スキーム | `nemac://open?path=…&line=…`（CFBundleURLTypes） |
| インストール | `./install.sh` が `nem.app`（/Applications か ~/Applications）・`nem`・`nem-mcp`（~/.local/bin）を置く |
| プラグイン | Xcode が要る機能は `.appex`（App Intents など）。コアは CommandLineTools だけでビルドする |
| 端末内の AI | 提供元 `apple`（Apple Intelligence・FoundationModels）。`M-x siri` は同梱の JS の派生（`llm {provider: "apple"}`）で、どの実装にも共通 |
| OS 連携 | `docs/os-integration.md`（Spotlight・Siri・Finder・Dock …） |
| 自己検査 | `swift run nem-selftest`（536 件）・`scripts/snapshot.sh`（撮影） |

## 2. パスの書き方（macOS）

- `~` は利用者のホームに展開する。
- バッファ名・モードラインに出すパスは、ホームの下なら `~` で始めて短く書く（`abbreviatingWithTildeInPath`）。
- 区切りは `/`。

## 3. 改行と文字コードの既定（macOS）

差分なし（仕様どおり UTF-8・LF）。

## 4. 未決の判断との関係（macOS 側）

nem.mac は基準の実装なので、W-1〜W-23 のうち nem.mac 側で決めて直す約束になっているもの（Emacs に寄せる直しなど）だけが残る。判断の表の本体は nem.win の `docs/osdepend/platform.md` にある。nem.mac 側の主な約束:

- W-3: 当面は UserDefaults のまま（両実装とも状態の置き場の `llm.json` へ寄せるかは未決）
- W-6: URL スキームの名前 `nemac:` を残す（macOS 由来だが改名で壊すほどの益が無い）
- W-7・W-18: 提供元 `apple` は端末内モデルで生成する。共通の名前 `local-os` を `apple` の別名として受ける（決定済み・共通仕様 ai.md §1。nem.mac は未実装で、nem.mac の issue に追従を起票）
- W-9: 同梱の JS `Resources/scripts/*.js` は nem.mac が持つ正。OS で違う中身は `nem.platform` の分岐としてこのファイルの中に置く
- W-13: ICU と Unicode の版は OS のものを使い、版は揃えない
- W-14: CP932 の変換表は `CFStringEncoding` の windows-31j。実装間の食い違う字は台本 16 に足して確かめる
- W-16: 既知の「現状」（取り消しで modified を下ろさない・位置のレジスタがバッファを名前で覚える・`kill-buffer` が確かめない ほか）は、すべて Emacs に寄せて nem.mac を直す。仕様は共通仕様（`docs/spec/`）で、nem.mac の現状は基準ではない（nem.mac の実装も逸脱でありうる。2026-12-03 に「直すまでは nem.mac の現状が基準」を撤回）
- W-20・W-21・W-22: 細かい取り決めは仕様の各章と台本が正（Ctrl+Shift+文字は mac では Shift を文字に畳む）
