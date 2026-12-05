# features.md の根拠（実装のソースの対応）

この文書は実装メモである（仕様ではない）。`docs/spec/features.md` の各節が、どのソースに基づくかを示す。

## ## 0. 共通の約束

- 根拠: Sources/NemCore/ModeBasics.swift、Sources/NemCore/RegexSearch.swift

## ## 1. Dired

- 根拠: Sources/NemCore/Dired.swift、Sources/NemCore/Editor.swift `buryBuffer`、docs/survival.md

## ## 2. M-x compile と next-error

- 根拠: Sources/NemCore/Compile.swift、Sources/NemCore/Highlight.swift `setModeSyntax`、Resources/scripts/project-types.js、Sources/NemScript/Scripting.swift `defineProjectType`

## ## 3. M-x grep

- 根拠: Sources/NemCore/Grep.swift、Resources/scripts/grep.js、Sources/NemCore/Compile.swift `compilationFinished`

## ## 4. M-! と M-|（シェルのコマンド）

- 根拠: Sources/NemCore/ShellCommand.swift、Sources/NemCore/EditingExtras.swift `shell`、docs/survival.md

## ## 5. キーボードマクロ

- 根拠: Sources/NemCore/Macros.swift、Sources/NemCore/Persist.swift、Sources/NemCore/ISearch.swift `isearchExit`、Sources/NemCore/QueryReplace.swift `qrFinish`、Sources/NemCore/Editor.swift `handleKey`、docs/architecture.md AD-2

## ## 6. レジスタ

- 根拠: Sources/NemCore/EditingExtras.swift

## ## 7. M-/（dabbrev-expand）

- 根拠: Sources/NemCore/Dabbrev.swift

## ## 8. query-replace

- 根拠: Sources/NemCore/QueryReplace.swift、docs/survival.md

## ## 9. isearch（インクリメンタル検索）

- 根拠: Sources/NemCore/ISearch.swift、Sources/NemCore/Builtins.swift `search`・`search-forward` ほか、Sources/NemCore/Editor.swift `handleKey`・`insertText`

## ## 10. 検索・置換に共通の位置の扱い

- 根拠: Sources/NemCore/RegexSearch.swift `RegexText`

## ## 11. 大小の区別の規則（共通・必須）

- 根拠: Sources/NemCore/ISearch.swift `find`、Sources/NemCore/RegexSearch.swift `regexHasUppercase`・`compileRegex`

## ## 12. 正規表現

- 根拠: Sources/NemCore/RegexSearch.swift、Sources/NemCore/QueryReplace.swift `qrReplace`、docs/survival.md

## ## 13. M-q（fill-paragraph）と auto-fill

- 根拠: Sources/NemCore/EditingExtras.swift `paragraphLines`・`fillPrefix`・`fillParagraph`、Sources/NemCore/ModeBasics.swift `autoFillIfNeeded`

## ## 14. コメント（comment-line・comment-dwim）

- 根拠: Sources/NemCore/ModeBasics.swift `commentLines`、Sources/NemCore/Highlight.swift `lineComment`

## ## 15. ヘルプ（<f1>）

- 根拠: Sources/NemCore/Help.swift、Sources/NemCore/Builtins.swift `describe-command`、Sources/NemCore/Options.swift `describe-option`、Sources/NemCore/Modes.swift `describe-mode`

## ## 16. Survival Card と `<f1> t`

- 根拠: Resources/scripts/survival-card.js、Sources/NemCore/SurvivalCard.swift、Sources/NemScript/Scripting.swift `setSurvivalCard`、Sources/NemCore/Help.swift `help-with-tutorial`、docs/survival.md

## ## 17. customize

- 根拠: Sources/NemCore/Customize.swift、Sources/NemCore/Options.swift、Sources/nem/AppDelegate.swift `buildMenu`

## ## 18. Markdown モードのプレビュー

