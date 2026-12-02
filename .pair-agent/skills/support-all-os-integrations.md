---
name: macOS の OS・アプリ連携機能にはすべて対応する
description: ne.mac は Spotlight・Siri など macOS の基本的な連携機能に全部対応する。対応表は docs/osdepend/os-integration.md
type: process
maturity: confirmed
confirmed_by: 師匠
confirmed_at: 2026-11-28
occurrences: 1
scope: ne.mac
---
**師匠の宣言（原文 2026-11-28）**: 「Mac os Nativeという以上、spotlight, siri,などの基本的なOSとアプリの連携機能には全て対応する。」

- 「macOS ネイティブ」の意味には、OS の連携機能に乗ることが含まれる。描画が速いだけでは足りない
- 対応表 `docs/osdepend/os-integration.md` を正とし、機能を足したら状態を更新する
- 実装はネイティブ（[[core-hot-path-swift-declarations-and-cold-logic-js]]）。UI ファーストに従い、OS 側から見える口（メニュー・サービス・インテント）を先に出し、中身が無ければ「未実装」と答える

**How to apply:** 新しい機能を作るときに「OS の標準の口に乗せられないか」を先に見る（例: 検索→Spotlight、操作→App Intents、選択範囲→サービス）。
