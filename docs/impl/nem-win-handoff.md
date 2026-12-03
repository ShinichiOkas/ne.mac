# nem.win からの申し送り事項（nem.mac が追従すること）

この文書は実装メモである（仕様ではない）。nem.win が仕様どおりに実装した 2026-12-03 の分のうち、nem.mac の実装がまだ追従していない物を、決定の根拠と台本の名前つきで並べる。仕様の文は `docs/spec/`（正）。直す側は nem.mac（大原則 5: nem.mac の実装が仕様と違えば逸脱で、nem.win は追従しない）。

## 1. 台本で確かめられる物（nem.mac の実行器で通す）

| 台本 | 内容 | nem.mac で直すこと |
|---|---|---|
| `24-js-engine` | JS の引数の型違いは `TypeError`（`nem.<関数>: 引数 <名前> は <型> です（<値>）`）。js-api §3.0 の「引数の型」 | 型違いの引数を変換せず例外にする。`message(undefined)`・`gotoChar("x")`・`gotoChar(1.7)`・`lineText(0.5)` など |
| `36-isearch-final` | `C-q` の 8 進（桁数に上限なし・`RET` だけ捨てる）・`C-u M-y`（キルリングから選ぶ）・`C-u M-%`・`M-- M-%`・`query-replace` の `delimited`・`backward`・文字の折り畳み（Emacs の `char-fold`）・新しいコマンド | ad1-commands §6.7・§7.4 のとおり |
| `37-query-replace-macro` | `query-replace` をマクロに記録して再生すると元と同じ結果（`answers` の `e`・`r`・`w`、`edits`、`query-replace-continue`） | ad1-commands §7.4 |

## 2. 仕様の変更（実装が要る）

