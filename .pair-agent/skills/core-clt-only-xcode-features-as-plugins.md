---
name: コアは CLT だけでビルド、Xcode が要る機能はプラグインに分ける
description: nem.app 本体は CommandLineTools の範囲に限る。App Intents など Xcode 必須の機能は PlugIns/ の .appex として別ビルドし、コアの外部操作の口を呼ぶだけにする
type: process
maturity: confirmed
confirmed_by: 師匠
confirmed_at: 2026-11-28
occurrences: 1
scope: ne.mac
---
**師匠の決定（原文 2026-11-28）**: 「OK,では現在のコマンドラインだけでビルドが通るところは維持。コア機能の限界をXcodeのツールチェーンを使わない範囲に限定する。一方でプラグインとしてXcodeを用いた機能を入れられるという分離でどうか？」
（AI が「拡張は別プロセスなのでコアに外部操作の口〈AppleScript・URL〉を置き、プラグインはそれを呼ぶ薄いつなぎにする」と補って合意）

- コア: CommandLineTools だけでビルド・テスト。機能の本体はすべてここ（[[core-hot-path-swift-declarations-and-cold-logic-js]]）
- プラグイン: Xcode でビルドする `.appex`。無くてもコアは完全に動く
- 境界は「外部操作の口」。口はコアがネイティブで出す

**Why:** 「CLT だけでビルド」を守りつつ、[[support-all-os-integrations]] の Siri・ショートカットにも届くため。
**How to apply:** Xcode が要ると分かった機能は、まずコアの口で何ができるかを作り、Xcode でしか作れない最後の層だけをプラグインにする。
