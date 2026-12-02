# 外部ツールの状態の画面（macOS の差分）

共通仕様は `docs/spec/external-tools.md`。この文書は macOS の実装の差分だけを書く。

## 行の対応（案。nem.mac は §1 の画面を未実装）

| 行（id） | macOS での依存・見るもの |
|---|---|
| `grep` | `grep`・ripgrep |
| `shell` | `$SHELL` |
| `terminal` | PTY とシェル |
| `compile` | `swift`・`xcodebuild` ほかプロジェクトの種類ごとの道具 |
| `js-engine` | JavaScriptCore は OS 組み込み。同梱の JS と `init.js` の読み込みの誤りを出す |
| `llm` | 提供元 `apple` は端末内モデルが使えるかを OS に聞く |
| `ollama` | 共通のとおり |
| `llm-keys` | キーチェーン（有無だけ） |
| `remote` | 共通のとおり（nem-mcp・nem-agent と口） |

## 起こせないファイル（spec §2.4）

実行できない形式のファイル・隔離属性（quarantine）の付いたファイルで、OS の確認のダイアログが出ないかを、版を尋ねる前に同じ観点で見る。
