# 適合の台本 `24-js-engine`（macOS の差分）

共通仕様は `docs/spec/conformance-js-engine.md`（台本は `docs/spec/conformance/24-js-engine.json`）。この文書は macOS の実装（JavaScriptCore）の差分だけを書く。

## 状態（2026-12-03）

台本と期待値は共通仕様に置いた（エンジン中立。決定は共通仕様の §2）。macOS の実装での通りは**未確認**。Windows の実装（別のエンジン）で通ることは確かめてある。

確かめる手順（nem.mac の issue に項目として起票）: `swift run nem-spec --conformance` で `24-js-engine` が通ること。外れた段は、共通仕様の決定（js-api §1.3 の入れ子・§3.0 の引数の型の変換・§1.2 の大域に無い名前）のとおりに実装を直す（コードの変更が要る。台本の期待値は書き換えない）。想定される外れ:

- 入れ子の内側の `async` の即時の失敗が null でなく誤りになる、または一番外が戻るときにエコーに出ない（段 2・3）。
- `typeof self`・`typeof name` など Web のページの大域が見える（段 9）。
- 引数の型の橋の端の値が例外になる（段 8・6・7）。

記録の結果は `swift run nem-spec --conformance --record` で確かめられるが、期待値の書き換えは共通仕様の決定と照らしてから行う。
