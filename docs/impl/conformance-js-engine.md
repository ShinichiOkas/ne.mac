# 適合の台本 `24-js-engine`（実装メモ）

共通仕様は `docs/spec/conformance-js-engine.md`。仕様ではない根拠のソースと実装の現状。

- 色付けの区間は中核の規則（Highlight.swift:288-355 の 1 回目の走査 → patterns の順、:276-286 のコードブロックの重ね）だけで決まる。顔の既定は :99-122。
- 普通のバッファは桁の格子でなく、CoreText の字形の幅で置く（折り返し無し・横のスクロール無し）。
- プレビューの HTML は markdown.js の `preview(text, dir)` の戻り値そのまま（Preview.swift:46-56）。
- タイマーの順と `load-file` がタイマーを止めることは Scripting.swift:63・:384-399 で決まる。
- JS のコマンドの returns が空だと returnType が `null` になり、文字列を返すと実行器の戻り値の検査（Conformance.swift:97）に落ちる。`call-command` は returnType が `any`（CommandSystem.swift:309・:329）。selftest :1785 と同じく、`call-command` から呼んでも JS の入口は一番外のまま。