1. **外で書き換わったファイルの確かめ（files-state §3.3）**: 確かめを書き換えるコマンドの入口だけでなく、**バッファへのすべての変更の入口**（Emacs の `prepare_to_modify_buffer`）で働かせる。`query-replace` の置換・`nem.setBufferText`・`replace-text`・`apply-patch`・`create-file`・マウスの範囲の移動も、問えない経路は誤り `<名前> changed on disk; edit not confirmed`。
2. **isearch の残り（ad1-commands §6.7）**: `C-q` の 8 進（桁数に上限なし。8 進でない打が終え、`RET` は捨て、ほかの打は字を足してからその打を普通に処理）・`C-u M-y` = `isearch-yank-from-kill-ring`（ミニバッファ `Yank from kill-ring: `）・`isearch-yank-pop`・文字の折り畳みを Emacs の `char-fold-to-regexp` と同じ表と照合に（Unicode の分解から `char-fold--make-table` と同じ手順。合字 `ﬁ` ⇄ `fi`・最後の字の部分一致は直前の操作が文字の入力・`isearch-del-char`・貼り付けのときだけ）。`M-s i` は nem に `invisible` の範囲が無いので今のままが完全な動き。
3. **入力法（ad1-commands §6.7）**: global `C-\` = `toggle-input-method`（引数 `method`・`C-u C-\` は尋ねる）・isearch 中の `C-\` = `isearch-toggle-input-method`・`C-^` = `isearch-toggle-specified-input-method`。nem の入力法は OS の入力ソース（Mac は入力ソース〔TIS〕に当たる）。同梱の `Resources/modes/bindings.js` に 3 件の割り当てを足したので、**指すコマンドが無いと起動時に割り当ての宣言が誤りになる**。先に実装するか、実装まで割り当てを外す。
4. **query-replace（ad1-commands §7.4）**: 引数 `delimited`・`backward`・`edits`（`C-u M-%`・`M-- M-%`）・`answers` の語彙に `e`・`r`・`w`・新しいコマンド `query-replace-continue`。再帰編集に入る時点でそこまでの分を先に記録し、続きを `query-replace-continue` で記録する。
5. **宣言の写しは置かない・マウスの `rec` は `false`（ad1-commands §5.5・§8.1）**: 決定（測定済み）。Mac に作業は無い（`rec` が `true` のマウスのコマンドがあれば `false` に）。
6. **用語の統一（packages §1）**: 仕様の文・同梱の JS の文言から、JS の意味の「拡張」「extension」を無くした（`Resources/modes/ai-presets.js`・`survival-card.js`・`README.md`）。`extensions:`（ファイルの拡張子）は別の意味で残る。

7. **後ろ向きの正規表現の探す頭は書記素の境目だけ（features §12。台本 `36-search-regex-backward` の末尾）**: `re-search-backward`・`C-M-r` で、ポイントの直前の絵文字（サロゲートペア）・結合文字つきの字・国旗・ZWJ の絵文字を `.` やその字そのもので探すと、その字の頭に着く（字の途中から始まる一致は採らない）。UTF-16 の単位で頭を戻す実装は、字の途中から始まる照合が次の字の頭へ丸められてポイントの位置になる。探す頭を書記素の境目だけにする。
8. **kmacro の繰り返しのキーは引数なしか正の数のときだけ（ad1-commands §5.1・commands §9.5。台本 `12-macros` の末尾）**: `C-u 0 C-x e`・`C-u -1 C-x e` は繰り返しの状態を作らない（次の `e` は普通の文字）。`(Type e to repeat macro)` は、エコーにすでに文言が出ていれば出さない（`kmacro.el` の `kmacro-call-macro`）。
9. **入力のキー列は `kbd` の書式で読む（keys §1.1 の入力の読み方。台本 `19-keys` の末尾）**: 台本の `keys` 段・`nem.keys`・自動の打鍵は、空白で割った語のうちキー名として読めない修飾なしの語（`-1`・`10`・`abc`）を 1 字ずつ打つ（`C-u -1 C-f` ＝ `C-u - 1 C-f`＝前置引数 -1）。`M-` と数字だけの語は 1 字ずつ Meta つき。修飾つきで 1 キーに読めない語（`C-xy`）は何も打たず誤り（`未知のキー名: …`。`"error": true` の段で期待できる）。語を 1 つのキー名として `handleKey` に渡す実装は、`-1` が未知のキーになり前置引数 -1 にならない（`kbd` は Emacs の `key-parse`）。割り当ての側（`nem.bindKey` ほか）は展開しない。

10. **文字の折り畳みは字の続きを落とさない（isearch の `M-s '`。台本 `36-isearch-final` の末尾）**: `char-fold-to-regexp` で、合字などの頭になる字（`i`〔ⅳ の頭〕・`f`〔ﬁ・ﬃ〕・`D`〔Ǆ〕・`1`〔½〕ほか）に続きの一致があるとき、**字そのもの（`(0 . regexp)`）の選択肢にも続きの折り畳みを付ける**（`char-fold.el` の `((0 . ,regexp) . ,matched-entries)` と `(char-fold-to-regexp subs nil length)`）。落とすと `naive` が `naïve` に当たらず（`iv`→ⅳ の枝で `v` が消える）、`fi` が `f` だけに当たる。
11. **`M-s i`（`isearch-toggle-invisible`）の 1 回目のエコーは `[match only visible text]`（台本 `28-isearch-more`・`36-isearch-final`）**: `isearch-invisible` の初期値は `search-invisible`（既定 `open`＝真）なので、1 回目で偽になる（2 回目が `[match also invisible text]`）。初期値が偽の実装は逆になる。
12. **`isearch-yank-pop-only` が選ぶのは、前置引数の生の形が `C-u` 1 回だけのとき（`(equal arg '(4))`。台本 `36-isearch-final` の末尾）**: `C-u 4 M-y`（数字つき）・`count` 4 の `call` は選ばず `isearch-yank-kill` と同じ。数 4 を見て判定する実装は直す（生の形を保持する）。
13. **`nem.insert` は外で書き換わったファイルのバッファへ問わない（js-api §3.1・files-state §3.3）**: 問いを出して JS が先へ進み、後の `y` で遅れて挿入される経路を作らない。エコー `<ファイル名> changed on disk; edit not confirmed` を出して何も入れない（例外にしない。`nem.call("insert", …)` は例外）。
14. **仕様の文の直し**: `js-api` §3.2 `defineCommand` の `doc`（省く・`null`・`undefined` なら既定の説明、文字列でない値は §3.0 の `TypeError`）・README の用語（「拡張」を package に）。台本 `38-query-replace-independent`（`answers` の y・e・r・w と `query-replace-continue`・`d`・キーボードマクロの記録と再生の一致。前の段の状態に左右されない）を足した。
15. **`generate` の `toolCalls[].arguments` の誤りの文言に入れ子の道筋が付く（generate §2.5 の 5・js-api §3.11 の 5。nem.win #11）**: `generate: messages[<i>].toolCalls[].arguments<道筋> に JSON にできない値があります（<typeof>）`（数は `…<道筋> に JSON にできない数があります`）。`<道筋>` は `.キー`・`[番号]` を外側から続けた物で 1 つ以上付く。仕様の雛形に道筋が無く、実機の出力に現れようが無かったので、仕様を実機の文言に直した。Swift の実装が道筋を付けていれば作業は無い（付いていなければ付ける）。

