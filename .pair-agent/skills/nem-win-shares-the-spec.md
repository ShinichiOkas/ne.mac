---
name: nem.win は同じコンセプトのネイティブ実装で、仕様は揃える
description: Windows ネイティブ版 nem.win を作る。移植ではないが、ツール名・振る舞い・コアと JS の界面・MCP の考え方など外から見える面は docs/spec で共通に仕様化して揃える
type: domain
maturity: confirmed
confirmed_by: 師匠
confirmed_at: 2026-11-29
scope: ne.mac（nem.win と共有）
---

**師匠の言葉（原文 2026-11-29）**: 「仕様書を完璧にまとめてください。目的はnem.winを作るためです。全く同じコンセプトでwindows native実装版を作ります。native実装なので移植ではないですが、仕様はできる限り揃えるという考えです。そのため内部のツール名称や振る舞い、コアとJSの界面、MCPの考え方など共通にすべきことを明確に仕様化してください。」

- 共通仕様は `docs/spec/`。正は nem.mac のソース（仕様は実装に合わせる。ただし食い違いがバグなら nem.mac を直す）
- 機械で揃える: `swift run nem-spec`（登録簿 registry.json）＋ `scripts/spec-diff.py`、振る舞いは `docs/spec/conformance/*.json` を `swift run nem-spec --conformance` で
- nem.mac を変えたら generated を作り直し、章を直す（CLAUDE.md の作業の約束）
- OS 固有の未決（W-1〜）は platform.md。師匠に推奨つきで聞く
