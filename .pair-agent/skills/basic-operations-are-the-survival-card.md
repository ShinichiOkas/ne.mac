---
name: 基本の操作は GNU Emacs Survival Card
description: ne.mac の「基本の Emacs 操作」は GNU Emacs Survival Card v31（refcards。リポジトリには置かない）に載っている操作とキー。対応状況は docs/survival.md
type: domain
maturity: confirmed
confirmed_by: 師匠
confirmed_at: 2026-11-29
occurrences: 1
scope: ne.mac
---
**師匠の決定（原文 2026-11-29）**: 「あと、基本的なemacsの操作とは一体何？と言うのが曖昧なので、docs/survival.pdfに書いてある操作を基本としよう」

- 「基本の操作」を問われたら、GNU Emacs Survival Card v31 に載っている操作とキーを指す（対応の一覧は docs/survival.md）。範囲の判断に一般論（Emacs の全機能・自分の思う基本）を持ち込まない
- キーはカードと同じにする。違える（mac の慣習に合わせるなど）ときは師匠の判断を取る
- 対応状況は docs/survival.md の表で持ち、実装したら更新する
- カードと違える点（師匠 2026-11-29「1.そのまま。2.基本からはずす 3. OK」）: C-h は DEL のまま・ヘルプは `<f1>`／Mail は外す／正規表現は ICU に統一（Emacs 流は保留。同日に改め）／文字コードは UTF-8・CP932、改行は LF・CRLF。保留の一覧は docs/survival.md

- **古い流儀は無理せず保留**（師匠 2026-11-29 原文「Emacsの流儀で古すぎて今の流儀に合わないことは無理せず保留する。ispellなども今の流儀に合わないでしょう。他にもあれば問いにしてください判断します」）: カードの項目でも、今の流儀（macOS・現代のエディタ）に合わないものは作らずに ⏸ にする。該当しそうなものは自分で決めず、推奨つきの問いにして師匠の判断を取る。ispell は保留

**Why:** 「基本」の範囲が曖昧だと、作る順序も完成の判定も決まらない。カードで範囲を固定する。
**How to apply:** 次に作るものを選ぶとき、docs/survival.md の ❌ から選ぶ。新しいキーを割り当てるときは、カードのキーとぶつからないか見る。
