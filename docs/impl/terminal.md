# terminal.md の実装メモ（nem.mac）

この文書は実装メモである（仕様ではない）。`docs/spec/terminal.md` の各節が、どのソースに基づくか、実装の現状（直した履歴・実測）を記す。

## 根拠のソース

### 1. 位置づけ

- 根拠: docs/architecture.md の AD-4・AD-6、Sources/NemCore/TerminalSession.swift

### 2. M-x terminal / M-x shell

- 根拠: Sources/NemCore/TerminalCommands.swift、Sources/NemCore/EditingExtras.swift、Sources/NemCore/ShellCommand.swift、Sources/NemCore/TerminalSession.swift、Sources/NemCore/Editor.swift

### 3. 端末エミュレータが対応する制御列

- 根拠: Sources/NemCore/TerminalEmulator.swift、Sources/nem-selftest/main.swift の「端末エミュレータ（AD-4）」

### 4. 画面からバッファへの写し方

- 根拠: Sources/NemCore/TerminalSession.swift の project()、Sources/NemCore/TerminalEmulator.swift の text(of:)

### 5. 端末のバッファの性質

- 根拠: Sources/NemCore/TerminalCommands.swift、Sources/NemCore/ModeBasics.swift、Sources/nem/FrameView.swift、Sources/NemCore/Highlight.swift、Sources/NemCore/CommandSystem.swift

### 6. char モードと copy モード

- 根拠: Sources/NemCore/Editor.swift の handleKey・insertText、Sources/NemCore/TerminalCommands.swift、docs/spec/generated/keys.md の「端末（char モード）」

### 7. キーから送るバイト列

- 根拠: Sources/NemCore/TerminalSession.swift の bytes(forKey:appCursor:)、Sources/nem/KeyTranslator.swift、Sources/nem-selftest/main.swift

### 8. マウス

- 根拠: Sources/NemCore/TerminalEmulator.swift の mouseBytes、Sources/NemCore/TerminalCommands.swift、Sources/nem/FrameView.swift、Sources/nem-selftest/main.swift

### 9. 画面を読む: `terminal-screen`

- 根拠: Sources/NemCore/TerminalCommands.swift、Sources/NemCore/RemoteServer.swift

### 10. 窓の大きさと端末の大きさ

- 根拠: Sources/NemCore/TerminalCommands.swift の syncTerminalSizes、Sources/NemCore/TerminalSession.swift の resize、Sources/NemCore/PTYProcess.swift、Sources/nem/FrameView.swift、Sources/nem-selftest/main.swift

### 11. 性能の目標

- 根拠: Sources/nem-bench/main.swift、Sources/nem-selftest/main.swift、.pair-agent/sprints/S003.json、README.md

### 付録: 根拠のファイル（旧・仕様の付録）

- Sources/NemCore/TerminalEmulator.swift — 解析器・画面・SGR・幅・マウスの符号化
- Sources/NemCore/TerminalSession.swift — 起動・環境変数・写し・貼り付け・キー → バイト列
- Sources/NemCore/PTYProcess.swift — forkpty・読み書き・TIOCSWINSZ・SIGHUP
- Sources/NemCore/TerminalCommands.swift — コマンドと `terminal` キーマップ・大きさの追従
- Sources/NemCore/Editor.swift — char モードのキーの行き先・バッファ名の重複回避・kill-buffer
- Sources/NemCore/EditingExtras.swift・ShellCommand.swift・Builtins.swift・ModeBasics.swift — `shell`・`M-! &`・`yank`・`read-only-mode`
- Sources/nem/FrameView.swift・KeyTranslator.swift・AppDelegate.swift — 描画・マウス・キーの表記・色・メニュー
- Sources/nem-bench/main.swift・Sources/nem-selftest/main.swift — 性能と検査
- docs/architecture.md — AD-4

## 実装の現状（直した履歴）

