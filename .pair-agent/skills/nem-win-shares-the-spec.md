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

## nem.win は着手済み（2026-11-30）

**師匠の言葉（原文 2026-11-30）**: 「ABCは推奨、DEは保留、Fは直す。nem.winを現状の仕様で作り始めてしまったので今変更すると混乱するDEは後でやる」

- nem.win は今の仕様を読んで作られている。外から見える形を変えるときは、`docs/spec/README.md`「変更の記録」に **nem.win が追うこと**を番号で書く
- 影響の大きい整理（D 全体のキー割り当て・E 顔の既定を JS へ）は保留。`platform.md` の保留の表が正。師匠が言うまで着手しない
- コアと JS の分け方を直すときは AD-5 の線で洗う（`siri` のように、決定の前の作りがコアに残りうる）
