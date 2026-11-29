import Foundation

// 色付け（AD-5 の界面 3）: 規則は JS が宣言（データ）で渡し、処理本体は Swift が持つ。描画のたびに JS を呼ばない。
// 見えている行の分だけ色を付け（jit-lock）、変更があればその行から付け直す。

/// 色付けの規則（モードが宣言する）
public struct SyntaxRules {
    public var lineComment: [[Character]] = []
    public var blockComment: (open: [Character], close: [Character])?
    public var stringDelimiters: Set<Character> = []
    public var escape: Character? = "\\"
    /// 語 → 顔の名前
    public var keywords: [String: String] = [:]
    public var numbers = true
    /// 正規表現の規則（コメント・文字列・キーワードの付いていない所にだけ当てる）
    public var patterns: [(regex: NSRegularExpression, group: Int, face: String)] = []
    /// 語に使える記号（"_" のほか。JS の "$" など）
    public var extraWordChars: Set<Character> = ["_"]

    public init() {}

    /// JS の宣言から作る。正規表現の誤りは定義の時点で投げる（描画中には出さない）
    public init(json o: [String: Any]) throws {
        self.init()
        if let s = o["lineComment"] as? String { lineComment = [Array(s)] }
        if let l = o["lineComment"] as? [String] { lineComment = l.map(Array.init) }
        if let b = o["blockComment"] as? [String] {
            guard b.count == 2 else { throw EditorError("blockComment は [開き, 閉じ] の 2 つ") }
            blockComment = (Array(b[0]), Array(b[1]))
        }
        if let s = o["strings"] as? String { stringDelimiters = Set(s) }
        if let s = o["escape"] as? String { escape = s.first }
        if let n = o["numbers"] as? Bool { numbers = n }
        if let w = o["wordChars"] as? String { extraWordChars.formUnion(w) }
        for (face, words) in (o["keywords"] as? [String: [String]]) ?? [:] {
            for w in words { keywords[w] = face }
        }
        for p in (o["patterns"] as? [[String: Any]]) ?? [] {
            guard let m = p["match"] as? String, let face = p["face"] as? String else {
                throw EditorError("patterns の各項目には match と face が要ります")
            }
            do {
                let re = try NSRegularExpression(pattern: m, options: [.anchorsMatchLines])
                patterns.append((re, p["group"] as? Int ?? 0, face))
            } catch { throw EditorError("正規表現が読めません: \(m)") }
        }
    }
}

/// 行の頭の状態
enum LineState: UInt8 { case normal = 0, blockComment = 1 }

/// 顔（face）: 名前付きの見た目。既定は 16 色の番号（明暗の外観に合わせて表示側が色を決める）
public enum Faces {
    /// 既定の顔（customize の「既定に戻す」に使う）
    public static let builtin: [String: CellStyle] = {
        func f(_ i: UInt8, italic: Bool = false) -> CellStyle { var s = CellStyle(); s.fg = .indexed(i); s.italic = italic; return s }
        return ["comment": f(8, italic: true), "string": f(2), "keyword": f(5), "type": f(6), "constant": f(3),
                "number": f(3), "function-name": f(4), "preprocessor": f(1), "builtin": f(6), "variable": f(4),
                "error": f(1), "warning": f(3), "error-location": { var s = f(4); s.underline = true; return s }()]
    }()
    public static var table: [String: CellStyle] = builtin
    static var ids: [String: UInt32] = [:]

    public static func id(_ name: String) -> UInt32 {
        if let i = ids[name] { return i }
        let i = table[name].map { StyleTable.shared.id($0) } ?? 0
        ids[name] = i
        return i
    }
}

extension Editor {
    /// 顔を定義し直す（色付け済みのバッファは付け直す）
    public func setFace(_ name: String, _ style: CellStyle) {
        Faces.table[name] = style
        Faces.ids[name] = nil
        for b in buffers { b.fontValidLines = 0; b.fontChangedFrom = nil; b.fontStates = [0] }
    }

    /// モードの色付けの規則（子から親へたどって最初のもの）
    func syntax(of b: Buffer) -> SyntaxRules? {
        modeChain(b.majorMode).reversed().lazy.compactMap(\.syntax).first
    }

