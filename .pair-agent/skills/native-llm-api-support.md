---
name: LLM API にネイティブ対応する（Ollama・Anthropic・OpenAI・Gemini・Grok）
description: ne.mac は主要な LLM API をネイティブ（URLSession 直呼び・外部 SDK なし）で持つ。端末内の Apple Intelligence は M-x siri
type: process
maturity: confirmed
confirmed_by: 師匠
confirmed_at: 2026-11-28
occurrences: 1
scope: ne.mac
---
**師匠の宣言（原文 2026-11-28）**: 「siri用のModelはあまり賢くないはずではあるので、高度な用途を考えるとこのエディタとしてLLM-APIにはネイティブ対応しておきたいところ。Ollama, Antropic, OpenAI, Gemini, Grok ぐらいはAPI対応しておくことにしましょう。」

- 実装は `Sources/NemAssist/LLM.swift`。提供元を足すときは `LLMProvider` に 1 つ足し、request/parse/listModels の 3 か所を埋める
- API キーはキーチェーン（service `app.nem.mac.llm`）。環境変数は予備（Finder 起動では引き継がれない）
- 検証: selftest で、クラウドは偽キーで各社の認証エラーまで届くこと、Ollama は実際の応答を確かめる（2026-11-28 実測: 4 社とも 401/400 を返し、Ollama は応答した）

**Why:** 端末内モデルは軽い用途向け。高度な用途には外部の強い LLM が要る。[[core-hot-path-swift-declarations-and-cold-logic-js]] により通信・キーチェーンはネイティブで持つ（プロンプトとモデルの使い分けは JS・AD-5）。
