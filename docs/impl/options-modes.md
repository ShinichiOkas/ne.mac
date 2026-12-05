# options-modes.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/options-modes.md` の各節が、どのソースに基づくかを示す。

## ## 1. 設定項目（Option）

- 根拠: Sources/NemCore/Options.swift、Sources/NemCore/Value.swift、Sources/NemScript/Scripting.swift `defineOption`・`setOption`・`getOption`、Sources/nem/AppDelegate.swift

## ### 1.7 customize の画面 — 必須（振る舞い）／推奨（見た目）

- 根拠: Sources/NemCore/Customize.swift

## ## 2. モード

- 根拠: Sources/NemCore/Modes.swift、Sources/NemCore/ModeBasics.swift、Sources/NemScript/Scripting.swift `defineMajorMode`・`defineMinorMode`・`addHook`、Sources/NemCore/Editor.swift `findFile`・`save`、Sources/NemCore/Builtins.swift

## ## 3. 色付け

- 根拠: Sources/NemCore/Highlight.swift、Sources/NemCore/TerminalEmulator.swift `CellStyle`・`TermColor`、Sources/nem/FrameView.swift `namedColor`・`termColor`、Resources/scripts/c-family.js・markdown.js、Sources/nem-selftest/main.swift「色付け」

## ## 4. モードを JS で定義する

- 根拠: Sources/NemScript/Scripting.swift `defineMajorMode`、Resources/scripts/c-family.js・markdown.js、Sources/nem/AppDelegate.swift〈読み込みの順〉

## 仕様から移した実装の履歴・現状・実測

- §1.6 読む: 未登録の項目の値は 2026-11-29 に直した（以前は型を検めずに使った）。
- §1.6 読めないとき: 2026-12-02 に直した（以前は黙って上書きし、利用者の中身を失った。追跡表 S-30）。
- §1.6 パッケージの設定項目: 2026-12-02・追跡表 S-71・S-75。
- §1.7 customize-option: 2026-11-29 に直した（補完が英字入力に切り替えなかった）。
- §2.3 手順 6: 2026-11-29 に直した（以前は読み取り専用を外さなかった）。
- §2.3.1: 2026-11-29 に直した（以前は型を検めず、型違いの値もバッファごとの値に入った）。
- §2.5 find-file の順: 2026-11-29 に直した（以前は窓に出す前に走らせ、直前のバッファに効いた）。
- §2.5 窓に出す経路: 2026-11-29 に直した。
- §2.6 revert-buffer の文字コード: 2026-11-29 に直した。
- §2.7 toggled の誤り: 2026-11-29 に直した（以前は誤りを「`<name>: <誤り>`」にして続け、直後の `<name> enabled` で上書きしていた）。
- §2.8 mode-info の minor: 2026-11-29 に直した（以前はバッファごとのものだけ）。
- §3.3 faces の並び: 2026-11-29 に直した（以前は文字列の順）。
- §3.7 速さ: 実測 10,000 行の C で 1.3ms（release）。
- §4.2 C 系の字下げ 持たないもの（現状）: JSX・TSX の入れ子の字下げ（直前の行の桁のまま）、手でそろえた桁（`:` の位置をそろえた三項演算子など）の再現、`for await` の波括弧の無い本体。

- §6: - 2026-11-29 に直したもの（この章は直した後の振る舞いを書いている）: `find-file` がフックを窓に出す前に走らせた（§2.5）／マイナーモードのコマンドが `toggled` の誤り・文言を `<name> enabled/disabled` で上書きした（§2.7）／モードの `options` の型を検めなかった（§2.3.1）／`mode-info` の `minor` がバッファごとのものだけだった（§2.8）／読み取り専用のモードから外れても読み取り専用が外れなかった（§2.3）／`customize-option` の補完が英字入力に切り替えなかった。
  - 同じく 2026-11-29 に直したもの: custom.json の未登録の値を宣言の時点で型を検めて捨てる（§1.6）／`grep.js` は全体の値でなく既定値を変える（保存されない。§7）／JS の `setFace` の `bg` の検査と `strike`（§3.6）／`faces` の並びを数の順に（§3.3）／`revert-buffer` の文字コード（§2.6）。
- §3.4 符号の例（実装 nem.mac）: 0 = 普通、1 = ブロックコメントの中、2 以上 = コードブロックの中（`2 + 言語の番号 × 2 + 中のブロックコメントか`）。言語の番号は出てきた順に振り、126 を超えたら言語なし扱い。
- §1.6 読めないとき: 以前の nem.mac は黙って上書きしていた。現在は nem.win と同じ文言。
- コア側で登録する項目の実装言語は Swift（§1.1・§1.5・§7）。
