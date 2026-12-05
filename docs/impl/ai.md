# ai.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/ai.md` の各節が、どのソースに基づくかを示す。

## ## 1. 提供元（provider）

- 根拠: Sources/NemAssist/LLM.swift

## ### 1.4 apple（Apple Intelligence・M-x siri が渡す先）

- 根拠: Sources/NemAssist/Assistant.swift

## ## 2. API キーの保管

- 根拠: Sources/NemAssist/LLM.swift `LLMSettings`

## ## 3. 設定（llm.*）

- 根拠: Sources/NemAssist/LLM.swift、Sources/nem/AppDelegate.swift `migrateFromOldName`

## ## 4. コマンド

- 根拠: Sources/NemCore/Commands.swift `replaceRegionWithAssistant`、Sources/NemCore/Builtins.swift、Sources/NemAssist/LLM.swift `install`、Sources/NemCore/CommandSystem.swift `modifyingCommands`

## ### 4.1 M-x llm・M-x siri — 領域を応答で置き換える

- 根拠: Sources/NemCore/Builtins.swift `llm`・Commands.swift `replaceRegionWithAssistant`、Resources/scripts/ai-presets.js `siri`

## ## 5. M-x ai — コマンドをツールにするエージェント

- 根拠: Sources/NemAssist/Agent.swift

## ## 6. AI の組（preset）

- 根拠: Sources/NemCore/AIPresets.swift、Sources/NemScript/Scripting.swift `defineAIPreset`、Resources/scripts/ai-presets.js

## ## 7. nem-agent（画面なしで M-x ai を走らせる）

- 根拠: Sources/nem-agent/main.swift

