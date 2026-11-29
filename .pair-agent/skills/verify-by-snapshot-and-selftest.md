---
name: ne.mac の確かめは selftest と撮影台本で自分で通す
description: CommandLineTools には XCTest/Swift Testing が無く Xcode はライセンス未同意。単体は nem-selftest、画面は NEM_SCRIPT+NEM_SNAPSHOT で撮って読む
type: process
maturity: draft
occurrences: 1（2026-11-28 S001）
---
- 単体: `swift run nem-selftest`（自前の check。失敗で終了コード 1）
- 画面: `scripts/snapshot.sh <台本.js> <out.png> [WxH]`。台本は `nem.keys("C-x 2")`・`nem.insert("...")` で操作を流す。GUI の権限なしで撮れる
- 撮った PNG は Read で読んで目視の代わりにする。師匠に見せる前に自分で通す

- 端末・Coding agent: 台本で `nem.call("terminal", {command: "claude"})` → `NEM_WAIT=12` で撮る。**問い合わせは送らない**（起動画面と入力欄だけ見る。費用を出さない）。シェルは `terminal-send-string` で先に打っておけば PTY に溜まる（JSC に setTimeout が無い）

**Why:** 師匠の宣言（2026-10-27）「確かめは AI が自分で通す」。この Mac の環境で XCTest が使えないことを S001 で実測した。
**How to apply:** 画面に関わる変更は台本を Tests/ui/ に足して撮る。未検証の項目（実キーボードの IME・Finder から開く）は報告に明記する。
