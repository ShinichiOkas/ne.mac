---
name: ne.mac でコマンドを足すときの型
description: 新しいコマンドは Editor.define で、doc・引数の宣言・戻り値・記録の可否・対話の集め方を付けて定義する
type: process
maturity: draft
occurrences: 1（2026-11-28 S002）
scope: ne.mac
---
- `define(name, doc:, params:, returns:, recordable:, interactive:) { e, a in ...; return .null }`（`NemCore/Builtins.swift` が手本）
- 誤りは `throw EditorError(...)`。対話では signal に、`call` では呼び手に投げられる
- 繰り返す操作は `Param.count` を付ける（C-u が自動で入る）
- ミニバッファで尋ねる引数は `interactive: ask("param", { _ in "Prompt: " })`。body の中で readString しない（記録・ツールで呼べなくなる）
- 状態を読むだけの操作は `recordable: false`
- テスト: `call` での戻り値と、対話で操作したものを `invocationObserver` で記録して再生し同じになるか

**Why:** [[commands-are-the-single-operation-surface]]（AD-1・AD-2）。口ごとに実装を分けないため。
