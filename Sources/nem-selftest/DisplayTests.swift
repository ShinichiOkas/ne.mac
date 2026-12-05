import Foundation
import NemCore
import NemScript

// 画面の桁の計算（折り返し・横スクロール・行番号・表の桁揃え）。描画はこの結果をそのまま置く
func displayTests() {
    boxDrawingTests()
    previewTests()
    // 起動用のコマンドが渡すディレクトリ（--cwd）
    do {
        check(Editor.launchDirectory(fromArguments: ["--cwd", "/tmp/a b"]) == "/tmp/a b" && Editor.launchDirectory(fromArguments: ["--cwd"]) == nil
              && Editor.launchDirectory(fromArguments: ["--cwd", "rel"]) == nil && Editor.launchDirectory(fromArguments: ["x"]) == nil, "--cwd is read")
        let r = Editor.openRequests(fromArguments: ["--cwd", "/tmp/w", "+3", "x.txt"], cwd: "/tmp/w")
        check(r == [OpenRequest(path: "/tmp/w/x.txt", line: 3)], "--cwd and its value are not files (\(r))")
        let before = Buffer.initialDirectory, cwd = FileManager.default.currentDirectoryPath
        Editor.applyLaunchDirectory(fromArguments: ["--cwd", "/"])
        check(makeEditor().currentBuffer.defaultDirectory == "/", "an explicit / is kept")
        Editor.applyLaunchDirectory(fromArguments: ["--cwd", "/no/such/directory"])
        check(Buffer.initialDirectory == "/", "a missing directory is ignored")
        Buffer.initialDirectory = before
        _ = FileManager.default.changeCurrentDirectoryPath(cwd)
    }
    // 0. 端末へ送るキー: 基の文字 "<" は名前キーではない（2026-12-01 に直した）
    do {
        func k(_ s: String) -> [UInt8]? { TerminalSession.bytes(forKey: s, appCursor: false) }
        check(k("<") == [0x3C] && k("M-<") == [0x1B, 0x3C] && k(">") == [0x3E] && k("M->") == [0x1B, 0x3E], "< and M-< are characters (\(String(describing: k("M-<"))))")
        check(k("<up>") == Array("\u{1B}[A".utf8) && k("S-<up>") == Array("\u{1B}[1;2A".utf8) && k("<help>") == nil && k("S-<backtab>") == nil && k("M-<help>") == nil && k("C-M-<") == nil,
              "named keys and C-<symbol> are as before")
    }

    // 1. 桁の数え方と折り返し
    do {
        let a = LineLayout(Array("abcdefghij"), tabWidth: 8, wrapColumns: 4)
        check(a.rowStarts == [0, 4, 8] && a.x[4] == 0 && a.x[10] == 2, "wrap ascii (\(a.rowStarts) \(a.x))")
        check(a.row(of: 3) == 0 && a.row(of: 4) == 1 && a.row(of: 10) == 2, "row(of:)")
        check(a.positions(inRow: 0) == 0...3 && a.positions(inRow: 2) == 8...10, "positions in row")
        let j = LineLayout(Array("あいうえ"), tabWidth: 8, wrapColumns: 5)
        check(j.rowStarts == [0, 2] && j.x == [0, 2, 0, 2, 4] && j.widths == [2, 2, 2, 2], "wide chars take 2 columns (\(j.rowStarts) \(j.x))")
        check(j.index(row: 1, column: 3) == 3 && j.index(row: 0, column: 99) == 1, "index(row:column:)")
        check(j.nearestIndex(row: 0, column: 0.4) == 0 && j.nearestIndex(row: 0, column: 1.6) == 1, "nearest index")
        let t = LineLayout(Array("a\tb\tあ\tc"), tabWidth: 4)
        check(t.x == [0, 1, 4, 5, 8, 10, 12, 13], "tab stops (\(t.x))")
        check(LineLayout([], tabWidth: 8, wrapColumns: 1).rowCount == 1, "empty line has one row")
        check(LineLayout(Array("ああ"), tabWidth: 8, wrapColumns: 1).rowStarts == [0, 1], "a char wider than the window still takes a row")
        check(TextCells.width(of: "ｱ") == 1 && TextCells.width(of: "。") == 2 && TextCells.width(of: "⚠️") == 2 && TextCells.width(of: "é") == 1, "cell widths")
    }

    func editor(_ text: String, columns: Int = 11, lines: Int = 5) -> Editor {
        let e = fresh()
        e.currentBuffer.setText(text)
        e.point = 0
        e.selectedWindow.visibleColumns = columns
        e.selectedWindow.visibleLines = lines
        return e
    }

    // 2. 上下の移動は画面の行（折り返しの本文は 窓の桁 − 1 = 10）
    do {
        let e = editor("abcdefghijklmnopqrstuvwxy\nz\n0123456789012")
        e.feedKeys("C-f C-f C-f C-n")
        check(e.point == 13, "C-n moves within a wrapped line (\(e.point))")
        e.feedKeys("C-n")
        check(e.point == 23, "C-n to the 3rd row (\(e.point))")
        e.feedKeys("C-n")
        check(e.point == 27, "C-n onto a short line (\(e.point))")
        e.feedKeys("C-n")
        check(e.point == 31, "goal column kept (\(e.point))")
        e.feedKeys("C-p C-p")
        check(e.point == 23, "C-p goes back up the rows (\(e.point))")
        e.feedKeys("C-a")
        check(e.point == 0, "C-a is the logical line start")
        _ = try? e.call("set-option", ["name": "line-move-visual", "value": false])
        e.feedKeys("C-n")
        check(e.point == 26, "line-move-visual off moves by logical line (\(e.point))")
        let w = editor("ああああああ\nabcdefgh", columns: 20)
        w.feedKeys("C-f C-f C-n")
        check(w.point == 11, "goal is the display column, not the char count (\(w.point))")
    }

    // 3. 折り返した長い 1 行でも、ポイントが見える所まで先頭の表示行が進む
    do {
        let e = editor(String(repeating: "x", count: 200), columns: 11, lines: 5)
        e.point = 150
        let rows = e.ensurePointVisible(e.selectedWindow)
        let w = e.selectedWindow
        check(rows.count == 5 && w.start.position > 0 && w.start.position % 10 == 0, "start can be in the middle of a long line (\(w.start.position))")
        check(rows.contains { $0.layout.row(of: 150) == $0.row }, "point is visible")
        e.point = 0
        e.ensurePointVisible(w)
        check(w.start.position == 0, "scrolls back to the top")
        e.feedKeys("C-v")
        check(w.start.position == 30 && e.point == 30, "C-v scrolls by screen rows (\(w.start.position) \(e.point))")
        e.feedKeys("M-v")
        check(w.start.position == 0 && e.point == 30, "M-v scrolls back (\(w.start.position) \(e.point))")
    }

    // 4. 横スクロールの表示
    do {
        let e = editor(String(repeating: "a", count: 100) + "\nshort", columns: 20)
        let b = e.currentBuffer, w = e.selectedWindow
        e.feedKeys("C-x x t")
        check(e.boolOption("truncate-lines", in: b) && b.localOptions["truncate-lines"] == .bool(true) && e.echo.contains("enabled"),
              "C-x x t turns truncate-lines on for the buffer (\(e.echo))")
        check(e.ensurePointVisible(w).count == 2 && w.hscroll == 0, "one row per line")
        e.feedKeys("C-e")
        var rows = e.ensurePointVisible(w)
        check(w.hscroll > 0 && 100 - w.hscroll >= 1 && 100 - w.hscroll < 19 && rows[1].hscroll == w.hscroll, "scrolls to show the cursor (\(w.hscroll))")
        e.feedKeys("C-a")
        e.ensurePointVisible(w)
        check(w.hscroll == 0, "back to the left edge")
        e.feedKeys("C-x <")
        rows = e.ensurePointVisible(w)
        check(w.hscroll == 18 && rows[0].hscroll == 18, "C-x < scrolls and stays while point does not move (\(w.hscroll))")
        e.feedKeys("C-x >")
        e.ensurePointVisible(w)
        check(w.hscroll == 0, "C-x > scrolls back (\(w.hscroll))")
        e.feedKeys("C-x <")
        e.feedKeys("C-f")
        e.ensurePointVisible(w)
        check(w.hscroll == 0, "moving point brings it into view again (\(w.hscroll))")
        e.feedKeys("C-x x t")
        check(e.ensurePointVisible(w).count > 2, "back to wrapping")
        check(!e.scrollWindow(w, byColumns: 5) && w.hscroll == 0, "no horizontal scroll while wrapping")
    }

    // 5. 行番号
    do {
        let e = editor("a\nb\nc")
        let b = e.currentBuffer
        check(e.option("display-line-numbers", in: b) == .bool(false) && e.lineNumberColumns(b) == 0, "line numbers are off by default")
        _ = try? e.call("display-line-numbers-mode")
        check(e.lineNumberColumns(b) == 4 && b.localOptions["display-line-numbers"] == .bool(true), "the mode turns them on for this buffer")
        _ = try? e.call("display-line-numbers-mode")
        check(e.lineNumberColumns(b) == 0, "and off")
        _ = try? e.call("set-option", ["name": "display-line-numbers", "value": true])
        let other = e.createBuffer("n"); other.setText(String(repeating: "x\n", count: 1200))
        check(e.lineNumberColumns(other) == 6, "the option applies to other buffers, width follows the line count")
        check(e.lineNumberColumns(b) == 0, "a buffer toggled by the mode keeps its own value")
        let third = e.createBuffer("m"); third.setText("x")
        check(e.lineNumberColumns(third) == 4 && third.majorMode == "fundamental-mode", "on in fundamental-mode too")
        check(e.lineNumberColumns(e.minibufferBuffer) == 0, "not in the minibuffer")
    }

    // 6. 表の桁揃え（markdown-mode）
    do {
        let e = makeEditor()
        let js = Scripting(editor: e)
        if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
        let b = e.createBuffer("t.md"); e.switchTo(b)
        _ = try? e.call("markdown-mode")
        let text = "intro | not a table\n\n| 名前 | mid | num |\n|---|:---:|--:|\n| りんご | a \\| b | 3 |\n| x | yy | 1000 |\n\n```\n| a | b |\n|---|---|\n```\n"
        b.setText(text)
        e.point = 0
        func pipes(_ line: Int) -> [Int] {
            let l = e.lineLayout(b, line: line, columns: 80)
            var out: [Int] = []
            for (i, c) in l.chars.enumerated() where c == "|" && (i == 0 || l.chars[i - 1] != "\\") { out.append(l.x[i]) }
            return out
        }
        let header = pipes(2)
        check(header.count == 4 && (3...5).allSatisfy { pipes($0) == header }, "all pipes line up (\((2...5).map(pipes)))")
        check(e.lineLayout(b, line: 3, columns: 80).fills.count > 0 && e.lineLayout(b, line: 2, columns: 80).fills.isEmpty,
              "the separator row is filled with dashes")
        let r3 = e.lineLayout(b, line: 4, columns: 80), r4 = e.lineLayout(b, line: 5, columns: 80)
        func end(_ l: LineLayout, _ s: String) -> Int {
            let i = l.chars.lastIndex(of: s.last!)!
            return l.x[i] + l.widths[i]
        }
        check(end(r3, "3") == end(r4, "0"), "right aligned column (\(end(r3, "3")) \(end(r4, "0")))")
        check(e.lineLayout(b, line: 0, columns: 80).table == nil && e.lineLayout(b, line: 0, columns: 80).x[7] == 7, "a line with | outside a table is untouched")
        check(e.lineLayout(b, line: 8, columns: 80).table == nil && pipes(8) == [0, 4, 8], "no tables inside code blocks (\(pipes(8)))")
        check(b.string == text, "the text is not rewritten")
        // 表の行は折り返さず、ポイントのある表だけを横へずらす
        let w = e.selectedWindow
        w.visibleColumns = 12; w.visibleLines = 30
        e.point = b.lineEnd(4)
        var rows = e.ensurePointVisible(w)
        check(rows.filter { $0.layout.table != nil }.count == 4 && w.hscroll > 0, "table rows do not wrap and scroll to the cursor (\(w.hscroll))")
        check(rows.allSatisfy { ($0.layout.table != nil) == ($0.hscroll > 0) }, "only the table with point scrolls")
        e.point = 0
        rows = e.ensurePointVisible(w)
        check(w.hscroll == 0 && rows.allSatisfy { $0.hscroll == 0 }, "scroll is reset outside the table")
        // 打つと揃え直す
        b.insert("長い長い", at: b.lineStart(5) + 3)
        check(pipes(2) == pipes(5) && pipes(2) != header, "realigns after an edit")
        // 表を揃えないモードではそのまま
        _ = try? e.call("fundamental-mode")
        check(e.lineLayout(b, line: 2, columns: 80).table == nil, "fundamental-mode does not align")
        // *** は太字の斜体
        _ = try? e.call("markdown-mode")
        b.setText("a ***both*** b")
        e.fontify(b, through: 0)
        let st = StyleTable.shared.style(b.styles[6])
        check(st.bold && st.italic && b.styles[2] == b.styles[4] && b.styles[4] != b.styles[5] && b.styles[9] == b.styles[2],
              "*** is bold italic with 3-char markers")
    }

    // 7. IME の未確定の文字は、置き方に差し込む
    do {
        let e = editor("abcdefgh", columns: 11)
        e.point = 4
        let rows = e.ensurePointVisible(e.selectedWindow, preedit: Preedit(text: "にほん", cursor: 3))
        check(rows.count == 2 && String(rows[0].layout.chars) == "abcdにほんefgh" && e.currentBuffer.string == "abcdefgh",
              "preedit is laid out with the line and wraps (\(rows.count))")
    }
}