- 根拠: Sources/NemCore/Modes.swift `previewHTML`・`preview-buffer`、Sources/nem/Preview.swift、Sources/NemCore/PreviewPolicy.swift、Sources/nem/AppDelegate.swift `previewHandler`、Resources/scripts/markdown.js、Sources/NemCore/Highlight.swift `highlightHTML`

## ## 19. C-x 5（フレーム）

- 根拠: Sources/NemCore/Frames.swift、Sources/nem/AppDelegate.swift `openWindow`・`windowDidBecomeKey`・`windowShouldClose`

## ## 20. list-buffers

- 根拠: Sources/NemCore/Builtins.swift `list-buffers`、Sources/NemCore/Editor.swift `switchTo`・`buryBuffer`

## ## 21. 部分編集（buffer-lines・search-lines・apply-patch・replace-text・create-file）

- 根拠: Sources/NemCore/PartialEdit.swift

## ## 22. 版の表記と `version`（2026-12-02 に足した。nem.win の W-34・spec-versioning.md・追跡表 S-66・S-67）

- 根拠: Sources/NemCore/Version.swift、scripts/build-app.sh、version.txt

## 直した履歴の注記（本文から移したもの）

### ## 2. M-x compile と next-error

- 2026-11-29 に直した。以前は末尾に移った
- 2026-11-29 に直した。以前は UTF-8 固定

### ## 3. M-x grep

- 2026-11-29 に直した: 以前は `directory` を無視し、時間切れを見ず、出力の空でない行をすべて数えていた
- 2026-11-29 に直した。以前は全体の値を変えた

### ## 4. M-! と M-|（シェルのコマンド）

- 2026-11-29 に足した。止めたときの `output` はそれまでの出力、`status` は止めた後の終了コード
- 2026-11-29 に揃えた

### ## 5. キーボードマクロ

- 2026-11-30 に直した
- 2026-11-30 に直した。以前は `C-s foo C-s C-r` が `search-backward {count: 2}` になり、再生で別の所へ着いた

### ## 8. query-replace

- 2026-11-30 に直した。以前は目印の規則で置き換えた文字列の頭になった
- 2026-11-29 に直した

### ## 9. isearch（インクリメンタル検索）

- 2026-12-02 に直した。以前の nem.mac は一致が残っていると回り込まず、正規表現の後ろ向きの連打は同じ一致に当たった。追跡表 S-55
- 2026-11-29 に直した。以前は `search-*` だけがいつも置いた

### ## 11. 大小の区別の規則（共通・必須）

- 2026-11-29 に直した。以前は `\S` などで区別する側になっていた

### ## 13. M-q（fill-paragraph）と auto-fill

- 2026-11-29 に直した。以前は全部の行に 1 行目の接頭辞

### ## 15. ヘルプ（<f1>）

- 2026-11-29 に直した
- 2026-11-30 に直した。commands.md §11.5

### ## 18. Markdown モードのプレビュー

- 2026-12-02 に足した。追跡表 S-31
- 2026-12-01 に直した。以前は文書の中へのリンクもブラウザへ出た
- 2026-12-02 に直した。以前の nem.mac は何でも OS の既定で開いた。追跡表 S-31
- 以前の `file:` の基準では WebKit が相対の画像も読まなかった

### ## 20. list-buffers

- 2026-11-29 に直した。以前は 20 字で切っていた
- 2026-11-29 に足した

### ## 21. 部分編集（buffer-lines・search-lines・apply-patch・replace-text・create-file）

- 2026-11-29 に直した。以前は塊の中でも飛ばしていた
- 2026-11-29 に直した。以前は差も足していて、同じ文脈が複数あると違う場所を選ぶことがあった
- 2026-11-30 に直した。以前は `all` で改行の数が変わるとずれた。concepts.md §13.2


## 気になる点（ソースで見つけたもの。仕様にはしていない）