## 3. 登録簿 `generated/`

新しい 6 コマンド（`toggle-input-method`・`isearch-toggle-input-method`・`isearch-toggle-specified-input-method`・`isearch-yank-from-kill-ring`・`isearch-yank-pop`・`query-replace-continue`）と、変わった 6 コマンド（`query-replace`・`query-replace-regexp`・`isearch-query-replace`・`isearch-query-replace-regexp`・`isearch-yank-pop-only`・`load-file` の doc）、割り当て 3 件（`C-\`）を `registry.json`・`commands.md`・`keys.md` に足した。Mac の生成の道具で作り直すと、実装との差が出る所がそこ。

## 4. 台本の `check` と「確かめた」の数え方（conformance.md §2。2026-12-03・nem.win #103）

台本に `check` が入った。**nem.mac の実行器が `check` を実行しないと、台本の効果の比べが抜け落ちる**（鍵を無視すれば通るが、確かめにならない）。

| 直すこと | 内容 |
|---|---|
| 実行器の `check` | 段（`keys`・`type`・`event`・`sleep`・`call`）の本体の後に、`check` の項目（`call`・`readFile`・`remote`）を同じ規則（`expect`・`error`・`returnType` の検査）で流す。外れれば `FAIL <台本> #<段>: check[<k>]: …`。項目に `expect` も `error` も無ければ FAIL。`check` の項目に `keys`・`type`・`event`・`sleep` を書くのも FAIL |
| `keys`・`type`・`event`・`sleep` に `expect`、`type`・`event`・`sleep` に `error` | FAIL にする（今は黙って無視している実行器があれば、確かめた気になるので）。`keys` の `error` は、キー列が読めない誤りの期待（keys.md §1.1）で、合格したとき確かめた段として数える |
| コマンドの集計 | 「本体に入ったコマンドの名前」に、**確かめたか**の旗を付けて書き出す。数えるのは `setup` の外の段だけ。確かめた = その段が自分で `expect`・`error`・`check` を持ち、段が合格し、台本全体が合格した。戻り値が `null` だけのコマンドへの `"expect": null` は何も比べないので確かめに数えない。CI は「登録簿の実装済みの全コマンドが確かめた」を機械で確かめる（nem.win は `scripts/script-coverage.ps1`・`tests/script-coverage/run.ps1`） |
| 台本の書き換え | 直前の段に付ける形に直した（観測の段を、直前の確かめを持たない段の `check` へまとめた。意味は同じ）。`--record` を使うなら、`check` の項目の `expect` も記録の対象にする |
