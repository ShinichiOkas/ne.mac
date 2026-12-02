# commands.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/commands.md` の各節が、どのソースに基づくかを示す。

## ## 1. 原則

- 根拠: docs/architecture.md AD-1・AD-2、Sources/NemCore/CommandSystem.swift

## ## 2. コマンドの構造

- 根拠: Sources/NemCore/CommandSystem.swift `Command`・`define`・`defineCommand`・`defineUnimplemented`、Value.swift `Param`

## ## 3. 値（Value）と型

- 根拠: Sources/NemCore/Value.swift

## ### 3.2 ツールの宣言（schema）

- 根拠: Sources/NemCore/CommandSystem.swift `schema`・`commandSchemas`

## ### 3.3 JSON の正規形 — 書き方の定義（この仕様の 1 か所）

- 根拠: Sources/NemCore/Value.swift `jsonString`、CommandSystem.swift `schema`、RemoteServer.swift `reply`、nem-mcp/main.swift、nem-spec/main.swift

## ## 4. 引数の検査

- 根拠: Sources/NemCore/CommandSystem.swift `validate`、nem-selftest「unknown arg rejected」「type checked」「required arg」

## ## 5. call と run（二つの呼び方）

- 根拠: Sources/NemCore/CommandSystem.swift `call`・`run`・`execute`、Editor.swift `handleKey`・`insertText`

## ### 5.1 違い

- 根拠: Sources/nem/AppDelegate.swift `runCommand`

## ## 6. 対話（interactive）

- 根拠: Sources/NemCore/CommandSystem.swift `run(_:prefix:)`、Builtins.swift `ask`・`prefixOrAsk`

## ## 7. 読み取り専用のバッファで拒むコマンド

- 根拠: Sources/NemCore/CommandSystem.swift `modifyingCommands`、Builtins.swift `yank`・`erase-buffer`、PartialEdit.swift、ShellCommand.swift

## ## 8. 未実装

- 根拠: Sources/NemCore/CommandSystem.swift `defineUnimplemented`・`execute`、Builtins.swift、nem-selftest「unimplemented answers」「unimplemented throws」

## ## 9. キーボードマクロ

- 根拠: Sources/NemCore/Macros.swift・Persist.swift・CommandSystem.swift `execute`・`emit`、ISearch.swift `isearchExit`、QueryReplace.swift `qrFinish`、nem-selftest「キーボードマクロ」の節

## ## 10. 名前の付け方の約束

- 根拠: Sources/NemCore 全体の命名、Sources/nem-mcp/main.swift `mcpName`

## ## 11. 主なコマンドの振る舞いと戻り値

- 根拠: Sources/NemCore/Builtins.swift・Frames.swift・PartialEdit.swift・Macros.swift・Persist.swift・Completion.swift・MinibufferHistory.swift、nem-selftest「バッファとミニバッファ」ほか

## 実装メモ（本文から移した、実装の内部名・現状の記述）

- §3.1: JSON の真偽値と数の区別は `CFBoolean` で行う（Sources/NemCore/Value.swift）。
- §3.3: registry.json の `/` のエスケープ（`\/`）は Foundation の JSONSerialization の既定。JSON 値の正規形は `Value.jsonString`、一覧は `commandSchemas`。ソケット・nem-mcp の 1 行の JSON は鍵の順を決めずに出す。
- §5.2: 本体から見る「対話で呼ばれたか」は `calledInteractively`、「直前のコマンド」は `lastCommand`。読み取り専用を一時的に外す仕組みは `withInhibitReadOnly`、中身の作り直しは `setText`。nem.win も同じ三つを用意する。
- §5.4: パスの基準は `expandPath`。§6.1: 対話の型は `ask`・`prefixOrAsk`。§9.2: 外の観測者は `invocationObserver`。§11.5: キーの選び方は `keysFor`（`resolveBinding` で引き直す。キー入力の処理は `handleKey`）。
- §9.3: 向きを替えた isearch の記録を再生すると、2 つ目の検索が前の位置にマークを置くため、マークは一致の向こうの端になる（nem.mac の現状。マークまで揃えるなら W-16 と一緒に）。§9.5 の「再生の中で直前のコマンドが変わらない」・§12 の項目 5・6 も nem.mac の現状（未決 W-16）。macros.json の名前の衝突（§9.6）は未決 W-21。
- §9.1・§9.3: 例の記録は nem-selftest で確かめている。
- §11.0: 戻り値の型は表 `Editor.returnTypes`（Sources/NemCore/CommandSystem.swift）で決める。表に無いコマンドは、`returns` が空なら `null`、あれば `any`。nem-selftest も全コマンドの戻り値を照らす。
- §12 の項目 8（古いコメント）: Sources/NemCore/Editor.swift の `stateDirectory` の説明が `~/.ne` のまま（改名前の名残。振る舞いには影響しない）。
- §11.2: 戻り値の例の `buffer-list` のパスは、実装では `/Users/a/src/main.c` のような絶対パスで返る。
- §8: UI ファースト（CLAUDE.md）に従い、口だけ先に作った。
- 以前（2026-11-29 より前）は `kill-word`・`backward-kill-word`・検索が負を 1 に、`self-insert-command`・`newline`・`open-line` が負を 0 にしていた（§2 の `count` の表）。
- §2 の `count` の表の根拠: Sources/NemCore/Builtins.swift・Commands.swift・RegexSearch.swift・EditingExtras.swift・Macros.swift・Frames.swift。