// 罫線の形と線の位置。マスは 8×18、中心は (4.5, 9.5)、細い線の太さ 1、二重線の間隔は中心から 1.5
func boxDrawingTests() {
    let cell = CGRect(x: 0, y: 0, width: 8, height: 18), center = CGPoint(x: 4.5, y: 9.5)
    func rects(_ c: Character) -> [CGRect] {
        BoxDrawing.glyph(c.unicodeScalars.first!.value).map { BoxDrawing.rects($0, cell: cell, center: center, light: 1) } ?? []
    }
    func ink(_ c: Character, _ dx: CGFloat, _ dy: CGFloat) -> Bool {
        rects(c).contains { $0.contains(CGPoint(x: center.x + dx, y: center.y + dy)) }
    }
    // 斜線のほかは全部に形があり、腕はマスの端まで届き、はみ出さない
    var bad: [String] = []
    for v in UInt32(0x2500)...0x257F {
        let ch = String(UnicodeScalar(v)!)
        guard let g = BoxDrawing.glyph(v) else { if !(0x2571...0x2573).contains(v) { bad.append(ch) }; continue }
        if g.round || g.dashes > 0 { continue }
        let r = BoxDrawing.rects(g, cell: cell, center: center, light: 1)
        if (g.up > 0) != r.contains(where: { $0.minY <= 0 }) || (g.down > 0) != r.contains(where: { $0.maxY >= 18 })
            || (g.left > 0) != r.contains(where: { $0.minX <= 0 }) || (g.right > 0) != r.contains(where: { $0.maxX >= 8 })
            || r.contains(where: { !cell.insetBy(dx: -0.01, dy: -0.01).contains($0) }) { bad.append(ch) }
    }
    check(bad.isEmpty, "every box glyph reaches exactly the edges of its arms (\(bad))")
    check(ink("╔", -1.5, -1.5) && ink("╔", 1.5, 1.5) && !ink("╔", 0, 0) && !ink("╔", -1.5, 0) == false, "double corner joins outer and inner lines")
    check(!ink("╬", 0, 0) && !ink("╬", 1.5, 0) && !ink("╬", 0, 1.5) && ink("╬", 1.5, 1.5), "double cross keeps the middle open")
    check(ink("╠", -1.5, 0) && !ink("╠", 1.5, 0) && !ink("╠", 0, 0), "╠: the outer line is straight, the inner one is open")
    check(ink("╞", 0, 0) && ink("╞", 2, -1.5) && ink("╞", 2, 1.5) && !ink("╞", -2, -1.5), "╞: single vertical with two lines to the right")
    check(!ink("╟", 0, 0) && ink("╟", 2.5, 0) && ink("╟", -1.5, 0) && !ink("╟", -2.5, 0), "╟: the single line starts at the right one of the double lines")
    check(ink("╫", 0, 0) && ink("╪", 0, 0), "a single line crosses double lines")
    check(ink("╒", 0, -1.5) && !ink("╒", 0, -2.5) && ink("╓", -1.5, 0) && !ink("╓", -2.5, 0), "mixed corners meet at the outer line")
    check(ink("┿", 3, 0.9) && !ink("┿", 0.9, -3), "heavy and light arms keep their weights")
    check(rects("┄").count == 3 && rects("╌").count == 2 && rects("┊").count == 4, "dashed lines are dashed")
}

