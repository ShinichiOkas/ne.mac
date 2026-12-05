# js-api.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/js-api.md` の各節が、どのソースに基づくかを示す。

## 1. 実行環境

- 根拠: Sources/NemScript/Scripting.swift、Sources/nem/AppDelegate.swift

### 1.4 `console.log` の行き先

- 根拠: Scripting.swift の最終行の `evaluateScript("var console = …")`、selftest「console.log goes to echo area」

## 2. 誤りの伝わり方

- 根拠: Scripting.swift `exceptionHandler`・`evaluate`・`callJS`・`loadFileHandler`・`setTimeout`・`defineCommand`、Modes.swift `runHooks`・`setMinorMode`、selftest「sync JS error propagates」「async rejection propagates」「hook runs, failing hook reported」「load-file reports JS error with line」

### 3.0 全体の約束

- 根拠: Scripting.swift、Value.swift、Editor.swift `point`、Buffer.swift

### 3.1 バッファとポイント

- 根拠: Scripting.swift、Editor.swift `insertText`・`point`、Window.swift `goto`、Builtins.swift `self-insert-command`、Buffer.swift `lineText`・`lineStart`・`line(of:)`

### 3.2 コマンド

- 根拠: Scripting.swift `call`・`commands`・`runCommand`・`keys`・`bindKey`・`defineCommand`、CommandSystem.swift `call`・`validate`・`execute`・`schema`、Keymap.swift `bind`

### 3.3 設定項目（AD-5 界面 1）

- 根拠: Scripting.swift `defineOption`・`setOption`・`getOption`、Options.swift、AppDelegate.swift の読み込み順、selftest「JS set/get option」「JS type error is exception」

### 3.4 モード（AD-5 界面 2・3）

- 根拠: Scripting.swift `defineMajorMode`・`defineMinorMode`、Modes.swift、Highlight.swift `SyntaxRules(json:)`、selftest「minor mode on」「indent error falls back to tab」「bad-syn」

### 3.5 フック（AD-5 界面 4）

- 根拠: Scripting.swift `addHook`・`removeHook`、Modes.swift `addHook`・`runHooks`・`setMajorMode`・`setMinorMode`、Editor.swift の `find-file-hook`・`after-save-hook`

### 3.6 見た目（AD-5 界面 9）

- 根拠: Scripting.swift `setFace`、Highlight.swift `Faces.builtin`・`setFace`

### 3.7 プロジェクト・ファイル（AD-5 界面 8）

- 根拠: Scripting.swift `defineProjectType`・`fileExists`・`readFile`、Compile.swift `findProject`・`defineProjectType`・`compileDefaults`、Builtins.swift `expandPath`

### 3.8 タイマー

- 根拠: Scripting.swift `setTimeout`・`clearTimeout`・`clearAllTimers`・`loadFileHandler`、selftest「setTimeout animates」「reload cancels old timers」「timers keep running during remote sleep-for」

### 3.9 AI の組（AD-5 界面 5・AD-6 の①）

- 根拠: Scripting.swift `defineAIPreset`、AIPresets.swift、selftest「default AI preset from JS」「custom preset」

### 3.10 実行環境の情報（2026-11-29 に足した）

- 根拠: Scripting.swift `init(editor:platform:)`、selftest「nem.platform is mac and read-only」「bundled files load as win」

### 3.11 LLM を 1 回呼ぶ（`nem.generate`。2026-12-02 に足した・S-69）

- 根拠: Scripting.swift `generateJS`（検査の 1〜5）・NemAssist/Generate.swift（6 以降・提供元ごとの形・取り消し・記録）、台本 25-js-generate・25b-js-generate-nokey、selftest の generateTests。nem.win の W-35・docs/proposal-generate.md が出どころで、文言は nem.win と同じ

### 3.12 パッケージと版（2026-12-02 に足した・S-71〜S-76）

