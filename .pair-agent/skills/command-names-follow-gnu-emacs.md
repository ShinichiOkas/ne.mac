---
name: 名前は GNU Emacs に従う（コマンド・設定項目・顔・キー）
description: nem のコマンド・設定項目・顔の名前と既定のキーは、GNU Emacs に同じ働きのものがあれば同じにする。nem.win と仕様を揃える前提
type: process
maturity: confirmed
confirmed_by: 師匠
confirmed_at: 2026-12-01
scope: ne.mac
---
**師匠の言葉（原文 2026-12-01）**: 「まず仕様書を書き出してコミットしてもらえる？Windows側も並行しているので仕様を合わせたい。コマンドの名前はGNU Emacsに従うでよいかな」

- GNU Emacs に同じ働きのコマンド・変数・顔があれば同じ名前、既定のキーも同じ。nem 独自のものは docs/spec/commands.md §10 の付け方
- まだ合っていない名前は commands.md §10.1 に載せる。変えるときは両版で同時に（片方だけを変えない）

**Why:** 指の覚えと知識がそのまま通じる。nem.win と同じ名前にできる。
**How to apply:** 新しいコマンドを足す前に GNU Emacs の名前を確かめる。画面や操作を変えたら、仕様（docs/spec）を先に書き出してコミット・push する（nem.win が並行している）。