2026-11-29 に次のものを直し、上の各節に直した後の振る舞いを書いた: apply-patch の `---`／`+++` の行（§21）・apply-patch のずれ（§21）・構造化の grep の `directory`・時間切れ・件数（§3）・正規表現のエスケープと大小の区別（§11）・`shell-command` の `timedOut`（§4）・compile の出力の読み方（§2）・list-buffers の `RET`・`f` と名前の幅（§20）・fill-paragraph の接頭辞（§13）。

2026-11-30 に次のものを直し、上の各節に直した後の振る舞いを書いた: query-replace の最後の `y` の後のポイント（§8）・isearch の向き替えの記録（§5）・外の口から呼んだ `call-last-kbd-macro` の `e` の待ち（§5）・where-is のキーの選び方（§15）・replace-text の `all` の行番号（§21）・revert-buffer が保存の文字コードの指定を消す（files-state.md §3.6）。

残るもの:

1. **`<f3>` が Emacs と違う**（Emacs は記録中でなければ記録開始、記録中は「カウンタを入れる」。nem は記録の開始と終了の切り替え）。
2. ~~`defineProjectType` で同じ名前を置き換えると優先順位が末尾に移る~~ → 2026-11-29 に直した（同じ位置で置き換える。§2）。


## 22 の見出しの注記（本文から移したもの）

- 2026-12-02 に足した。nem.win の W-34・spec-versioning.md・追跡表 S-66・S-67

## nem.win からの申し送り事項（Swift の実装が追うこと。2026-12-03。nem.win の issue #100・#101）

共通仕様 features §9・§12・commands §9.3 を Emacs の一次資料（`search.c` の `search_buffer_re`・`isearch.el` の `isearch-repeat`・`isearch-search`）に揃えた。台本は `36-search-regex-backward`。Sources/NemCore/RegexSearch.swift・ISearch.swift・Macros の記録が追うこと:

1. **後ろ向きの正規表現（`re-search-backward`・`C-M-r`）**: 一致の終わりがポイント以下のうち、頭が最も後ろのものを採る（頭から重ならない一致を並べて頭がポイントより前の最後を採る方式をやめる）。実装の筋: 領域の終わりをポイントにして（一致がポイントを越えない）、先読み・`\b`・`$` は領域の外も見る設定（NSRegularExpression なら領域は `range` の終わり、`.withTransparentBounds`、`.withoutAnchoringBounds`）で、頭をポイントから 1 字ずつ戻して一致を試す（または前から全部の一致を重ねて数え、最後を採る）。頭がポイント（空の一致）でもよい。count 回は、各回とも前の一致の頭をポイントにして同じ規則で探す。
2. **`re-search-forward` の空の一致**: 探し始めの位置の空の一致を飛ばさず採る（ポイントは動かない。`count` 回とも同じ位置のことがある）。`re-search-backward` も同じ（ポイントの 1 つ前の空の一致へ移る、をやめる）。
3. **isearch の続けての検索**: 空の一致のときだけ向きへ 1 文字進める。後ろ向きは 1 文字**戻る**（以前の「正規表現の後ろ向きは from のまま」をやめる。後ろ向きの本体の規則が変わるため）。始めた直後の最初の検索は進めない。`isearch-beginning-of-buffer`・`isearch-end-of-buffer` の count 回も、前の一致が空のときだけ 1 文字進める（その一致の位置が探し始めの位置に等しくても、前の一致が空でなければ進めない）。
4. **マクロの記録（commands §9.3.1 の 3.）**: 始めた位置から探して着くまでの回数を数えるとき、空の一致で進まない（同じ位置に留まる）呼び出しは「着かない」とする。着かないとき、isearch がしたとおりに並べる: 探す呼び出し（空でない一致が続く分は `count` にまとめる）の間に、空の一致の次の探し始めの前で `forward-char`（後ろ向きは `backward-char`）の呼び出しを挟む。`C-M-s ^ RET`（行頭）は `re-search-forward {regexp:"^"}` 1 つで、再生してもポイントは動かない。
