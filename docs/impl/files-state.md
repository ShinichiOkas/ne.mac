# files-state.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/files-state.md` の各節が、どのソースに基づくかを示す。

### 1.1 場所（固有）

- 根拠: Sources/nem/AppDelegate.swift、Sources/NemCore/Persist.swift

### 1.2 中身の一覧

- 根拠: Sources/NemCore/Persist.swift `writeState`、Sources/NemCore/Value.swift `jsonString`

### 1.3 起動時の読み込みの順（必須）

- 根拠: Sources/nem/AppDelegate.swift `applicationDidFinishLaunching`、Sources/NemScript/Scripting.swift `loadStartup`・`startupReport`・`loadDirectory`、Sources/NemCore/Options.swift `defineOption`

### 1.4 `custom.json`（必須）

- 根拠: Sources/NemCore/Options.swift `saveCustomOptions`・`loadCustomOptions`、Sources/NemCore/Customize.swift `faceValue`・`faceStyle`・`parseColor`、Resources/scripts/grep.js、Sources/nem-selftest/main.swift「custom.json round trip」

### 1.5 `macros.json`（必須）

- 根拠: Sources/NemCore/Persist.swift、Sources/NemCore/Macros.swift、Sources/nem-selftest/main.swift「再起動しても残す」

### 1.6 `compile-commands.json`（必須）

- 根拠: Sources/NemCore/Compile.swift `compile`・`compileDefaults`、Sources/NemCore/Persist.swift

### 1.7 `history.json`（必須）

- 根拠: Sources/NemCore/MinibufferHistory.swift、Sources/NemCore/Persist.swift、Sources/nem-selftest/main.swift「ミニバッファの履歴を残す」

### 1.8 `nem.sock`（固有）

- 根拠: Sources/nem/AppDelegate.swift、Sources/NemCore/RemoteServer.swift

### 1.9 `~/.nem` の外にある状態（固有）

- 根拠: Sources/NemAssist/LLM.swift `LLMSettings`、Sources/nem/AppDelegate.swift `openWindow`

## 2. 旧い名前 `~/.ne` からの引き継ぎ（固有・macOS のみ）

- 根拠: Sources/nem/AppDelegate.swift `migrateFromOldName`、Sources/NemAssist/LLM.swift

### 3.1 バッファの中の表現（必須）

- 根拠: Sources/NemCore/Coding.swift

### 3.2 読むときの判定の順（必須）

- 根拠: Sources/NemCore/Coding.swift `FileCoding.decode`、Sources/nem-selftest/main.swift「detect cp932 + crlf」「bom stripped and remembered」

### 3.3 保存（必須）

- 根拠: Sources/NemCore/Editor.swift `save`、Sources/NemCore/Builtins.swift `save-buffer`・`write-file`、Sources/NemCore/Coding.swift `encode`

### 3.4 開く（必須）

- 根拠: Sources/NemCore/Editor.swift `findFile`、Sources/NemCore/Builtins.swift `find-file`

### 3.5 フック（必須）

- 根拠: Sources/NemCore/Modes.swift `runHooks`、Sources/NemScript/Scripting.swift の API の一覧

### 3.6 文字コードのコマンド（必須）

- 根拠: Sources/NemCore/Coding.swift `registerCodingCommands`・`revert`、Sources/nem-selftest/main.swift「C-x RET f cp932-dos」

### 4.1 開く要求の形（必須）

- 根拠: Sources/NemCore/ExternalOpen.swift、Sources/nem/AppDelegate.swift `application(_:open:)`・`openPending`

### 4.2 コマンド `nem`（起動用のコマンド）

- 根拠: scripts/nem-launcher.zsh、Sources/NemCore/ExternalOpen.swift `openRequests(fromArguments:cwd:)`、Sources/nem-selftest/main.swift「arguments with +line」

### 4.3 URL スキーム `nemac://`

- 根拠: Sources/NemCore/ExternalOpen.swift `openRequest(from:)`、Resources/Info.plist、install.sh、Sources/nem-selftest/main.swift「parse nemac URL」「only open is accepted」「relative path rejected」

### 4.4 AppleScript などの外部操作の口

- 根拠: Sources/NemCore/ExternalOpen.swift 冒頭の注記、docs/os-integration.md、Sources/ 全体の検索

### 5.1 macOS: `install.sh`（固有）

- 根拠: install.sh

### 5.2 Windows: `install.bat`（案・固有）

- 根拠: install.sh の対応、CLAUDE.md「exe のインストール先」「環境は install.bat で作る」

## 仕様から移した実装メモ（修正の履歴・現状）

- §1.1: 撮影以外の書き込みで権限を指定せずに作る点は参考。nem.mac は外の口（ソケット）を開くときと、旧い `~/.ne` から写すときにだけ権限 0700 で作る。`NEM_HOME` は 2026-12-02 に nem.mac にも足した（nem.win と同じ名前）。
- §1.4: `grep.js` が `grep-command` の既定値を変える件は 2026-11-29 に直した（以前は全体の値を変え、`save-options` で mac のパスが保存された）。
- §3.6: `describe-coding-system` の `name` を `set-buffer-file-coding-system` が受ける・BOM を `utf-8-with-signature` で付ける・`revert-buffer` が指定した文字コードだけを覚えて判定し直す（2026-11-29 に直した）。`revert-buffer` が保存の側の明示 coding を保つ（2026-11-30 に直した。以前は判定した値で上書きし、`set-buffer-file-coding-system` の指定が消えた）。
- §4.2: コマンドが nem を起動したときの `*scratch*` のカレントディレクトリは 2026-12-01 に直した（以前は `~/` になった）。

## 気になる点（ソースで見つけたもの。仕様にはしていない。仕様から移した）

1. （2026-11-29 に直した）grep-command が絶対パスで保存されえた → `grep.js` は既定値を変えるだけになり、custom.json に書かれない（§1.4）。`~/.cargo/bin/rg` の候補は `nem.fileExists` が `~` を展開して確かめ、値には `~` のまま入る（シェルが展開するので動く。Windows のシェルでは未決 W-11）。
2. **docs/os-integration.md が古い**: URL スキームを「`ne://open?path=...&line=` ⬜ 優先」としているが、実装は `nemac://` で済んでいる。AppleScript の行の `nem.app/Contents/MacOS/ne`・`ne.sdef` も旧い名前。
3. （2026-11-29 に直した）`describe-coding-system` の `name` を `set-buffer-file-coding-system` が受けず、BOM を付ける手段も無かった → `coding` が name をそのまま受け、`utf-8-with-signature` で BOM を付ける（§3.6）。
4. `revert-buffer-with-coding-system` の対話は `-dos`／`-unix` を受け付けるが、`eol` を捨てる（改行は読み直しで判定し直す）。
5. （2026-11-29 に直した）`revert-buffer` がいまの文字コードで読み直し、判定し直さなかった → Emacs と同じく、指定して読んだ文字コードだけを覚え、ほかは判定し直す（§3.6）。
6. アプリ本体を直接起動したとき、`-NSxxx YES` のようなフラグの値がファイルとして開かれる（selftest が意図として確かめている）。
7. （2026-11-29 に直した。66fbd44）install.sh の nem-mcp の手順が `&&` の連なりで失敗を見逃した → 手順を分け、`set -e` が効く。
8. （2026-11-30 に直した）`revert-buffer` が `set-buffer-file-coding-system` で指定した保存の文字コードを判定した値で上書きした → 保存の側の明示を読む側とは別に持ち、読み直しても保つ（§3.6）。
