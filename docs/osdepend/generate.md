# generate（`nem.generate`）の macOS 差分

共通の規則は [docs/spec/generate.md](../spec/generate.md)。ここには macOS 実装の差分だけを書く。

## 端末内モデルの提供元（固有）

- 端末内モデルは Apple Intelligence。`Assistant.respond(prompt, instructions)` を**単発**で呼ぶ（ツールを持たない）。`messages` が `user` の発言 1 つの文章だけのときに使える。
- 表示名は `Siri`。複数回・ツール付きの要求は共通仕様の文（`未実装: apple のツールコール…`・`Siri: apple は 1 回きりの文章の生成だけです（messages は user の発言 1 つ）`）で棄却する。台本 `25-js-generate` はこの `Siri: …` の文を比べる。

## 作りの差分

- JS の Promise は JavaScriptCore の `JSValue(newPromiseIn:fromExecutor:)` で作り、`resolve`・`reject` を `JSManagedValue` で持つ。完了は main キューで `resolve.call(withArguments:)`。JavaScriptCore は API の呼び出しが戻るときにマイクロタスクを流すので、共通仕様の「入口が戻る前にマイクロタスクを流し切る」は自然に満たされる。解決の後に `editor.redisplayHandler?()` で描き直す（`setTimeout` のコールバックと同じ）。
- 取り消しは `URLSessionDataTask.cancel()`。`NSURLErrorCancelled` を `取り消されました` に読み替える。
- `sleep-for` の待ちの間の完了は、本体の `RunLoop.main.run` が完了のブロックを実行して届く。
- 偽の提供元（台本の `setup.llm`）は `FakeLLM`（`Sources/NemAssist/Generate.swift`）。実行器は送り口をこれに差し替え、本物の通信・キーチェーン・環境変数・利用者の LLM の設定に触れない。
- 要求の組み立て・応答の読み取りは `Sources/NemAssist/Generate.swift`。検査の 1〜5 は `Sources/NemScript/Scripting.swift` の `generateJS`（JS の値の細部が見える層）、6 以降は `Generate.swift`。
