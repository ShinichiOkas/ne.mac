# 基本の操作 = GNU Emacs Survival Card（docs/survival.pdf）

**師匠の決定（2026-11-29・原文）**: 「あと、基本的なemacsの操作とは一体何？と言うのが曖昧なので、docs/survival.pdfに書いてある操作を基本としよう」

ne の「基本の Emacs 操作」は、`docs/survival.pdf`（GNU Emacs Survival Card for version 31）に載っている操作とする。キーも同じにする。下の表が対応状況（✅ 済・⚠ 一部・❌ まだ・🟦 決めることあり）。

| 区分 | 操作 | 状況 |
|---|---|---|
| Running | C-x C-c・C-x C-f・C-x C-s・C-x k・C-g・C-x u | ✅ |
| Moving About | C-l・C-x b・M-<・M->・M-g M-g | ✅ |
| Multiple Windows | C-x 0・C-x 1・C-x 2・C-x 3・C-x o | ✅ |
| Regions | C-SPC・C-x h | ✅ |
|  | M-h（段落を選ぶ） | ❌ |
| Killing and Copying | C-w・M-w・C-k・M-DEL・C-y | ✅ |
|  | M-y（前の kill に入れ替える） | ❌ 口だけ |
| Searching | C-s・C-r・RET・繰り返し | ✅ |
|  | M-C-s・M-C-r（正規表現の isearch） | ❌ |
| Tags | M-.・M-,・M-x tags-query-replace | ❌ |
| Compiling | M-x compile・C-c C-c・C-x ` | ❌ |
| Dired | C-x d・d・~・u・x・C・g・f・s | ❌ 口だけ |
| Mail | M-x rmail・q・h・d・x・C-x m・C-c C-c・C-c C-f C-c | 🟦 |
| Miscellaneous | M-q・M-/・M-x revert-buffer | ❌（M-q は口だけ） |
|  | C-z（最小化） | ❌ |
| Query Replace | M-%・M-C-%、応答 SPC , DEL ! ^ RET C-r | ❌ 口だけ |
| Regular Expressions | Emacs の正規表現の書き方（`\( \)`・`\|`・`\<`・`\>`・`\w` など） | 🟦 |
| Registers | C-x r s・C-x r i・C-x r SPC・C-x r j | ❌ |
| Rectangles | C-x r r・k・y・t・o・c | ❌ |
| Shells | M-x shell | ⚠ M-x terminal はある（shell は口だけ） |
|  | M-!・M-\|・C-u M-\| | ❌ |
| Spelling Check | M-$・M-x ispell-region・ispell-buffer | ❌（macOS の綴りの検査を使う） |
| International | C-\・C-x RET C-\・list-input-methods（IME の切り替え） | ❌ |
|  | C-x RET c・find-file-literally・coding system の各コマンド | ❌（いまは UTF-8 だけ） |
| Keyboard Macros | C-x (・C-x )・C-x e・C-u C-x (・name-last-kbd-macro | ❌（記録の口は AD-2 で済み） |
| Simple Customization | M-x customize | ❌（前提の設定項目は S004 で済み） |
| Getting Help | M-x の TAB・SPC 補完 | ✅ |
|  | C-h（ヘルプの前置き）・C-h t・C-h i・C-h a・C-h k・C-h m | 🟦 C-h はいま DEL（後ろの 1 文字を消す）に割り当て。describe-mode はある |
