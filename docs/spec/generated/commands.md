<!-- 生成物: swift run nem-spec で作る。手で直さない -->

# コマンドの登録簿（227 個）

列の意味は docs/spec/commands.md。remote: read＝既定で外から呼べる／write＝remote-allow-write のときだけ／never＝外からは呼べない。rec＝キーボードマクロに記録する。int＝対話で引数を集める。

| コマンド | キー | 引数 | 戻り値 | remote | rec | int | 説明 |
|---|---|---|---|---|---|---|---|
| `ai` |  | **task**:string<br>provider:string=null<br>model:string=null<br>preset:string=null | 始めたか | write |  | ✓ | AI にやってほしいことを渡し、nem のコマンドをツールとして呼びながら進めてもらう（経過は *AI*。C-g か M-x ai-stop で止める） |
| `ai-status` |  |  | {running, steps, provider, model} | read |  |  | M-x ai の状態を返す |
| `ai-stop` |  |  |  | write |  |  | 走っている M-x ai を止める |
| `apply-patch` |  | **patch**:string<br>buffer:string=null | 当てた塊の説明 | write | ✓ |  | unified diff（@@ -行,数 +行,数 @@ と、行頭が空白・-・+ の行）でバッファを部分ごとに書き換える。行番号は目安で、文脈の行で場所を探す。全部の塊が当たったときだけ書き換える |
| `apropos-command` | `<f1> a` | **pattern**:string | [コマンド名] | write |  | ✓ | 名前か説明に pattern（正規表現）を含むコマンドを *Apropos* に並べる（<f1> a） |
| `auto-fill-mode` |  | arg:integer=null |  | write | ✓ |  | Fill を入り切りする（arg: 1 で入れる、0 で切る、省略で反転）。打ちながら fill-column の幅で行を折り返す（日本語は文字の境で） |
| `backward-char` | `<left>` `C-b` | count:integer=`1` |  | write | ✓ |  | ポイントを count 文字戻す |
| `backward-kill-word` | `M-DEL` | count:integer=`1` |  | write | ✓ |  | 前の count 語を切り取る（負なら後ろの語） |
| `backward-word` | `M-b` | count:integer=`1` |  | write | ✓ |  | count 語戻す |
| `beginning-of-buffer` | `M-<` `< (special-mode)` |  |  | write | ✓ |  | バッファの先頭へ（元の位置にマークを置く） |
| `buffer-info` |  |  | {name, file, modified, size, point, mark, line, column, lines} | read |  |  | いまのバッファの状態を返す |
| `buffer-lines` |  | start:integer=`1`<br>count:integer=`200`<br>buffer:string=null | 「行番号\| 本文」の行と、全体の行数 | read |  |  | バッファの行を行番号（1 始まり）つきで一部だけ返す（大きなファイルを部分ごとに読む） |
| `buffer-list` |  |  | [{name, file, modified, size}] | read |  |  | 開いているバッファの一覧を返す |
| `buffer-menu-mode` |  |  |  | write | ✓ |  | Buffer Menu モードにする。C-x C-b のバッファの一覧。RET・f でその行のバッファへ、g 作り直す、q 閉じる |
| `buffer-menu-this-window` | `RET (buffer-menu-mode)` `f (buffer-menu-mode)` |  | バッファ名 | write | ✓ |  | *Buffer List* のポイントの行のバッファをこの窓に出す（RET・f） |
| `buffer-name` |  |  | 名前 | read |  |  | いまのバッファの名前を返す |
| `buffer-string` |  |  | 全文 | read |  |  | バッファの全文を返す |
| `buffer-substring` |  | **start**:integer<br>**end**:integer | 文字列 | read |  |  | start から end までの文字列を返す |
| `c++-mode` |  |  |  | write | ✓ |  | C++ モードにする。C++ の編集。 |
| `c-insert-block` | `C-c C-b (c-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `c-mode` |  |  |  | write | ✓ |  | C モードにする。C 言語の編集。TAB・RET で字下げ、} で字下げし直す。 |
| `call-command` |  | **name**:string<br>args:object=`{}` | コマンドの戻り値 | write |  |  | 名前 name のコマンドを引数 args で呼び、戻り値を返す（ツールの一覧に無いコマンドを呼ぶとき） |
| `call-last-kbd-macro` | `C-x e` | count:integer=`1` |  | write |  |  | 最後に記録したマクロを count 回流す（C-x e。続けて e で繰り返す。C-u 0 で誤りが出るまで） |
| `capitalize-word` | `M-c` |  |  | write |  |  | （未実装）未実装 |
| `cd` |  | **directory**:string | 新しいディレクトリ | write | ✓ | ✓ | いまのバッファのカレントディレクトリ（default-directory）を directory にする |
| `clear-minibuffer-history` |  | name:string=null |  | write |  | ✓ | ミニバッファの履歴を消す（name を省くと全部。保存した履歴からも） |
| `comment-dwim` | `M-;` |  |  | write | ✓ |  | 領域か今の行のコメントを付け外す（M-;） |
| `comment-line` | `C-x C-;` | count:integer=`1` |  | write | ✓ |  | 行を行コメントにする・戻す（C-x C-;。領域があれば領域の行。モードのコメントの書き方を使う） |
| `compilation-mode` |  |  |  | write | ✓ |  | Compilation モードにする。M-x compile の出力。RET・C-c C-c でエラーの場所へ、g で再実行、C-c C-k で止める |
| `compilation-next-error` | `n (compilation-mode)` |  |  | write | ✓ |  | *compilation* の中で次のエラーの行へ移る（n） |
| `compilation-previous-error` | `p (compilation-mode)` |  |  | write | ✓ |  | *compilation* の中で前のエラーの行へ移る（p） |
| `compile` |  | command:string=null<br>directory:string=null | {command, directory} | write | ✓ | ✓ | プロジェクトのビルドのコマンドを裏で走らせ、出力を *compilation* に出す（既定はプロジェクトの種類から決める） |
| `compile-goto-error` | `C-c C-c (compilation-mode)` `RET (compilation-mode)` |  |  | write | ✓ |  | *compilation* でポイントの行のエラーの場所へ（RET・C-c C-c） |
| `completing-read-candidates` |  | **kind**:string<br>input:string=`""` | [候補] | read |  |  | 補完の候補を返す（kind: command・buffer・file） |
| `completion-list-mode` |  |  |  | write | ✓ |  | Completion List モードにする。*Completions* |
| `copy-to-register` | `C-x r s` `C-x r x` | **register**:string |  | write | ✓ | ✓ | 領域をレジスタに写す（C-x r s） |
| `create-file` |  | **path**:string<br>**text**:string | 行数 | write | ✓ |  | ファイル path の中身を text にして保存する（新しいファイル・小さなファイルを一度に書く。大きなファイルは apply-patch で部分を） |
| `current-message` |  |  | 文言 | read |  |  | エコー領域の文言を返す |
| `customize` |  |  |  | write |  |  | 設定項目と顔（色）を *Customize* に並べて変える・保存する（M-x customize・⌘,） |
| `customize-group` |  | **group**:string |  | write |  | ✓ | グループの設定項目だけを並べる |
| `customize-mode` |  |  |  | write | ✓ |  | Custom モードにする。設定項目と顔の一覧。RET 変える・C-c C-c 保存・r 既定に戻す |
| `customize-next` | `TAB (customize-mode)` `n (customize-mode)` |  |  | write |  |  | 次の項目へ（n・TAB） |
| `customize-option` |  | **name**:string |  | write |  | ✓ | 設定項目を一つだけ出す |
| `customize-previous` | `<backtab> (customize-mode)` `p (customize-mode)` |  |  | write |  |  | 前の項目へ（p・S-TAB） |
| `customize-refresh` |  |  |  | write |  |  | *Customize* を読み直す（g） |
| `customize-reset` | `r (customize-mode)` |  |  | write |  |  | ポイントの項目を既定に戻す（r） |
| `customize-save` | `C-c C-c (customize-mode)` `s (customize-mode)` |  |  | write |  |  | 変えた値を custom ファイル（~/.nem/custom.json）に保存する（C-c C-c） |
| `customize-set` | `RET (customize-mode)` |  |  | write |  |  | ポイントの項目の値を変える（真偽値は切り替え。顔は「fg=#c03030 bold」のように） |
| `dabbrev-expand` | `M-/` |  |  | write | ✓ |  | ポイントの前の語を、バッファにある語で補う（M-/。続けて押すと次の候補。近い順: 前 → 後ろ → ほかのバッファ） |
| `delete-backward-char` | `C-h` `DEL` | count:integer=`1` |  | write | ✓ |  | ポイントの前の count 文字を消す |
| `delete-char` | `<deletechar>` `C-d` | count:integer=`1` |  | write | ✓ |  | ポイントの後ろの count 文字を消す（負なら前） |
| `delete-frame` | `C-x 5 0` |  |  | write | ✓ |  | いまのフレームを閉じる（C-x 5 0） |
| `delete-kbd-macro` |  | **name**:string |  | write |  | ✓ | 名前を付けたマクロを消す（保存からも） |
| `delete-other-frames` | `C-x 5 1` |  |  | write | ✓ |  | いまのフレームだけを残す（C-x 5 1） |
| `delete-other-windows` | `C-x 1` |  |  | write | ✓ |  | いまの窓だけにする |
| `delete-region` |  | **start**:integer<br>**end**:integer | 消した文字列 | write | ✓ |  | start から end までを消す（kill ring には入れない） |
| `delete-window` | `C-x 0` |  |  | write | ✓ |  | いまの窓を閉じる |
| `describe-bindings` | `<f1> b` |  |  | write |  |  | いまのバッファで効くキーの一覧を *Help* に出す（<f1> b） |
| `describe-coding-system` |  |  | {coding, eol, bom, name} | read |  |  | いまのバッファの文字コード・改行を返す |
| `describe-command` | `<f1> f` `<f1> x` | **name**:string | 説明の文 | read |  | ✓ | コマンドの説明・引数・キーを返す。対話（<f1> x・M-x）では *Help* にも出す（外の口・JS から呼んだときは窓を変えない） |
| `describe-kbd-macro` |  |  |  | write |  |  | 最後のマクロの中身を *Help* に出す（コマンドと引数の列） |
| `describe-key` | `<f1> k` |  |  | write |  |  | キー列に割り当てられたコマンドの説明を *Help* に出す（<f1> k） |
| `describe-key-briefly` | `<f1> c` |  |  | write |  |  | キー列に割り当てられたコマンドの名前をエコー領域に出す（<f1> c） |
| `describe-mode` | `<f1> m` `h (special-mode)` |  |  | write |  |  | いまのバッファのモードの説明とキーを *Help* に出す |
| `describe-option` | `<f1> o` `<f1> v` | **name**:string |  | write |  | ✓ | 設定項目の説明を *Help* に出す |
| `digit-argument` | `M-0` `M-1` `M-2` `M-3` `M-4` `M-5` `M-6` `M-7` `M-8` `M-9` |  |  | write |  |  | 前置引数の数字（M-0〜M-9） |
| `dired` | `C-x d` | **directory**:string | バッファ名 | write | ✓ | ✓ | ディレクトリのファイルの一覧を開く（C-x d） |
| `dired-do-copy` | `C (dired-mode)` | **to**:string |  | write | ✓ | ✓ | ポイントの行のファイルを写す（C。行き先がディレクトリならその中へ） |
| `dired-do-flagged-delete` | `x (dired-mode)` | confirm:boolean=`false` | 消した数 | write | ✓ | ✓ | 消す印のあるファイルを消す（x。確かめてから。既定はゴミ箱へ移す） |
| `dired-find-file` | `RET (dired-mode)` `f (dired-mode)` |  |  | write | ✓ |  | ポイントの行のファイルを開く（ディレクトリなら Dired で）（f・RET） |
| `dired-flag-file-deletion` | `d (dired-mode)` | count:integer=`1` |  | write | ✓ |  | ポイントの行に消す印（D）を付けて次の行へ（d） |
| `dired-list` |  |  | {directory, entries: [{name, dir, size, modified, flagged}]} | read |  |  | Dired の一覧を返す |
| `dired-mode` |  |  |  | write | ✓ |  | Dired モードにする。ファイルの一覧。d 消す印・u 印を外す・x 印のものを消す・C 写す・RET/f 開く・^ 上へ・s 並べ替え・g 読み直し・q 閉じる |
| `dired-next-line` | `<down> (dired-mode)` `C-n (dired-mode)` `SPC (dired-mode)` `n (dired-mode)` | count:integer=`1` |  | write | ✓ |  | 次の行のファイル名へ |
| `dired-other-frame` | `C-x 5 d` | **directory**:string | バッファ名 | write | ✓ | ✓ | Dired を新しいフレームで開く（C-x 5 d） |
| `dired-previous-line` | `<up> (dired-mode)` `C-p (dired-mode)` `p (dired-mode)` | count:integer=`1` |  | write | ✓ |  | 前の行のファイル名へ |
| `dired-sort-toggle-or-edit` | `s (dired-mode)` |  |  | write | ✓ |  | 名前順と日付順（新しい順）を切り替える（s） |
| `dired-unmark` | `u (dired-mode)` | count:integer=`1` |  | write | ✓ |  | ポイントの行の印を外して次の行へ（u） |
| `dired-up-directory` | `^ (dired-mode)` |  |  | write | ✓ |  | 一つ上のディレクトリの Dired へ（^） |
| `downcase-word` | `M-l` |  |  | write |  |  | （未実装）未実装 |
| `end-kbd-macro` | `C-x )` |  | 記録したコマンドの数 | write |  |  | キーボードマクロの記録を終える（C-x )） |
| `end-of-buffer` | `M->` `> (special-mode)` |  |  | write | ✓ |  | バッファの末尾へ（元の位置にマークを置く） |
| `erase-buffer` |  |  |  | write | ✓ |  | いまのバッファを空にする |
| `eval-expression` | `M-:` `M-ESC :` | **code**:string | 結果の文字列 | write | ✓ | ✓ | JavaScript の式 code を評価する |
| `exchange-point-and-mark` | `C-x C-x` |  |  | write | ✓ |  | ポイントとマークを入れ替える |
| `execute-extended-command` | `M-x` | **command**:string<br>prefix:integer=null |  | write |  | ✓ | 名前でコマンドを実行する（M-x） |
| `exit-minibuffer` | `C-j (minibuffer)` `C-m (minibuffer)` `RET (minibuffer)` |  |  | write |  |  | ミニバッファの入力を確定する |
| `fill-paragraph` | `M-q` |  |  | write | ✓ |  | 段落を fill-column の幅に詰め直す（M-q。行頭の // や # はそろえる） |
| `find-file` | `C-x C-f` | **path**:string | バッファ名 | write | ✓ | ✓ | ファイルを開いて表示する（無ければ新しいバッファ） |
| `find-file-other-frame` | `C-x 5 C-f` `C-x 5 f` | **path**:string | バッファ名 | write | ✓ | ✓ | ファイルを新しいフレームで開く（C-x 5 f） |
| `forward-char` | `<right>` `C-f` | count:integer=`1` |  | write | ✓ |  | ポイントを count 文字進める |
| `forward-word` | `M-f` | count:integer=`1` |  | write | ✓ |  | count 語進める |
| `frame-list` |  |  | [{id, buffer, windows, selected}] | read |  |  | フレームの一覧を返す |
| `fundamental-mode` |  |  |  | write | ✓ |  | Fundamental モードにする。特別な扱いの無いモード |
| `get-option` |  | **name**:string | 値 | read |  |  | 設定項目の値を返す（いまのバッファでの値） |
| `goto-char` |  | **position**:integer | 移った位置（バッファの範囲に寄せたもの） | write | ✓ | ✓ | 位置 position へ移る |
| `goto-line` | `M-g M-g` `M-g g` | **line**:integer | 移った位置 | write | ✓ | ✓ | line 行目（1 始まり）の行頭へ移る |
| `grep` |  | pattern:string=null<br>directory:string=null<br>command:string=null<br>limit:integer=`200` | pattern を渡したとき: 結果の行と件数 | write | ✓ | ✓ | ファイルの中を探して結果を *grep* に出す（C-x ` で次の結果へ）。pattern を渡すと待って結果の行（ファイル:行:本文）を返す（AI・MCP 向け） |
| `grep-mode` |  |  |  | write | ✓ |  | Grep モードにする。M-x grep の結果。RET・C-c C-c で場所へ、n / p で次・前の結果、g でもう一度 |
| `help-for-help` | `<f1> <f1>` `<f1> ?` `<help>` |  |  | write |  |  | ヘルプのキーの一覧（<f1> <f1>） |
| `help-mode` |  |  |  | write | ✓ |  | Help モードにする。*Help*・*Apropos* など |
| `help-with-tutorial` | `<f1> t` |  |  | write |  |  | nem の基本の操作の一覧（Survival Card と同じ粒度・<f1> t。本格的なチュートリアルは後で） |
| `indent-for-tab-command` | `C-i` `TAB` |  |  | write | ✓ |  | モードの規則で行を字下げする（モードに字下げが無ければタブを挿入する） |
| `insert` |  | **text**:string | 挿入した後の位置 | write | ✓ | ✓ | ポイントに text を挿入し、ポイントをその後ろへ |
| `insert-register` | `C-x r g` `C-x r i` | **register**:string |  | write | ✓ | ✓ | レジスタの文字列をポイントに入れる（C-x r i） |
| `isearch-backward` | `C-r` |  |  | write |  |  | インクリメンタル検索（後方）。記録では search-backward になる |
| `isearch-backward-regexp` | `C-M-r` |  |  | write |  |  | 正規表現のインクリメンタル検索（後方・C-M-r）。記録では re-search-backward になる |
| `isearch-forward` | `C-s` |  |  | write |  |  | インクリメンタル検索（前方）。記録では search-forward になる |
| `isearch-forward-regexp` | `C-M-s` |  |  | write |  |  | 正規表現のインクリメンタル検索（前方・C-M-s）。記録では re-search-forward になる |
| `java-mode` |  |  |  | write | ✓ |  | Java モードにする。Java の編集。 |
| `js-mode` |  |  |  | write | ✓ |  | JavaScript モードにする。JavaScript・TypeScript の編集。 |
| `jump-to-register` | `C-x r j` | **register**:string |  | write | ✓ | ✓ | レジスタに覚えた位置へ飛ぶ（C-x r j） |
| `kbd-macro-contents` |  | name:string=null | [{name, args}] | read |  |  | 最後のマクロ（または name のマクロ）の中身を返す。AI のツールコールと同じ形 |
| `keyboard-escape-quit` | `M-ESC ESC` |  |  | write |  |  | いまの「状態」を抜ける（ESC ESC ESC）: ミニバッファを閉じる・領域の強調をやめる・ほかの窓を閉じる、のどれか一つ（Emacs と同じ順） |
| `keyboard-quit` | `C-g` `C-g (minibuffer)` |  |  | write |  |  | いまの操作をやめる |
| `kill-buffer` | `C-x k` | name:string=null |  | write | ✓ | ✓ | バッファを閉じる（省略でいまのバッファ） |
| `kill-compilation` | `C-c C-k (compilation-mode)` |  |  | write | ✓ |  | 走っているコンパイルを止める（C-c C-k） |
| `kill-line` | `C-k` | count:integer=null |  | write | ✓ |  | 行末まで切り取る（行末なら改行を）。count を与えると count 行を改行ごと |
| `kill-region` | `C-w` |  |  | write | ✓ |  | 領域を切り取る |
| `kill-ring-save` | `M-w` |  |  | write | ✓ |  | 領域をコピーする |
| `kill-word` | `M-d` | count:integer=`1` |  | write | ✓ |  | count 語を切り取る（負なら前の語） |
| `kmacro-end-or-call-macro` | `<f4>` | count:integer=`1` |  | write |  |  | 記録中なら終え、そうでなければ最後のマクロを流す（F4） |
| `kmacro-start-or-end` | `<f3>` |  |  | write |  |  | 記録していなければ始め、記録中なら終える（F3・F4 の口） |
| `list-buffers` | `C-x C-b` |  |  | write | ✓ |  | バッファの一覧を *Buffer List* に出す（RET・f でその行のバッファへ） |
| `list-kbd-macros` |  |  | {名前: [{name, args}]} | write |  |  | 名前を付けたマクロの一覧を返す（*Help* にも出す） |
| `list-options` |  |  | [{name, type, value, default, doc, scope, group, local}] | read |  |  | 設定項目の一覧を返す |
| `llm` |  |  |  | write | ✓ |  | 領域を選んだ LLM に渡し、応答で置き換える |
| `llm-list-models` |  |  |  | write | ✓ |  | 選んでいる LLM のモデル一覧をバッファに出す |
| `llm-select-provider` |  | **provider**:string<br>model:string=null | 提供元とモデルの表示 | write |  | ✓ | M-x llm・M-x ai で使う LLM の提供元を選び、続けてモデルを選ぶ（どちらも TAB で補完） |
| `llm-set-api-key` |  |  |  | never | ✓ |  | API キーをキーチェーンに保存する（提供元は TAB で補完） |
| `llm-set-model` |  | **model**:string | 提供元とモデルの表示 | write |  | ✓ | 選んでいる LLM のモデルを変える（提供元にあるモデルを TAB で補完） |
| `load-file` |  | **path**:string | ok | write | ✓ | ✓ | JavaScript のファイルを nem に読み込む（拡張。誤りがあれば投げる） |
| `make-frame` | `C-x 5 2` |  | フレームの数 | write | ✓ |  | 新しいフレーム（macOS の窓）を作り、いまのバッファを出す（C-x 5 2） |
| `mark-paragraph` | `M-h` |  |  | write | ✓ |  | 段落を領域にする（M-h） |
| `mark-whole-buffer` | `C-x h` |  |  | write | ✓ |  | バッファ全体を領域にする |
| `markdown-enter` | `RET (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-insert-bold` | `C-c C-s b (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-insert-code` | `C-c C-s c (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-insert-italic` | `C-c C-s i (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-insert-link` | `C-c C-l (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-insert-strike` | `C-c C-s s (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-mode` |  |  |  | write | ✓ |  | Markdown モードにする。Markdown の編集。見出し・強調・コード（言語ごとに色付け）・リンク・リスト・表を見た目で出す。C-c C-c p でプレビュー |
| `markdown-next-heading` | `C-c C-n (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-previous-heading` | `C-c C-p (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `markdown-toggle-checkbox` | `C-c C-x (markdown-mode)` | args:object=null |  | write | ✓ |  | JavaScript で定義 |
| `minibuffer-complete` | `TAB (minibuffer)` |  |  | write |  |  | ミニバッファの入力を候補の共通の頭まで補完する。伸ばせなければ候補の一覧を出す（TAB） |
| `minibuffer-complete-word` | `SPC (minibuffer)` |  |  | write |  |  | ミニバッファの入力を次の語の区切りまで補完する（SPC。補完の無いところでは空白を入れる） |
| `minibuffer-completion-help` |  |  |  | write |  |  | ミニバッファの入力に合う候補の一覧を *Completions* に出す（?） |
| `minibuffer-history` |  | name:string=`"minibuffer"` | [入力]（古い順） | read |  |  | ミニバッファの履歴を返す（name: command・file・buffer・minibuffer など） |
| `mode-info` |  |  | {major, lighter, minor: [名前]} | read |  |  | いまのバッファのモードを返す |
| `move-beginning-of-line` | `<home>` `C-a` |  |  | write | ✓ |  | 行頭へ |
| `move-end-of-line` | `<end>` `C-e` |  |  | write | ✓ |  | 行末へ |
| `name-last-kbd-macro` |  | **name**:string |  | write |  | ✓ | 最後のマクロに名前を付けてコマンドにする（M-x で呼べ、AI のツールにもなる） |
| `negative-argument` | `M--` |  |  | write |  |  | 前置引数を負にする（M--） |
| `newline` | `C-j` `C-m` `RET` `S-RET` | count:integer=`1` |  | write | ✓ |  | 改行を count 個挿入する |
| `next-error` | `C-x `` `M-g M-n` `M-g n` | count:integer=`1` |  | write | ✓ |  | 次のエラーの場所へ（C-x `・M-g n） |
| `next-history-element` | `<down> (minibuffer)` `M-n (minibuffer)` |  |  | write |  |  | ミニバッファに履歴の一つ後の入力を出す（M-n・↓） |
| `next-line` | `<down>` `C-n` | count:integer=`1` |  | write | ✓ |  | count 行下へ（桁を保つ） |
| `open-line` | `C-o` | count:integer=`1` |  | write | ✓ |  | ポイントの後ろに改行を count 個入れる（ポイントは動かない） |
| `other-frame` | `C-x 5 o` | count:integer=`1` |  | write | ✓ |  | count 個先のフレームへ（C-x 5 o） |
| `other-window` | `C-x o` | count:integer=`1` |  | write | ✓ |  | count 個先の窓を選ぶ |
| `point` |  |  | 0 始まりの文字位置 | read |  |  | ポイントの位置を返す |
| `point-to-register` | `C-x r SPC` | **register**:string |  | write | ✓ | ✓ | ポイントの位置をレジスタに覚える（C-x r SPC） |
| `preview-buffer` | `C-c C-c p (markdown-mode)` |  | プレビューできたか | write |  |  | バッファのプレビューを別の窓に出す（Markdown など。打つと追従する） |
| `previous-error` | `M-g M-p` `M-g p` | count:integer=`1` |  | write | ✓ |  | 前のエラーの場所へ（M-g p） |
| `previous-history-element` | `<up> (minibuffer)` `M-p (minibuffer)` |  |  | write |  |  | ミニバッファに履歴の一つ前の入力を出す（M-p・↑） |
| `previous-line` | `<up>` `C-p` | count:integer=`1` |  | write | ✓ |  | count 行上へ（桁を保つ） |
| `prog-mode` |  |  |  | write | ✓ |  | Prog モードにする。プログラムの編集の親。TAB・RET で字下げ、C-x C-; / M-; で行コメントを付け外し |
| `project-info` |  |  | {root, type, command} か null | read |  |  | 今のディレクトリのプロジェクト（根・種類・既定のコマンド）を返す |
| `pwd` |  |  | ディレクトリ | read |  |  | いまのバッファのカレントディレクトリを示す |
| `query-replace` | `M-%` | **from**:string<br>**to**:string<br>answers:string=null | 置き換えた数 | write |  | ✓ | 一致を一つずつ確かめながら置き換える（M-%。領域があれば領域の中だけ） |
| `query-replace-regexp` | `C-M-%` | **from**:string<br>**to**:string<br>answers:string=null | 置き換えた数 | write |  | ✓ | 正規表現の一致を一つずつ確かめながら置き換える（C-M-%） |
| `quit-window` | `q (special-mode)` |  |  | write | ✓ |  | この窓から今のバッファを外し、前のバッファを出す（q） |
| `re-search-backward` |  | **regexp**:string<br>count:integer=`1` | 移った位置 | write | ✓ | ✓ | ポイントから前へ正規表現 regexp を探し、count 個目の一致の頭へ移る |
| `re-search-forward` |  | **regexp**:string<br>count:integer=`1` | 移った位置 | write | ✓ | ✓ | ポイントから後ろへ正規表現 regexp を探し、count 個目の一致の後ろへ移る |
| `read-only-mode` | `C-x C-q` | arg:integer=null |  | write | ✓ |  | read-only-mode を入り切りする（arg: 1 で入れる、0 で切る、省略で反転）。バッファを読み取り専用にする・戻す（C-x C-q） |
| `recenter-top-bottom` | `C-l` |  |  | write | ✓ |  | ポイントの行を窓の中央に |
| `recompile` |  |  |  | write | ✓ |  | 最後のコンパイルをもう一度（*compilation* で g） |
| `redo` |  |  |  | write |  |  | （未実装）未実装 |
| `region` |  |  | {start, end, text, active} か null | read |  |  | 領域を返す（マークが無ければ null。active は強調されている＝使ってよい領域か） |
| `replace-text` |  | **old**:string<br>**new**:string<br>all:boolean=`false`<br>buffer:string=null | 置き換えた数と行 | write | ✓ |  | 文字列 old をちょうど 1 か所だけ new に置き換える（小さな修正。0 か所・複数なら書き換えずに行番号を返す。all が真なら全部） |
| `revert-buffer` | `g (special-mode)` |  |  | write | ✓ |  | ファイルの内容で読み直す（編集は捨てる。Dired では一覧を読み直す・g） |
| `revert-buffer-with-coding-system` | `C-x RET r` | coding:string=null |  | write | ✓ | ✓ | ファイルを文字コードを指定して読み直す（C-x RET r。省略なら判定し直す） |
| `save-buffer` | `C-x C-s` | path:string=null |  | write | ✓ | ✓ | バッファを保存する。ファイルが無ければ path に |
| `save-buffers-kill-terminal` | `C-x C-c` |  |  | never |  |  | 終了する（未保存があれば確かめる） |
| `save-options` |  |  | 保存したパス | write | ✓ |  | 設定（全体の値のうち既定と違うもの）を custom ファイル（~/.nem/custom.json）に保存する |
| `scroll-down-command` | `<prior>` `M-v` `DEL (special-mode)` | lines:integer=null |  | write | ✓ |  | 上へスクロールする（M-v） |
| `scroll-up-command` | `<next>` `C-v` `SPC (special-mode)` | lines:integer=null |  | write | ✓ |  | 下へスクロールする（C-v） |
| `search-backward` |  | **string**:string<br>count:integer=`1` | 移った位置 | write | ✓ | ✓ | ポイントから前へ string を探し、count 個目の一致の頭へ移る |
| `search-forward` |  | **string**:string<br>count:integer=`1` | 移った位置 | write | ✓ | ✓ | ポイントから後ろへ string を探し、count 個目の一致の後ろへ移る |
| `search-lines` |  | **regexp**:string<br>limit:integer=`100`<br>buffer:string=null | 「行番号\| 本文」の行 | read |  |  | 正規表現（ICU）に合う行を行番号つきで返す（大きなファイルの中で場所を探す。Emacs の occur） |
| `self-insert-command` |  | **text**:string<br>count:integer=`1` |  | write | ✓ |  | 打った文字 text を count 回挿入する |
| `set-buffer-file-coding-system` | `C-x RET f` | coding:string=null<br>eol:string=null |  | write | ✓ | ✓ | 保存するときの文字コード・改行を変える（C-x RET f。例: cp932-dos・utf-8-with-signature-unix で BOM 付き） |
| `set-mark` |  | **position**:integer |  | write | ✓ |  | 位置 position にマークを置き、領域を有効にする |
| `set-mark-command` | `C-@` `C-SPC` |  |  | write | ✓ |  | ポイントにマークを置き、領域を有効にする |
| `set-option` |  | **name**:string<br>**value**:any<br>local:boolean=`false` |  | write | ✓ | ✓ | 設定項目 name に value を設定する（local: いまのバッファにだけ） |
| `shell` |  |  | バッファ名 | write | ✓ |  | バッファの中でシェルを開く（M-x terminal と同じ。行単位の shell-mode は保留） |
| `shell-command` | `M-!` | **command**:string<br>insert:boolean=`false` | {status, output, timedOut}（& のときは端末のバッファ名） | write | ✓ | ✓ | シェルのコマンドを走らせて出力を見せる（M-!。insert が真ならポイントに入れる・C-u M-!） |
| `shell-command-on-region` | `M-\|` | **command**:string<br>replace:boolean=`false` | {status, output, timedOut} | write | ✓ | ✓ | 領域を標準入力にしてシェルのコマンドを走らせる（M-\|。replace が真なら領域を出力で置き換える・C-u M-\|） |
| `siri` |  |  |  | write | ✓ |  | 領域を Apple Intelligence（端末内モデル）に渡し、応答で置き換える |
| `sleep-for` |  | seconds:integer=`1` |  | read |  |  | seconds 秒待つ（タイマーやアニメーション・外の処理が進むのを待ってから確かめる。最大 10 秒） |
| `special-mode` |  |  |  | write | ✓ |  | Special モードにする。読み取り専用の一覧・表示の親。q 閉じる・g 読み直す・SPC / DEL 頁を送る・戻す・< > 先頭・末尾・h モードの説明 |
| `split-window-below` | `C-x 2` |  |  | write | ✓ |  | 窓を上下に分ける |
| `split-window-right` | `C-x 3` |  |  | write | ✓ |  | 窓を左右に分ける |
| `start-kbd-macro` | `C-x (` | append:boolean=`false` |  | write |  | ✓ | キーボードマクロの記録を始める（C-x (。append が真なら直前のマクロに足す・C-u C-x (） |
| `swift-mode` |  |  |  | write | ✓ |  | Swift モードにする。Swift の編集。 |
| `switch-to-buffer` | `C-x b` | **name**:string | バッファ名 | write | ✓ | ✓ | 名前 name のバッファへ切り替える（無ければ作る） |
| `switch-to-buffer-other-frame` | `C-x 5 b` | **name**:string | バッファ名 | write | ✓ | ✓ | バッファを新しいフレームで出す（C-x 5 b） |
| `terminal` |  | command:string=null | バッファ名 | write | ✓ | ✓ | バッファの中で端末を開く（command を省くとログインシェル） |
| `terminal-char-mode` | `C-c C-k (terminal)` |  |  | write | ✓ |  | キーを端末へ送る状態に戻す |
| `terminal-copy-mode` | `C-c C-j (terminal)` |  |  | write | ✓ |  | エディタ操作の状態にする（読み取り専用で移動・検索・コピー。C-c C-k で戻る） |
| `terminal-interrupt` | `C-c C-c (terminal)` |  |  | write | ✓ |  | 端末へ C-c を送る（C-c C-c） |
| `terminal-mouse` |  | **event**:string<br>**col**:integer<br>**row**:integer<br>button:integer=`0`<br>modifiers:string=`""` | 送ったか | write |  |  | 端末の中のアプリへマウスの事象を送る（アプリがマウスを求めているときだけ。求めていなければ false） |
| `terminal-paste` |  | text:string=null |  | write | ✓ |  | 端末へ貼り付ける（相手が対応していれば bracketed paste で囲む） |
| `terminal-screen` |  |  | {lines, cursor: {row, col}, rows, cols, title, alt_screen, running} | read |  |  | 端末の画面を読む |
| `terminal-send-key` |  | **key**:string |  | write | ✓ |  | 端末へキーを送る（Emacs の表記: RET、C-c、<up>、M-f など） |
| `terminal-send-string` |  | **text**:string |  | write | ✓ |  | 端末へ文字列をそのまま送る（打鍵と同じ） |
| `text-mode` |  |  |  | write | ✓ |  | Text モードにする。文章の編集の親。M-q で段落を詰め直す。auto-fill-mode で打ちながら折り返せる |
| `transpose-chars` | `C-t` |  |  | write |  |  | （未実装）未実装 |
| `undo` | `C-/` `C-_` `C-x u` | count:integer=`1` |  | write | ✓ |  | count 回取り消す |
| `universal-argument` | `C-u` |  |  | write |  |  | 前置引数を始める（C-u: 4、C-u C-u: 16、C-u 数字） |
| `upcase-word` | `M-u` |  |  | write |  |  | （未実装）未実装 |
| `where-is` | `<f1> w` | **name**:string | キー列か null | write |  | ✓ | コマンドに割り当てられたキーを示す |
| `window-list` |  |  | [{index, buffer, point, selected}] | read |  |  | 窓の一覧を返す |
| `write-file` | `C-x C-w` | **path**:string |  | write | ✓ | ✓ | バッファを path に保存し、以後そのファイルにする |
| `yank` | `C-y` |  |  | write | ✓ |  | 最後に切り取った（他のアプリでコピーした）文字列を貼る（端末では端末へ貼る） |
| `yank-pop` | `M-y` | count:integer=`1` |  | write | ✓ |  | 直前に貼った文字列を、kill ring の一つ前のものに入れ替える（M-y。C-y の直後だけ） |
