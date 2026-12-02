# 基本の操作 = GNU Emacs Survival Card（v31）

**師匠の決定（2026-11-29・原文）**: 「あと、基本的なemacsの操作とは一体何？と言うのが曖昧なので、docs/survival.pdfに書いてある操作を基本としよう」

ne の「基本の Emacs 操作」は、GNU Emacs Survival Card v31（GNU の refcards: https://www.gnu.org/software/emacs/refcards/ 。一時的に参考にしただけでリポジトリには置かない・2026-11-29 師匠）に載っている操作とする。キーも同じにする。下の表が対応状況（✅ 済・⚠ 一部・❌ まだ・⏸ 保留・⛔ 基本から外す）。

**原則（2026-11-29 師匠・原文）**: 「Emacsの流儀で古すぎて今の流儀に合わないことは無理せず保留する。ispellなども今の流儀に合わないでしょう。他にもあれば問いにしてください判断します」→ 古い流儀の項目は ⏸ にし、該当しそうなものは師匠に問いとして出して判断を取る

**カードと違える点（2026-11-29 師匠の決定「1.そのまま。2.基本からはずす 3. OK」）**
1. **C-h は後ろの 1 文字を消すまま**（OS の入力の慣習。具体は osdepend）。ヘルプの前置きは `<f1>`（Emacs でも `<f1>` は C-h と同じヘルプの前置き）。カードの `C-h t` などは `<f1> t` で打つ
2. **Mail（rmail）は基本から外す**（mbox を読む作りは今の環境では実用的でない。メールの連携は OS 連携の側で考える）
3. ~~正規表現は打つところで Emacs 流を受けて直す~~ → **改め（同日・問い 1 に「推奨案に同意」）: 正規表現は今の書き方（ICU・PCRE 系: `( )`・`|`・`\b`）に統一する。Emacs 流の変換は保留**

**問いへの判断（2026-11-29 師匠・原文「5, UTF-8とCP932は対応しておく,同様に改行コードもLFとCRLFに対応しておく。そのほかは推奨案に同意」）**
| 項目 | 判断 |
|---|---|
| Tags（etags） | ⏸ 保留。M-. / M-, のキーは残し、中身は後で LSP |
| Rectangles | ⏸ 保留（後で今風の矩形・複数カーソルとして考える） |
| Registers | 作る |
| 文字コード | **UTF-8 と CP932 に対応。改行は LF と CRLF に対応**。ほかの文字コード・language-environment は保留 |
| 入力方式（C-\ など） | ⏸ 保留（IME に任せる） |
| Info（C-h i） | ⏸ 保留 |
| C-z | ⏸ 保留（最小化は OS の操作に任せる） |
| query-replace の C-r（再帰編集） | ⏸ 保留 |
| Dired のバックアップ印のキー（チルダ） | ⏸ 保留（バックアップファイルを作らない） |
| M-q | 作る |
| M-x shell | M-x terminal と同じにする。行単位の shell-mode は保留 |

| 区分 | 操作 | 状況 |
|---|---|---|
| Running | C-x C-c・C-x C-f・C-x C-s・C-x k・C-g・C-x u | ✅ |
| Moving About | C-l・C-x b・M-<・M->・M-g M-g | ✅ |
| Multiple Windows | C-x 0・C-x 1・C-x 2・C-x 3・C-x o | ✅ |
| Regions | C-SPC・C-x h | ✅ |
|  | M-h（段落を選ぶ） | ✅ |
| Killing and Copying | C-w・M-w・C-k・M-DEL・C-y | ✅ |
|  | M-y（前の kill に入れ替える） | ✅ |
| Searching | C-s・C-r・RET・繰り返し | ✅ |
|  | M-C-s・M-C-r（正規表現の isearch。書き方は ICU） | ✅ |
| Tags | M-.・M-,・M-x tags-query-replace | ⏸ 保留（後で LSP） |
| Compiling | M-x compile・C-c C-c・C-x `（今風に: 既定のコマンドはプロジェクトの種類から。make -k ではない。師匠 2026-11-29） | ✅ |
| Dired | C-x d・d・u・x・C・g・f・s（ほかに RET・n・p・^・q。x は今風にごみ箱相当へ移す） | ✅ |
|  | チルダのキー（バックアップに印） | ⏸ 保留 |
| Mail | M-x rmail・q・h・d・x・C-x m・C-c C-c・C-c C-f C-c | ⛔ 基本から外す |
| Miscellaneous | M-q・M-x revert-buffer | ✅ |
|  | M-/（dabbrev。近い順: 前 → 後ろ → ほかのバッファ） | ✅ |
|  | C-h i（Info） | ⏸ 保留 |
|  | C-z（最小化） | ⏸ 保留（最小化は OS の操作に任せる） |
| Query Replace | M-%・M-C-%、応答 SPC , DEL ! ^ RET | ✅（置換の書き方は ICU の $1） |
|  | 応答 C-r（再帰編集） | ⏸ 保留 |
| Regular Expressions | Emacs の正規表現の書き方（`\( \)`・`\|`・`\<`・`\>`・`\w` など） | ⏸ 保留（今の書き方 ICU に統一） |
| Registers | C-x r s・C-x r i・C-x r SPC・C-x r j | ✅ |
| Rectangles | C-x r r・k・y・t・o・c | ⏸ 保留 |
| Shells | M-x shell（= M-x terminal） | ✅ |
|  | M-!・M-\|・C-u M-\|（C-u M-! で挿入・末尾 & は端末で裏に） | ✅ |
| Spelling Check | M-$・M-x ispell-region・ispell-buffer | ⏸ 保留（今の流儀に合わない・師匠 2026-11-29） |
| International | C-\・C-x RET C-\・list-input-methods（IME の切り替え） | ⏸ 保留 |
|  | 文字コード UTF-8・CP932、改行 LF・CRLF（C-x RET f・C-x RET r） | ✅ |
|  | ほかの文字コード・find-file-literally・set-language-environment | ⏸ 保留 |
| Keyboard Macros | C-x (・C-x )・C-x e（e で繰り返し）・C-u C-x (・name-last-kbd-macro。F3 / F4 も | ✅（コマンドと引数の列で記録・AD-2） |
| Simple Customization | M-x customize（設定項目と顔。メニューの「設定…」からも） | ✅ |
| Getting Help | M-x の TAB・SPC 補完 | ✅ |
|  | `<f1>` k・c・w・x・o・a・m・b・`<f1>`（C-h の代わり。C-h は DEL のまま） | ✅ |
|  | `<f1>` t: nem の基本の操作の一覧（*nem Survival Card*。キーは実際の割り当てから）。本格的なチュートリアルは機能が落ち着いてから（師匠 2026-11-29） | ✅（簡易） |
