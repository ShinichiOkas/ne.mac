import Foundation

// Survival Card の基本の操作のうち、編集まわり（M-y・M-q・M-h・Registers・M-x shell）

/// レジスタの中身（C-x r s / C-x r SPC）
public enum RegisterValue {
    case text(String)
    case position(buffer: String, marker: Marker)
}

extension Editor {
    // MARK: - 1 文字を読む（レジスタの名前など）

    /// 次に打った 1 文字を受け取る（C-g でやめる）
    func readChar(_ prompt: String, _ done: @escaping (String) -> Void) {
        message(prompt)
        charReader = done
    }

    /// 1 文字待ちならキーを渡す。渡したら true
    func feedCharReader(_ key: String) -> Bool {
        guard let r = charReader else { return false }
        charReader = nil
        if key == "C-g" { message("Quit"); beepHandler?(); return true }
        let ch = key == "SPC" ? " " : key
        guard ch.count == 1 else { message("レジスタには 1 文字を使います: \(key)"); beepHandler?(); return true }
        message("")
        r(ch)
        return true
    }

    // MARK: - 段落

    /// ポイントのある段落の行の範囲（空の行で区切る）
    func paragraphLines() -> ClosedRange<Int>? {
        let b = currentBuffer
        func blank(_ l: Int) -> Bool { b.lineText(l).trimmingCharacters(in: .whitespaces).isEmpty }
        var l = b.line(of: point)
        // 空の行に居るときは次の段落
        while l < b.lineCount && blank(l) { l += 1 }
        guard l < b.lineCount else { return nil }
        var s = l, t = l
        while s > 0 && !blank(s - 1) { s -= 1 }
        while t + 1 < b.lineCount && !blank(t + 1) { t += 1 }
        return s...t
    }

