# ai.md の macOS 差分

この文書は nem.mac（macOS）だけの差分を書く。共通仕様は `docs/spec/ai.md`。節番号はそちらに合わせる。

## 状態の置き場

- 状態の置き場は `~/.nem`。`init.js`・`custom.json` などはここに置く（`docs/spec/ai.md` §6.1・§7）。

## §1.1・§1.4 提供元 `apple`（端末内モデル）

- `apple` の中身は、端末内の Apple Intelligence。HTTP は使わない。
- Siri には文章を渡して答えを受け取る公開 API が無いので、Siri と同じ Apple Intelligence の**端末内モデル**（FoundationModels の `SystemLanguageModel.default`・`LanguageModelSession(instructions:)`）を使う。**macOS 26 以降**が要る。
- 使えないときの誤り（文言）: `Apple Intelligence が使えません（<理由>）`／`Apple Intelligence には macOS 26 以降が必要です`。
- 表示名（§4.1）: `apple` → `Siri`。
- `siri` コマンドは同梱の JS（`Resources/scripts/ai-presets.js`）が `nem.defineCommand("siri", …)` で定義する派生で、中身は `nem.call("llm", {provider: "apple"})` だけ。コアには書かない（2026-11-30 に Swift から JS へ移した）。コマンドの説明は「領域を端末内の AI（Apple Intelligence）に渡し、応答で置き換える」。

## §2 API キーの保管（Keychain）

### §2.1 探す順

1. キーチェーンの `サービス = app.nem.mac.llm`・`アカウント = 提供元の名前`。
2. 旧名のサービス `app.ne.mac.llm` にあれば、新しいサービスへ写して使う（nem.mac の名前替えの引き継ぎ）。
3. 環境変数（共通仕様のとおり）。

### §2.2 保存

- 種類: 汎用パスワード（`kSecClassGenericPassword`）
- サービス: `app.nem.mac.llm`
- アカウント: 提供元の名前（`anthropic` など）
- ラベル: `nem LLM API key (<提供元>)`
- 値: 鍵の UTF-8
- 保存は「同じサービス・アカウントの項目を消してから足す」。空の鍵を保存すると削除になる。

### §4.5 の文言

- 結果: `<提供元> の API キーをキーチェーンに保存しました`／`…削除しました`／`キーチェーンに保存できませんでした`。

## §3 設定（llm.*）の保管

- アプリの設定の保管は `UserDefaults`。ドメインはアプリの識別子 `app.nem.mac`。キーは共通仕様の `llm.provider`・`llm.model.<提供元>`・`llm.ollama.host`。
- 名前替えの引き継ぎ: `llm.provider` が無く、旧ドメイン `app.ne.mac` があれば、`llm.` で始まるキーを全部写す（初回だけ。元は消さない）。

## §5.5 `*AI*` の例のパス

- 例の `pwd` の結果は `/Users/you/work` のような形になる。

## §7 nem-agent

- 実行は `swift run nem-agent ~/work/demo "hello.js を作って load-file で読み込んで" anthropic`。
- API キーと `llm.*` の設定は nem.app と同じところ（キーチェーン・`UserDefaults`）を読む。
