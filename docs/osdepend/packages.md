# packages.md の macOS 差分（nem.mac）

共通仕様 `docs/spec/packages.md` に対する macOS 版の差分だけを書く。節の番号は共通仕様に合わせる。

## 用語・置き場（§1・§2.1・§2.4）

- 状態の置き場は `~/.nem/`。user package の置き場は `~/.nem/scripts/`。設定項目 `user-scripts-directory` の既定値の文字列は `"~/.nem/scripts"`。
- 値に書ける形: 絶対のパス・`~` で始まるパス（`~` はホーム）・相対のパス（`~/.nem` からの相対）。区切りは `/`。
- built-in package の置き場は、アプリの中の `Resources/scripts/`（同梱。署名したアプリの中なので、利用者は足せない）。`Resources/modes/` という名前は廃止し `Resources/scripts/` に一本化する（追跡表 S-79）。`install.sh`・台本・selftest・文書の `modes` の参照も追従する。

## 起動の順（§2.2）

- 1（旧い状態の置き場からの引き継ぎ）は、旧い名前 `~/.ne` からの引き継ぎ（files-state.md §2）。

## `-q`（§5.2）

- 渡し方は起動用のコマンド `nem -q [ファイル…]` か `open -n -a nem.app --args -q`。起動中の nem に渡さず、`open -n` で新しい nem を起こす。
- 検証用の起動は、環境変数 `NEM_HOME` で状態の置き場を差し替える（台本の実行器の `setup.home` はこの口を使う。実行器が状態の置き場を渡す口を持つ）。

## 分離設計（§7）

- ① 実装本体の配り方: アプリの署名・更新。
- ④ built-in package の更新は、署名したアプリの中なので**アプリの更新**になる。
- ⑤ user package は `~/.nem/scripts/` にコピーする。

## キー（§6.2）

- `describe-package` の `<f1> P` は `bindKey("<f1> P", "describe-package")`（`packages.js`）。