- §2.4: 2026-11-29 に直した。以前はコマンド文字列全体を `'…'` で囲んでいたので、空白を含むコマンドは `command not found: claude --resume` で失敗した。検査・計測用の口 `openTerminal(command: [String])`（Swift）は、要素をそれぞれシェルの単引用（`'` は `'\''`）で囲み、空白でつないでコマンド行にする。
- §2.7: 2026-11-29 に直した。以前はシグナルで終わっても `[Process exited 0]` と出た。
- §4.2: 2026-11-29 に直した。以前は画面の部分にあるポイント・マークが写しのたびに画面の頭へ寄せられ、出力の続く TUI を copy モードで選ぶと領域が崩れた。
- §4.4: 2026-11-29 に直した。nem.mac はエミュレータが「履歴を消した回数」を数え、写しはそれが変わったら 0 行目から全部書き直す。以前は ED 3 の直後の 1 回の写しで古い履歴の行が残り、ポイントが古い履歴の中に置かれえた。
- §4.5: nem.mac は見た目の組を表（`StyleTable`）に登録して番号（UInt32。0 = 既定）で持つ。
- §7.1: 2026-11-29 に足した。以前は Shift が落ちて素の矢印が送られた。
- §7.2: 名前キー・修飾つきの名前キー・F1〜F12・Insert は 2026-11-29 に足した（`infocmp -x xterm-256color` の kf1〜kf12・kich1・kLFT などと同じ列）。`<` で始まる名前の扱いは 2026-12-01 に直した。以前は `<` で始まる名前をすべて名前キーとみなし、char モードの `M-<` が端末へ届かなかった。
- §7.6: 2026-11-29 に直した。以前は 0.5ms ずつ待って 2000 回（約 1 秒）書けなければ、大きな貼り付けの残りを黙って捨てていた。nem.mac は書き込みを入出力のキュー（読み取りと同じ直列のキュー）に回し、`EAGAIN` なら書き込み可能の知らせ（DispatchSourceWrite）を待って続きを書く。
- §8.3: nem.mac は 1003 の `move` を表示側から送っていない（マウスの移動を拾っていない）。中ボタンのドラッグも送っていない。
- §8.4: 2026-11-29 に直した。以前の当たり判定は「U+1100 以上なら 2 マス」の近似で、`─`・`→` などの記号でずれた。
- §3.6: 既定の前景・背景は `textColor`・`textBackgroundColor` から取る。
- §13: 端末のシェルを変える設定項目は無い（`SHELL` 固定）。

## §11 の実測（nem.mac）

測った機械: Apple M1・macOS 27.2.1。測り方: `swift run -c release nem-bench`。release ビルド。窓を 50 行 × 120 桁として `terminal {command}` を開き、`[Process exited` がバッファに出るまでの時間。ログインシェルの起動時間を含む。

| 場面 | 内容 | 記録（S003・2026-11-28・この Mac） | この章を書くときの実測（2026-11-29・この Mac） |
|---|---|---|---|
| スクロール | `seq 1 200000` | 0.49 秒（写しをまとめる前は 23.5 秒） | 0.66 秒（描き直しの依頼 9 回） |
| 全画面の描き直し | awk で `ESC[H ESC[2J` ＋ 40 行を 5000 回（約 14MB） | 0.77 秒（前 24.5 秒） | 1.10 秒（7 回） |
| 色つきの日本語 | SGR 30–37 ＋ 日本語の行を 5 万行 | 0.38 秒（前 116.8 秒） | 0.48 秒（4 回） |

2026-11-29 の実測は、ほかの作業がビルドを並行して走らせている中での 1 回。描画（画面への表示）は含まない: bench は再描画の依頼を数えるだけ。

必須の下限: 40 行 × 100 桁で `seq 1 50000` の全出力が届き（最後の行 `50000` と `[Process exited 0]`）、15 秒未満。再描画の依頼が 2000 回未満（nem.mac の自己検査の項目）。