- 根拠: NemCore/Packages.swift（ヘッダの解析・要求の判定・package-load-list・機能の版）・Scripting.swift `loadStartup`・`loadPackage`、同梱の packages.js、台本 26-packages、selftest の packagesTests。nem.win の W-36・docs/proposal-packages.md が出どころ。**実装は提案から変わった所がある**ので、ここは nem.win の実装〈src/core/Packages.cpp〉に合わせた

## 5. 読み込みの順と場所

- 根拠: Sources/nem/AppDelegate.swift `applicationDidFinishLaunching`・`migrateFromOldName`、Scripting.swift `loadDirectory`・`bundledModesDirectory`・`load`

## 6. JS を外から評価するコマンド

- 根拠: CommandSystem.swift `load-file`、Builtins.swift `eval-expression`、Scripting.swift `evaluate`・`loadFileHandler`

## 7. 同梱の JS ファイル

- 根拠: Resources/scripts/*.js、docs/spec/generated/modes.md・commands.md

## 8. 典型的な拡張の書き方（例）

- 根拠: docs/examples/hanoi-by-gemma4.js・hanoi-by-gemma4.log.md、selftest の拡張の例

## 追加の実装メモ（共通仕様の本文から外した記述）

### §1.3・§2.2・§3・§6 の試験・実測

- §1.3: JavaScriptCore は API の呼び出しが外側に戻るときにマイクロタスクを自動で流す（実測: `Promise.resolve().then(…)` の反応は `evaluateScript` が戻る前に走る）。
- §2.2: indent の誤りは selftest「indent error falls back to tab」。`nem.*` の例外を JS が捕まえたとき JavaScriptCore は exceptionHandler を呼ばない（実測）。捕まえられなかった例外は表の扱いに加えてエコーに `JS error: …` を出す（JavaScriptCore の exceptionHandler）。返していない Promise の失敗が出ないのは、JavaScriptCore の公開の API が未処理の reject を知らせないため。
- §2.2 の例のエンジンの文言: `TypeError: undefined is not an object (evaluating 'args.missing.x')`。
- §3.0: 位置は Swift の `Character`（拡張書記素クラスタ）で数える。
- §3.1 `setBufferText` の取り消し: 通常の削除・挿入として記録される（共通仕様では未決）。
- §3.6: `setModeSyntax` は Scripting.swift `setModeSyntax`・Highlight.swift `setModeSyntax`。`setSurvivalCard` は Scripting.swift `setSurvivalCard`・SurvivalCard.swift。
- §6: トップレベルの `const`/`let`/`class` を 2 度読むと JavaScriptCore は `Can't create duplicate variable: 'x'` の `SyntaxError`。selftest「bundled files load twice with load-file」。

### §7.3 grep.js

- 機械出力（`generated/options.md`・`registry.json`）の `grep-command` の既定値は、コアの宣言のまま（`nem-spec` はコアが宣言した項目をコアの宣言で出す。rg の有無で出力が変わらないように）。

### 出どころ（nem.win との関係）

- doctor.js・packages.js はもと nem.win が書いて、同じバイトのまま取り込んだ。tetris.js は nem.win の `M-x ai`（ollama の gemma4）が書いた。台本 `conformance/30-doctor.json` は nem.win の tests/doctor と同じ中身。
- §3.12 の `notes` は nem.win が足した鍵。`describe-package` の分け方（コアが名前の確認、JS の `package-describe` が表示）は nem.win と同じ。
- §3.12 `nem.specVersion`: nem.mac は Info.plist の版 0.1.x の大版.小版を返す。
- §3.11 は nem.win の W-35・docs/proposal-generate.md、§3.12 は W-36・docs/proposal-packages.md が出どころ（§3.12 は実装が提案から変わった所があり、nem.win の実装〈src/core/Packages.cpp〉に合わせた）。使い方の例（ツールのループ・時間切れ）は docs/proposal-generate.md §6。
- §3.11 の `generate` は、仕様の文言は nem.win と同じ。

### 旧 §9: ソースで見つけた気になる点（共通仕様の本文から移した）

1〜4・6〜12 は 2026-11-29 に直した（selftest「JS の API を nem.win と揃える」の節）。直した後の振る舞いは各節に書いた。

1. ~~**位置の単位の食い違い**~~（2026-11-29 に直した）: `nem.charCount`（§3.1）を足し、`markdown.js` は JS の文字列の長さを書記素に直してから位置と比べる・足す。
2. ~~**未処理の Promise の失敗が見えない**~~（2026-11-29 に直した）: コマンド・タイマーが返した Promise の、戻った後の失敗もエコーに `JS error（async）: …` と出す（§2.2）。**残り**: 返していない Promise の失敗は今も出ない（JavaScriptCore の公開の API に未処理の reject の知らせが無い）。
3. ~~**同じファイルの `load-file` 2 回目が失敗する**~~（2026-11-29 に直した）: 同梱の（当時の）5 つのファイルを即時関数で包んだ。init.js から使う名前は `globalThis` に出す（`cSyntax`・`cIndent`・`withKeywords`・`mdToHtml`。ほかの `md*`・`cIndentOf`・`cCode` はグローバルでなくなった）。
4. ~~**`init.js` の誤りの出し方**~~（2026-11-29 に直した）: `init.js` の誤りも、同梱の誤り・捨てた設定の値と一緒に 1 つの文言にまとめて出す（§2.2・§5）。
5. **`nem.insert` の副作用**（そのまま）: 対話の経路（`self-insert-command` を `run`）を通るため、electric・auto-fill が効き、前置きの途中なら 1 文字がキーとして解釈され、読み取り専用の誤りが例外にならない。`nem.call("insert")` と意味が違う。拡張の作者には分かりにくい。
6. ~~**`setFace`**~~（2026-11-29 に直した）: `bg` も `fg` と同じ検査で例外、`strike` を受ける、文言とコメントに `"@名前"` を書いた（§3.6）。
7. ~~**全体を黙って捨てる型の変換**~~（2026-11-29 に直した）: `keys`・`keywords` の不正な値はどの値かを言う例外（§3.4）。`nem.call` の小数は `引数 <鍵> の <値>（数は整数だけ）`（§3.2）。**残り**: モードの `options` の変換できない値は今も null になる。`extensions`・`filePatterns`・`defineProjectType` の `markers`・`defineAIPreset` の `tools` に文字列でない要素があると、配列全体を黙って無視する（または「要ります」の例外になる）。
8. ~~**`defineProjectType` の置き換えで順が変わる**~~（2026-11-29 に直した）: 同じ位置で置き換える（§3.7）。
9. ~~**`currentLine` の基準**~~（2026-11-29 に直した）: ポイントも作業の窓のものを使い、行と同じバッファで数える（§3.0）。**残り**: `nem.point()` は選ばれている窓（ミニバッファ）のままなので、ミニバッファの最中は `nem.point()` と `nem.lineStart(nem.currentLine())` の基準が違う。
10. ~~**mac 固有の中身が同梱のファイルにある**~~（2026-11-29 に直した）: `nem.platform`（§3.10）を足し、`ai-presets.js` の文言・`grep.js` の rg の場所・`project-types.js` の xcode と gradle・`markdown.js` のフォントを分けた（mac の中身は同じ）。`grep.js` は `grep-command` の全体の値ではなく既定値を変えるようにし、custom.json に mac のパスが保存されなくなった（§7.3）。
11. ~~**`syntax.patterns[].faces` の順**~~（2026-11-29 に直した）: 組の番号の数の順（§3.4）。
12. ~~**custom.json の宣言前の値は型を検めない**~~（2026-11-29 に直した）: 宣言の時点で型を検め、合わなければ捨てて知らせる（§3.3）。
13. **AD-5 界面 6（引数の宣言付きの `defineCommand`）・界面 12（時間の上限）は未実装**: architecture.md の表では予定として載っている。
14. **§3.0 の「現状」の型の変換（JavaScriptCore の切り捨て・`String(x)`）を両版でどちらに揃えるか**は未決 W-16（platform.md §4）。それまでは、同梱のファイルは正しい型でしか呼ばない（必須）。