// Markdown のプレビュー: 入れ子のリスト・脚注・GitHub の注記・文書の中のリンク
func previewTests() {
    let e = makeEditor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    func html(_ md: String) -> String {
        let quoted = String(data: try! JSONSerialization.data(withJSONObject: md, options: .fragmentsAllowed), encoding: .utf8)!
        return js.evaluate("mdToHtml(\(quoted))")
    }
    let nested = html("- a\n  - b\n    - c\n  - d\n- e")
    check(nested == "<ul><li>a\n<ul><li>b\n<ul><li>c</li></ul></li><li>d</li></ul></li><li>e</li></ul>", "tight nested list keeps 3 levels without <p> (\(nested))")
    let loose = html("1. a\n\n2. b")
    check(loose == "<ol><li><p>a</p></li><li><p>b</p></li></ol>", "a blank line between items makes one loose list (\(loose))")
    let two = html("- a\n\n  more\n- b")
    check(two.contains("<li><p>a</p>\n<p>more</p></li><li><p>b</p></li>"), "two paragraphs in an item stay paragraphs (\(two))")
    check(html("- a\n- - -").contains("<hr>"), "a rule after a list is a rule")
    let notes = html("x[^b] y[^a] z[^b] w[^none] `[^a]`\n\n[^a]: A\n[^b]: B\n    more\n[^c]: unused\n\n```\n[^d]: in code\n```\n[^d]")
    check(notes.contains(##"x<sup class="fn"><a id="fnref-b" href="#fn-b">1</a></sup> y<sup class="fn"><a id="fnref-a" href="#fn-a">2</a></sup>"##)
          && notes.contains(##"id="fnref-b-2""##) && notes.contains("w[^none] <code>[^a]</code>"), "footnote references are numbered in order of use (\(notes))")
    check(notes.contains(##"<section class="footnotes"><ol><li id="fn-b"><p>B\##nmore <a class="back" href="#fnref-b">↩</a></p></li><li id="fn-a"><p>A <a class="back""##)
          && notes.contains(##"<li id="fn-c"><p>unused</p></li></ol></section>"##), "definitions are collected at the end (\(notes))")
    check(notes.contains("<pre><code>[^d]: in code</code></pre>") && notes.contains("<p>[^d]</p>") && !notes.contains("fn-d"), "a definition in a code block is code")
    let alert = html("> [!WARNING]\n> body **b**\n\n> [!UNKNOWN]\n> q\n\n> [!NOTE] same line")
    check(alert.hasPrefix(##"<div class="alert alert-warning"><p class="alert-title">Warning</p><p>body <strong>b</strong></p></div>"##)
          && alert.contains("<blockquote><p>[!UNKNOWN]") && alert.contains("<blockquote><p>[!NOTE] same line"), "GitHub alerts (\(alert))")
    let hostile = html("a[^<b>\"x]\n\n[^<b>\"x]: used\n[^\"><img/src=y>]: unused")
    check(!hostile.contains("<b>") && !hostile.contains("<img") && hostile.contains("id=\"fn-&lt;b&gt;&quot;x\"") && hostile.contains("href=\"#fn-&lt;b&gt;&quot;x\""),
          "footnote ids are escaped and references still match (\(hostile.replacingOccurrences(of: "\n", with: " ")))")
    let cells = html("| a | b |\n|---|---|\n| `x \\| y` | p\\|q |\n| end\\| |")
    check(cells.contains("<tr><td><code>x | y</code></td><td>p|q</td></tr>") && cells.contains("<tr><td>end|</td></tr>"), "\\| stays inside the cell (\(cells))")
    let esc = html("\\*not italic\\* \\[no link\\](x) \\<b\\> `a\\*b` \\`no code\\`")
    check(esc == "<p>*not italic* [no link](x) &lt;b&gt; <code>a\\*b</code> `no code`</p>", "backslash escapes (\(esc))")
    check(html("a\\\nb").contains("a<br>"), "a backslash at the end of a line is still a line break")
    let refs = html("[text][ref] [Ref][] [ref] ![img][ref] [no][such] [plain] [x](y)\n\n[ref]: https://example.com/ \"T\"")
    check(refs == ##"<p><a href="https://example.com/" title="T">text</a> <a href="https://example.com/" title="T">Ref</a> <a href="https://example.com/" title="T">ref</a> <img src="https://example.com/" alt="img" title="T"> [no][such] [plain] <a href="y">x</a></p>"##,
          "reference links (\(refs))")
    check(!html("[a][r]\n\n[r]: x\"onmouseover=\"y").contains("\"onmouseover"), "reference urls are escaped")
    let base = URL(fileURLWithPath: "/tmp/a b/", isDirectory: true)
    func same(_ s: String) -> Bool { Editor.isSameDocumentLink(URL(string: s, relativeTo: base)!.absoluteURL, base: base) }
    check(same("#fn-a") && same("#%E6%B3%A8") && !same("other.md#x") && !same("https://example.com/#a") && !same("x.md"), "only links into the same document stay in the preview")
}
