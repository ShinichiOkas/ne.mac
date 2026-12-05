import Foundation

// モードの基本の形（Emacs と同じ。師匠 2026-11-29「その形で進めて」）:
//   fundamental-mode（根）
//   ├── special-mode（読み取り専用の一覧・表示。q・g・SPC・DEL・< >・h）── dired・compilation・customize・help・completion-list
//   ├── text-mode（文章）
//   └── prog-mode（プログラム系の親。prog-mode-hook を子でも走らせる）── c-mode ── c++・java・js・swift（JS）
// 仕組みなので Swift に置く（AD-5）。JS のモードは parent に名前を書くだけ。
// マイナーモードの実例: read-only-mode（C-x C-q）・auto-fill-mode。

extension Editor {
    func registerBaseModes() {
        let special = MajorMode(name: "special-mode", lighter: "Special",
                                doc: "読み取り専用の一覧・表示の親。q 閉じる・g 読み直す・SPC / DEL 頁を送る・戻す・< > 先頭・末尾・h モードの説明")
        special.readOnly = true
        try? defineMajorMode(special)
        try? defineMajorMode(MajorMode(name: "help-mode", lighter: "Help", doc: "*Help*・*Apropos* など", parent: "special-mode"))
        try? defineMajorMode(MajorMode(name: "occur-mode", lighter: "Occur", doc: "occur の結果。RET・C-c C-c でその行の一致の場所へ", parent: "special-mode"))
        try? defineMajorMode(MajorMode(name: "completion-list-mode", lighter: "Completion List", doc: "*Completions*", parent: "special-mode"))
        try? defineMajorMode(MajorMode(name: "text-mode", lighter: "Text", doc: "文章の編集の親。M-q で段落を詰め直す。auto-fill-mode で打ちながら折り返せる"),
                             filePatterns: ["\\.txt$", "\\.text$"])
        try? defineMajorMode(MajorMode(name: "prog-mode", lighter: "Prog",
                                       doc: "プログラム系のモードの親。prog-mode-hook は子のモードでも走る"))

        // マイナーモード: 読み取り専用（バッファの読み取り専用そのものを入り切りする）
        let ro = MinorMode(name: "read-only-mode", lighter: "", doc: "バッファを読み取り専用にする・戻す（C-x C-q）")
        ro.isEnabled = { _, b in b.readOnly }
        ro.toggled = { e, b, on in
            if b.terminal != nil { throw EditorError("端末のバッファは C-c C-j / C-c C-k で切り替える") }
            b.readOnly = on
            b.readOnlyByUser = on
            e.message(on ? "Buffer is read-only" : "Buffer is writable")
        }
        defineMinorMode(ro)
        // マイナーモード: 打ちながら fill-column で折り返す
        defineMinorMode(MinorMode(name: "auto-fill-mode", lighter: "Fill", doc: "打ちながら fill-column の幅で行を折り返す（日本語は文字の境で）"))
        // マイナーモード: コーディングエージェント連携用の自動読み直し（files-state.md §3.7）
        let arev = MinorMode(name: "auto-revert-buffer-mode", lighter: "ARev",
                             doc: "読み取り専用の text-mode 派生バッファで、ディスク上のファイルの更新を自動で読み直す")
        arev.toggled = { e, _, _ in e.updateAutoRevertTimer() }
        defineMinorMode(arev)

        define("comment-line", doc: "行を行コメントにする・戻す（C-x C-;。領域があれば領域の行。モードのコメントの書き方を使う）",
               params: [Param.count]) { e, a in try e.commentLines(count: a.count); return .null }
        define("comment-dwim", doc: "領域か今の行のコメントを付け外す（M-;）") { e, _ in try e.commentLines(count: 1); return .null }
    }

    // MARK: - コメントの付け外し

    func commentLines(count: Int) throws {
        let b = currentBuffer
        guard let rules = syntax(of: b), let open = rules.lineComment.first.map({ String($0) }) ?? rules.blockComment.map({ String($0.open) })
        else { throw EditorError("このモードにはコメントの書き方がありません") }
        let close = rules.lineComment.isEmpty ? rules.blockComment.map { " " + String($0.close) } ?? "" : ""
        let region = b.markActive ? regionRange() : nil
        let first: Int, last: Int
        if let r = region {
            first = b.line(of: r.lowerBound)
            last = max(first, b.line(of: max(r.lowerBound, r.upperBound - 1)))
        } else {
            first = b.line(of: point)
            last = min(b.lineCount - 1, first + max(1, count) - 1)
        }
        let lines = (first...last).filter { !b.lineText($0).trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { return }
        let commented = lines.allSatisfy { b.lineText($0).trimmingCharacters(in: .whitespaces).hasPrefix(open) }
        // 付けるときは、いちばん浅い字下げの桁にそろえる
        let indent = lines.map { l in b.lineText(l).prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        for l in lines.reversed() {
            let ls = b.lineStart(l)
            let t = b.lineText(l)
            if commented {
                let lead = t.prefix { $0 == " " || $0 == "\t" }.count
                var n = open.count
                if t.dropFirst(lead + open.count).first == " " { n += 1 }
                if !close.isEmpty, t.hasSuffix(close) { b.delete((ls + t.count - close.count)..<(ls + t.count)) }
                b.delete((ls + lead)..<(ls + lead + n))
            } else {
                if !close.isEmpty { b.insert(close, at: ls + t.count) }
                b.insert(open + " ", at: ls + indent)
            }
        }
        b.markActive = false
        // 領域でなければ次の行へ（続けて押せる）
        if region == nil { point = b.lineStart(min(b.lineCount - 1, last + 1)) }
    }

    // MARK: - auto-fill

    /// 打った後、行が fill-column を超えていれば、最後に折れる所で折る
    func autoFillIfNeeded() {
        let b = currentBuffer
        guard minorModeEnabled(b, "auto-fill-mode") else { return }
        let width = max(10, intOption("fill-column", in: b) ?? 70)
        func wide(_ c: Character) -> Bool { (c.unicodeScalars.first?.value ?? 0) >= 0x1100 }
        let l = b.line(of: point)
        let ls = b.lineStart(l)
        let upto = Array(b.text(ls..<point))
        guard upto.reduce(0, { $0 + (wide($1) ? 2 : 1) }) > width else { return }
        let prefix = Editor.fillPrefix(b.lineText(l))
        var best: (pos: Int, space: Bool)?
        var col = 0
        for (i, c) in upto.enumerated() {
            if i > prefix.count && col <= width {
                if c == " " { best = (i, true) } else if wide(c) { best = (i, false) }
            }
            col += wide(c) ? 2 : 1
        }
        guard let br = best else { return }
        if br.space {
            var s = br.pos
            while s > prefix.count && upto[s - 1] == " " { s -= 1 }
            b.delete((ls + s)..<(ls + br.pos + 1))
            b.insert("\n" + prefix, at: ls + s)
        } else {
            b.insert("\n" + prefix, at: ls + br.pos)
        }
    }
}