    /// 行 lastLine まで色を付ける（描画の前に、見えている範囲で呼ぶ）。付けた行の数を返す
    @discardableResult
    public func fontify(_ b: Buffer, through lastLine: Int) -> Int {
        guard b.terminal == nil, !b.ownsStyles else { return 0 }
        guard let rules = syntax(of: b) else {
            if b.hasStyles { b.clearStyles() }
            b.fontMode = nil
            return 0
        }
        if b.fontMode != b.majorMode {
            b.fontMode = b.majorMode
            b.fontValidLines = 0; b.fontStates = [0]; b.fontChangedFrom = nil
            b.clearStyles()
        }
        if let p = b.fontChangedFrom {
            let l = b.line(of: min(p, b.count))
            b.fontValidLines = min(b.fontValidLines, l)
            b.fontChangedFrom = nil
        }
        if b.fontStates.count > b.fontValidLines + 1 { b.fontStates.removeSubrange((b.fontValidLines + 1)...) }
        let last = min(lastLine, b.lineCount - 1)
        var n = 0
        while b.fontValidLines <= last {
            let l = b.fontValidLines
            let ls = b.lineStart(l), le = b.lineEnd(l)
            let chars = Array(b.chars[ls..<le])
            let (ids, exit) = Highlighter.line(chars, LineState(rawValue: b.fontStates[l]) ?? .normal, rules)
            b.setStyles(ids, at: ls)
            b.fontStates.append(exit.rawValue)
            b.fontValidLines += 1
            n += 1
        }
        return n
    }
}

/// 1 行の色付け
enum Highlighter {
    static func line(_ c: [Character], _ entry: LineState, _ r: SyntaxRules) -> ([UInt32], LineState) {
        var ids = [UInt32](repeating: 0, count: c.count)
        var marked = [Bool](repeating: false, count: c.count)   // コメント・文字列・キーワード・数（正規表現を当てない）
        let comment = Faces.id("comment"), string = Faces.id("string"), number = Faces.id("number")
        var state = entry
        var i = 0

        func at(_ p: Int, _ s: [Character]) -> Bool {
            guard !s.isEmpty, p + s.count <= c.count else { return false }
            for k in 0..<s.count where c[p + k] != s[k] { return false }
            return true
        }
        func paint(_ a: Int, _ b: Int, _ id: UInt32) {
            for k in a..<min(b, c.count) { ids[k] = id; marked[k] = true }
        }
        func isWord(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || r.extraWordChars.contains(ch) }

        while i < c.count {
            if state == .blockComment, let bc = r.blockComment {
                var j = i
                while j < c.count && !at(j, bc.close) { j += 1 }
                if j < c.count { paint(i, j + bc.close.count, comment); i = j + bc.close.count; state = .normal }
                else { paint(i, c.count, comment); i = c.count }
                continue
            }
            let ch = c[i]
            if r.lineComment.contains(where: { at(i, $0) }) { paint(i, c.count, comment); break }
            if let bc = r.blockComment, at(i, bc.open) {
                paint(i, i + bc.open.count, comment); i += bc.open.count; state = .blockComment; continue
            }
            if r.stringDelimiters.contains(ch) {
                var j = i + 1
                while j < c.count && c[j] != ch { if let e = r.escape, c[j] == e { j += 1 }; j += 1 }
                paint(i, j + 1, string); i = min(c.count, j + 1); continue
            }
            if ch.isNumber && r.numbers && (i == 0 || !isWord(c[i - 1])) {
                var j = i
                while j < c.count && (isWord(c[j]) || c[j] == ".") { j += 1 }
                paint(i, j, number); i = j; continue
            }
            if isWord(ch) {
                var j = i
                while j < c.count && isWord(c[j]) { j += 1 }
                if let face = r.keywords[String(c[i..<j])] { paint(i, j, Faces.id(face)) }
                i = j; continue
            }
            i += 1
        }

        // 正規表現の規則（UTF-16 の位置を文字の位置に直して当てる）
        if !r.patterns.isEmpty {
            let s = String(c)
            var u16ToChar = [Int](); u16ToChar.reserveCapacity(c.count + 1)
            for (k, ch) in c.enumerated() { for _ in 0..<ch.utf16.count { u16ToChar.append(k) } }
            u16ToChar.append(c.count)
            let ns = s as NSString
            for p in r.patterns {
                let id = Faces.id(p.face)
                p.regex.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
                    guard let m, p.group < m.numberOfRanges else { return }
                    let rr = m.range(at: p.group)
                    guard rr.location != NSNotFound, rr.length > 0 else { return }
                    let a = u16ToChar[rr.location], b = u16ToChar[min(u16ToChar.count - 1, rr.location + rr.length)]
                    for k in a..<b where !marked[k] { ids[k] = id }
                }
            }
        }
        return (ids, state)
    }
}

extension Buffer {
    /// モードが変わった（色付けを最初からやり直す）
    func syntaxChanged() { fontMode = nil }
}
