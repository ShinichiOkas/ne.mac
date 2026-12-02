# keys.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/keys.md` の各節が、どのソースに基づくかを示す。

## ## 1. キーの書き方（キー名とキー列）

- 根拠: Sources/NemCore/Keymap.swift、Sources/nem/KeyTranslator.swift、Sources/NemCore/Editor.swift `handleKey`

## ## 2. OS のキーイベントからキー名への変換

- 根拠: Sources/nem/KeyTranslator.swift、Sources/nem/FrameView.swift `keyDown`・`bypassIME`・`doCommand(by:)`・`insertText`、Sources/nem/InputSource.swift

## ### 2.4 IME から来た確定文字列 — 必須

- 根拠: Sources/NemCore/Editor.swift `insertText(_:fromKey:)`

## ## 3. ⌘（Command）キーとメニュー

- 根拠: Sources/nem/KeyTranslator.swift、Sources/nem/AppDelegate.swift `buildMenu`

## ## 4. キーマップと引き順

- 根拠: Sources/NemCore/Keymap.swift、Sources/NemCore/Editor.swift `handleKey`、Sources/NemCore/Modes.swift `modeLookup`・`activeMinorModes`、Sources/NemCore/Commands.swift `installDefaultKeymap`、Sources/NemCore/TerminalCommands.swift

## ## 5. 前置きキーの途中表示

- 根拠: Sources/NemCore/Editor.swift `handleKey`、Sources/NemCore/CommandSystem.swift `prefixEcho`、Sources/NemCore/Builtins.swift `universal-argument` ほか

## ## 6. 端末のバッファでのキー（AD-4）

- 根拠: Sources/NemCore/Editor.swift `handleKey`・`insertText`、Sources/NemCore/TerminalCommands.swift、Sources/NemCore/TerminalSession.swift `bytes(forKey:appCursor:)`、Sources/NemCore/Builtins.swift `yank`

## ## 7. IME の制御

- 根拠: Sources/nem/FrameView.swift `keyDown`・`bypassIME`・`refresh`、Sources/nem/InputSource.swift、Sources/NemCore/Editor.swift `keySequencePending`・`wantsASCIIInput`、Sources/NemCore/Completion.swift、Sources/NemCore/Options.swift

## ## 8. C-g と C-h

- 根拠: Sources/NemCore/Builtins.swift `keyboard-quit`、Sources/NemCore/Editor.swift `handleKey`・`exitMinibuffer`、Sources/NemCore/Help.swift、Sources/NemCore/Commands.swift、docs/survival.md の決定〈CLAUDE.md〉

