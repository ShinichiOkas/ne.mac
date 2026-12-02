# 適合の台本 `24-js-engine`（macOS の差分）

共通仕様は `docs/spec/conformance-js-engine.md`。この文書は macOS の実装（JavaScriptCore）の差分だけを書く。

## 見立て（記録前・未測定）

- 入れ子の中の `async` の即時の失敗は、誤りにならず `null` が返り、後でエコーに出る（js-api §1.3 と食い違う見立て）。
- 入れ子の内側の失敗を外の JS が `catch` しても、エコーに `JS error: …` が残る。

記録の結果で確定する。nem.mac のコードの変更は要らない（台本はデータだけ）。記録は `swift run nem-spec --conformance --record`。
