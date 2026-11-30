import Foundation

// 表（| で区切る Markdown の表）の桁揃え（2026-12-01）。
// ファイルは書き換えず、画面に置くときに足りない桁を空けるだけ。どのモードで揃えるかは、色付けの規則の alignTables で宣言する（AD-5）。

/// 表の 1 行の置き方
struct TableLine {
    /// 表の行の範囲（見出しの行から最後の行まで）
    let rows: ClosedRange<Int>
    /// 行の中の位置 → その前に空ける桁数
    let padding: [Int: Int]
    /// 区切りの行（|---|---|）。空けた所は "-" で埋める
    let separator: Bool
}

enum TableAlign { case left, right, center }

/// 表の行を区切りで割ったもの
struct TableCells {
    /// 最初の桁の手前（字下げと先頭の |）の終わり
    let prefix: Int
    /// 桁ごとの範囲。closed は後ろに | があること
    let cells: [(range: Range<Int>, closed: Bool)]

    init(_ c: [Character]) {
        var pipes: [Int] = []
        var escaped = false
        for (i, ch) in c.enumerated() {
            if ch == "|" && !escaped { pipes.append(i) }
            escaped = ch == "\\" && !escaped
        }
        let indent = c.firstIndex { $0 != " " && $0 != "\t" } ?? c.count
        var start = indent
        if pipes.first == indent { start = indent + 1; pipes.removeFirst() }
        prefix = start
        var cells: [(Range<Int>, Bool)] = []
        for p in pipes { cells.append((start..<p, true)); start = p + 1 }
        if c[start...].contains(where: { !$0.isWhitespace }) { cells.append((start..<c.count, false)) }
        self.cells = cells
    }

    static func hasPipe(_ c: ArraySlice<Character>) -> Bool {
        var escaped = false
        for ch in c {
            if ch == "|" && !escaped { return true }
            escaped = ch == "\\" && !escaped
        }
        return false
    }

    /// 区切りの行（|---|:--:|）
    static func isSeparator(_ c: ArraySlice<Character>) -> Bool {
        guard c.contains("-"), c.contains("|"), c.allSatisfy({ "|-: \t".contains($0) }) else { return false }
        let a = Array(c)
        let cells = TableCells(a).cells
        return !cells.isEmpty && cells.allSatisfy { cell in
            var t = a[cell.range].filter { !$0.isWhitespace }[...]
            if t.first == ":" { t = t.dropFirst() }
            if t.last == ":" { t = t.dropLast() }
            return !t.isEmpty && t.allSatisfy { $0 == "-" }
        }
    }
}

extension Editor {
    /// 行が表の中なら、その置き方。表は「見出し・区切り・本体」の続いた行（コードブロックの中は表にしない）
    func tableLine(_ b: Buffer, line: Int) -> TableLine? {
        guard b.terminal == nil, let rules = syntax(of: b), rules.alignTables else { return nil }
        if b.tableCacheTick != b.changeTick || b.tableCacheMode != b.majorMode {
            b.tableCache = [:]; b.tableCacheTick = b.changeTick; b.tableCacheMode = b.majorMode
        }
        if let c = b.tableCache[line] { return c }
        func slice(_ l: Int) -> ArraySlice<Character> { b.chars[b.lineStart(l)..<b.lineEnd(l)] }
        guard TableCells.hasPipe(slice(line)) else { b.tableCache[line] = .some(nil); return nil }
        var first = line, last = line
        while first > 0 && TableCells.hasPipe(slice(first - 1)) { first -= 1 }
        while last + 1 < b.lineCount && TableCells.hasPipe(slice(last + 1)) { last += 1 }
        for l in first...last { b.tableCache[l] = .some(nil) }

        var separator: Int?
        if last > first {
            // コードブロックの中かは色付けの行の状態で分かる。色を付けるのは区切りの行の候補まで（表の末尾まで付けると打つたびに重い）
            func inCode(_ l: Int) -> Bool {
                guard rules.codeBlock != nil else { return false }
                fontify(b, through: l)
                return l < b.fontStates.count && b.fontStates[l] >= 2
            }
            separator = ((first + 1)...last).first { TableCells.isSeparator(slice($0)) && !inCode($0) }
        }
        guard let separator else { return nil }
        let rows = (separator - 1)...last
        let texts = rows.map { Array(slice($0)) }
        let parsed = texts.map(TableCells.init)

        func cellWidth(_ c: ArraySlice<Character>) -> Int { c.reduce(0) { $0 + ($1 == "\t" ? 1 : TextCells.width(of: $1)) } }
        let prefixes = zip(texts, parsed).map { cellWidth($0[..<$1.prefix]) }
        let prefixWidth = prefixes.max() ?? 0
        var widths: [Int] = []
        for (t, p) in zip(texts, parsed) {
            for (k, cell) in p.cells.enumerated() {
                if k == widths.count { widths.append(0) }
                widths[k] = max(widths[k], cellWidth(t[cell.range]))
            }
        }
        let sepIndex = separator - rows.lowerBound
        let aligns: [TableAlign] = parsed[sepIndex].cells.map { cell in
            let t = texts[sepIndex][cell.range].filter { !$0.isWhitespace }
            if t.first == ":" && t.last == ":" { return .center }
            return t.last == ":" ? .right : .left
        }

        for (n, l) in rows.enumerated() {
            let t = texts[n], p = parsed[n]
            var padding: [Int: Int] = [:]
            func pad(_ at: Int, _ w: Int) { if w > 0 { padding[at, default: 0] += w } }
            pad(p.prefix, prefixWidth - prefixes[n])
            for (k, cell) in p.cells.enumerated() {
                let d = widths[k] - cellWidth(t[cell.range])
                if d <= 0 { continue }
                let align = k < aligns.count ? aligns[k] : .left
                if n == sepIndex {
                    // 線を伸ばすのは、最後の "-" の後ろ（":" はそのまま端に残す）
                    if cell.closed { pad((t[cell.range].lastIndex(of: "-").map { $0 + 1 }) ?? cell.range.upperBound, d) }
                    continue
                }
                switch align {
                case .left: if cell.closed { pad(cell.range.upperBound, d) }
                case .right: pad(cell.range.lowerBound, d)
                case .center:
                    pad(cell.range.lowerBound, d / 2)
                    if cell.closed { pad(cell.range.upperBound, d - d / 2) }
                }
            }
            b.tableCache[l] = .some(TableLine(rows: rows, padding: padding, separator: n == sepIndex))
        }
        return b.tableCache[line] ?? nil
    }
}