    /// 行頭のコメントや引用の印（"// "・"# "・"> "・"* "・";; "）と字下げ
    static func fillPrefix(_ line: String) -> String {
        let re = try! NSRegularExpression(pattern: "^[ \\t]*(?:(?://+|#+|;+|>+|\\*|--)[ \\t]?)?")
        let ns = line as NSString
        guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return "" }
        return ns.substring(with: m.range)
    }

    /// 段落を fill-column の幅に詰め直す（M-q）。日本語は文字の境で折る
    func fillParagraph() throws {
        let b = currentBuffer
        guard let r = paragraphLines() else { return }
        let width = max(10, intOption("fill-column", in: b) ?? 70)
        let lines = r.map { b.lineText($0) }
        // 接頭辞（Emacs の adaptive-fill に近く。2026-11-29 に直した）: 1 行目は自分の接頭辞のまま。
        // 続きの行は、2 行目があれば 2 行目の接頭辞（その印〈空白を除いた部分〉が 1 行目の印の頭と同じとき。ぶら下げの字下げなど）、
        // 合わなければ 1 行目と 2 行目の接頭辞の共通の頭。1 行だけの段落は 1 行目の接頭辞
        let first = Editor.fillPrefix(lines[0])
        var prefix = first
        if lines.count >= 2 {
            let second = Editor.fillPrefix(lines[1])
            func marks(_ p: String) -> String { p.filter { $0 != " " && $0 != "\t" } }
            if marks(first).hasPrefix(marks(second)) { prefix = second }
            else { prefix = String(zip(first, second).prefix { $0 == $1 }.map { $0.0 }) }
        }
        let body = lines.map { l -> String in
            let p = Editor.fillPrefix(l)
            return String(l.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        // 行をつなぐ（全角どうしの境は空白を入れない）。語に割り、全角の文字は 1 字ずつ折れるようにする
        func wide(_ c: Character) -> Bool { (c.unicodeScalars.first?.value ?? 0) >= 0x1100 }
        var joined = ""
        for l in body where !l.isEmpty {
            if let a = joined.last, let f = l.first { joined += wide(a) && wide(f) ? "" : " " }
            joined += l
        }
        var tokens: [(text: String, spaceBefore: Bool)] = []
        var cur0 = "", space = false
        func flush() { if !cur0.isEmpty { tokens.append((cur0, space)); cur0 = ""; space = false } }
        for ch in joined {
            if ch == " " { flush(); space = true; continue }
            if wide(ch) { flush(); tokens.append((String(ch), space)); space = false; continue }
            cur0.append(ch)
        }
        flush()
        func cols(_ s: String) -> Int { s.reduce(0) { $0 + (wide($1) ? 2 : 1) } }
        var out: [String] = []
        var cur = first
        var empty = true
        for t in tokens {
            let add = (empty || !t.spaceBefore ? "" : " ") + t.text
            if !empty && cols(cur) + cols(add) > width {
                out.append(cur); cur = prefix + t.text
            } else {
                cur += add
            }
            empty = false
        }
        if !empty { out.append(cur) }
        let range = b.lineStart(r.lowerBound)..<b.lineEnd(r.upperBound)
        let new = out.joined(separator: "\n")
        if b.text(range) != new {
            b.delete(range)
            b.insert(new, at: range.lowerBound)
        }
        point = range.lowerBound + new.count
    }

    func registerEditingExtras() {
        registerQueryReplace()
        try? defineOption(Option("fill-column", .int, default: .int(70), doc: "M-q で詰め直す幅（桁数）", scope: .buffer))

        define("yank-pop", doc: "直前に貼った文字列を、kill ring の一つ前のものに入れ替える（M-y。C-y の直後だけ）",
               params: [Param.count]) { e, a in
            guard ["yank", "yank-pop"].contains(e.lastCommand ?? ""), let r = e.yankRange, !e.killRing.isEmpty else {
                throw EditorError("Previous command was not a yank")
            }
            let n = e.killRing.count
            let idx = ((e.yankIndex - a.count) % n + n) % n
            let t = e.killRing[idx]
            let b = e.currentBuffer
            b.delete(r)
            b.insert(t, at: r.lowerBound)
            e.point = r.lowerBound + t.count
            e.yankRange = r.lowerBound..<e.point
            e.yankIndex = idx
            return .null
        }
        define("fill-paragraph", doc: "段落を fill-column の幅に詰め直す（M-q。行頭の // や # はそろえる）") { e, _ in
            try e.fillParagraph(); return .null
        }
        define("mark-paragraph", doc: "段落を領域にする（M-h）") { e, _ in
            guard let r = e.paragraphLines() else { throw EditorError("段落がありません") }
            let b = e.currentBuffer
            e.point = b.lineStart(r.lowerBound)
            b.mark = b.makeMarker(min(b.count, b.lineEnd(r.upperBound) + 1))
            b.markActive = true
            return .null
        }
        define("shell", doc: "バッファの中でシェルを開く（M-x terminal と同じ。行単位の shell-mode は保留）",
               returns: "バッファ名") { e, _ in
            .string(try e.openTerminal(name: "*shell*").name)
        }

        // レジスタ
        let reg = Param("register", .string, "レジスタの名前（1 文字）")
        func askReg(_ prompt: String) -> Interactive {
            { e, _, proceed in e.readChar(prompt) { proceed(["register": .string($0)]) } }
        }
        define("copy-to-register", doc: "領域をレジスタに写す（C-x r s）", params: [reg],
               interactive: askReg("Copy to register: ")) { e, a in
            guard let r = e.regionRange() else { throw EditorError("The mark is not set now, so there is no region") }
            e.registers[a.string("register")] = .text(e.currentBuffer.text(r))
            e.currentBuffer.markActive = false
            e.message("Copied to register \(a.string("register"))"); return .null
        }
        define("insert-register", doc: "レジスタの文字列をポイントに入れる（C-x r i）", params: [reg],
               interactive: askReg("Insert register: ")) { e, a in
            guard case .text(let t)? = e.registers[a.string("register")] else {
                throw EditorError("Register does not contain text")
            }
            let p = e.point
            e.currentBuffer.insert(t, at: p)
            e.currentBuffer.mark = e.currentBuffer.makeMarker(p + t.count)
            e.point = p; return .null
        }
        define("point-to-register", doc: "ポイントの位置をレジスタに覚える（C-x r SPC）", params: [reg],
               interactive: askReg("Point to register: ")) { e, a in
            let b = e.currentBuffer
            e.registers[a.string("register")] = .position(buffer: b.name, marker: b.makeMarker(e.point))
            e.message("Saved position in register \(a.string("register"))"); return .null
        }
        define("jump-to-register", doc: "レジスタに覚えた位置へ飛ぶ（C-x r j）", params: [reg],
               interactive: askReg("Jump to register: ")) { e, a in
            guard case .position(let name, let m)? = e.registers[a.string("register")] else {
                throw EditorError("Register doesn't contain a buffer position")
            }
            guard let b = e.buffer(named: name) else { throw EditorError("That register's buffer no longer exists") }
            if b !== e.currentBuffer { e.switchTo(b) }
            e.point = m.position; return .null
        }
        for (k, c) in [("M-y", "yank-pop"), ("M-q", "fill-paragraph"), ("M-h", "mark-paragraph"),
                       ("C-x r s", "copy-to-register"), ("C-x r x", "copy-to-register"), ("C-x r i", "insert-register"),
                       ("C-x r g", "insert-register"), ("C-x r SPC", "point-to-register"), ("C-x r j", "jump-to-register")] {
            globalMap.bind(k, c)
        }
    }
}
