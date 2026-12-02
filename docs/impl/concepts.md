# concepts.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/concepts.md` の各節が、どのソースに基づくかを示す。

## ## 1. 全体の形

- 根拠: Sources/NemCore/Editor.swift・Buffer.swift・Window.swift・Frames.swift

## ### 2.1 バッファの持つもの

- 根拠: Sources/NemCore/Buffer.swift

## ### 2.2 名前の規則

- 根拠: Sources/NemCore/Editor.swift `uniqueBufferName`・`createBuffer`・`findFile`、Builtins.swift `switch-to-buffer`・`save-buffer`・`write-file`

## ### 2.3 起動時のバッファ

- 根拠: Sources/NemCore/Editor.swift `init`

## ### 2.4 バッファの順序（最近使った順）

- 根拠: Sources/NemCore/Editor.swift `createBuffer`・`switchTo`・`otherBuffer`・`buryBuffer`・`killBuffer`

## ### 2.5 バッファを閉じる

- 根拠: Sources/NemCore/Editor.swift `killBuffer`、Builtins.swift `kill-buffer`

## ### 2.6 変更の印

- 根拠: Sources/NemCore/Buffer.swift `insert`・`delete`・`setText`、Editor.swift `save`、nem/FrameView.swift のモードライン

## ### 2.7 読み取り専用

- 根拠: Sources/NemCore/CommandSystem.swift `modifyingCommands`・`execute`、ModeBasics.swift `read-only-mode`、Modes.swift `setMajorMode`

## ### 2.8 カレントディレクトリ（default-directory）

- 根拠: Sources/NemCore/Buffer.swift `defaultDirectory`・`setFile`、Editor.swift `createBuffer`、Builtins.swift `expandPath`・`defaultDirectory()`・`cd`・`pwd`・`workingBuffer`

## ## 3. 位置（point の単位）

- 根拠: Sources/NemCore/Buffer.swift、RegexSearch.swift `RegexText`、nem-selftest「grapheme units」

## ### 3.2 範囲の外の位置

- 根拠: Sources/NemCore/Window.swift `goto`、Buffer.swift `clamp`、Builtins.swift `checkedRange`・`moveChars`

## ### 3.3 行と桁

- 根拠: Sources/NemCore/Buffer.swift `line(of:)`・`lineStart`・`lineEnd`・`column(of:)`、Builtins.swift `buffer-info`・`goto-line`、PartialEdit.swift `buffer-lines`

## ### 3.4 語

- 根拠: Sources/NemCore/Commands.swift `isWordChar`・`forwardWord`・`backwardWord`

## ### 3.5 目印（marker）

- 根拠: Sources/NemCore/Buffer.swift `Marker`・`insert`・`delete`

## ## 4. mark と領域

- 根拠: Sources/NemCore/Builtins.swift、Commands.swift `regionRange`、CommandSystem.swift `execute`、EditingExtras.swift、QueryReplace.swift

## ### 4.3 領域が有効でなくなる条件（必須）

- 根拠: Sources/nem/KeyTranslator.swift。Shift を残すのは `S-RET` と `<backtab>` だけ

## ## 5. kill ring

- 根拠: Sources/NemCore/Commands.swift `kill`、Builtins.swift `yank`・`kill-*`、EditingExtras.swift `yank-pop`、nem/AppDelegate.swift のクリップボード

## ## 6. 取り消し（undo）

- 根拠: Sources/NemCore/Buffer.swift `UndoRecord`・`undoBoundary`・`undoOnce`、CommandSystem.swift `execute`、Builtins.swift `undo`、PartialEdit.swift、Commands.swift `replaceRegionWithAssistant`

## ## 7. 窓（window）

- 根拠: Sources/NemCore/Window.swift、Editor.swift `splitWindow`・`deleteWindow`・`deleteOtherWindows`・`otherWindow`、Builtins.swift

## ## 8. フレーム（C-x 5）

- 根拠: Sources/NemCore/Frames.swift、Editor.swift
- 根拠: Sources/nem/AppDelegate.swift `windowShouldClose`
- 根拠: Sources/NemCore/Quit.swift `requestQuit`・`endKeyInteractions`

## ## 9. ミニバッファ

- 根拠: Sources/NemCore/Editor.swift `readString`・`exitMinibuffer`、Completion.swift、MinibufferHistory.swift、Builtins.swift

## ## 10. エコー領域とメッセージ

- 根拠: Sources/NemCore/Editor.swift `message`・`signal`・`handleKey`、Builtins.swift `current-message`

## ## 11. レジスタ

- 根拠: Sources/NemCore/EditingExtras.swift

## ## 12. 前置引数（C-u）

- 根拠: Sources/NemCore/CommandSystem.swift `consumePrefix`・`prefixHandleDigit`・`run`、Builtins.swift `universal-argument`・`digit-argument`・`negative-argument`

## ## 13. ナローイングは無い・部分編集

- 根拠: Sources/NemCore/PartialEdit.swift、Builtins.swift `checkedRange`

## 本文から移した実装の記述（OS 中立化で除いたもの。仕様ではない）

- §1: nem.mac は `Editor` に状態を集め、表示側（AppKit）はそれを読むだけ。中核（NemCore）は AppKit に依存しない。
- §2.4: `quit-window` の根拠: Sources/NemCore/Dired.swift `quit-window`。
- §2.5・§2.6・§11・§14: 現状の振る舞い（変更のあるバッファを閉じても確かめない・取り消しで変更の印が下りない・位置のレジスタが名前で覚える）は nem.mac の現状。揃える方向は W-16（nem.win の決定表）。
- §2.2・§4.2・§10: `*Messages*`・mark ring（`C-u C-SPC`）は nem.mac に無い。nem.win の W-20 は作らないとしていたが、2026-12-03 に取り下げ（追跡表 S-88）。
- §3.1: 位置の単位は Swift の `Character`。例は nem-selftest で確かめている。
- §3.3: 根拠 Sources/NemCore/Coding.swift。ファイルを経ない CRLF は Swift の `Character` が 1 つの書記素にするので、`Buffer.lineStarts` が `"\n"` と `"\r\n"` の両方で行を区切る。入口で LF に直すかは W-20。
- §3.5: 目印の例は nem-selftest「other window point shifts with insertion」。
- §4.3: shift-select は nem.mac に無い。
- §6.1: 例は nem-selftest「undo DELs」。
- §7.1: 窓の大きさは nem.mac では等分。
- §8: 終了を問う前の対話の終え方の追加は追跡表 S-17（以前の nem.mac で再現し、nem.win と同じに揃えた）。OS の終了の扱いは追跡表 S-18・nem.win の W-29。
- §9.1: ミニバッファは nem.mac ではフレームの下の 1 行。
