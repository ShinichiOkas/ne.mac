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
    /// 正規表現の規則は先に当たったものを優先する（後の規則は塗られた所を塗らない）
    public var exclusivePatterns = false
    /// コードブロック（Markdown の ``` など）: 始まり・終わりの行と、中を色付けする言語
    public var codeBlock: CodeBlockRule?
    /// | で区切る表の桁を揃えて見せる（画面の上だけ。ファイルは書き換えない）
    public var alignTables = false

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
        if let kw = o["keywords"] {
            guard let d = kw as? [String: Any] else { throw EditorError("keywords はオブジェクト（顔の名前 → 語の配列）") }
            for face in d.keys.sorted() {
                guard let words = d[face] as? [Any] else { throw EditorError("keywords の値は語（文字列）の配列: \(face)") }
                for w in words {
                    guard let w = w as? String else { throw EditorError("keywords の語は文字列: \(face) の \(w)") }
                    keywords[w] = face
                }
            }
        }
        if let x = o["exclusive"] as? Bool { exclusivePatterns = x }
        if let t = o["alignTables"] as? Bool { alignTables = t }
        for p in (o["patterns"] as? [[String: Any]]) ?? [] {
            guard let m = p["match"] as? String else { throw EditorError("patterns の各項目には match が要ります") }
            let re: NSRegularExpression
            do { re = try NSRegularExpression(pattern: m, options: [.anchorsMatchLines]) }
            catch { throw EditorError("正規表現が読めません: \(m)") }
            if let face = p["face"] as? String {
                patterns.append((re, p["group"] as? Int ?? 0, face))
            } else if let fs = p["faces"] {
                // 組ごとの顔（{"1": "markup", "2": "bold", "3": "markup"}）。組の番号の数の順に当てる（"10" は "2" の後）
                guard let faces = fs as? [String: Any] else { throw EditorError("faces はオブジェクト（組の番号 → 顔の名前）: \(m)") }
                var groups: [(Int, String)] = []
                for (g, face) in faces {
                    guard let gi = Int(g), gi >= 0 else { throw EditorError("faces の鍵は組の番号: \(g)") }
                    guard let face = face as? String else { throw EditorError("faces の値は顔の名前（文字列）: \(g)") }
                    groups.append((gi, face))
                }
                for (gi, face) in groups.sorted(by: { $0.0 < $1.0 }) { patterns.append((re, gi, face)) }
            } else { throw EditorError("patterns の各項目には face か faces が要ります: \(m)") }
        }
        if let c = o["codeBlock"] as? [String: Any] {
            guard let b = c["begin"] as? String, let e = c["end"] as? String else { throw EditorError("codeBlock には begin と end が要ります") }
            do {
                codeBlock = CodeBlockRule(begin: try NSRegularExpression(pattern: b), end: try NSRegularExpression(pattern: e),
                                          languageGroup: c["languageGroup"] as? Int ?? 0, face: c["face"] as? String ?? "code-block",
                                          fenceFace: c["fenceFace"] as? String ?? "markup",
                                          aliases: c["aliases"] as? [String: String] ?? [:])
            } catch { throw EditorError("codeBlock の正規表現が読めません") }
        }
    }
}

/// コードブロックの規則（中は言語のモードの規則で色付けし、背景に face を重ねる）
public struct CodeBlockRule {
    public let begin: NSRegularExpression
    public let end: NSRegularExpression
    /// begin の何番目の組が言語の名前か（0 なら言語なし）
    public let languageGroup: Int
    public let face: String
    public let fenceFace: String
    /// 言語の名前 → モード（"javascript" → "js-mode" など）
    public let aliases: [String: String]
}

/// 行の頭の状態（0: 普通・1: ブロックコメントの中・2 以上: コードブロックの中〈言語の番号 × 2 ＋ 中のブロックコメント〉）
enum LineState: UInt8 { case normal = 0, blockComment = 1 }

/// 顔（face）: 名前付きの見た目。既定は 16 色の番号（明暗の外観に合わせて表示側が色を決める）
public enum Faces {
    /// 既定の顔（customize の「既定に戻す」に使う）
    public static let builtin: [String: CellStyle] = {
        func f(_ i: UInt8, italic: Bool = false) -> CellStyle { var s = CellStyle(); s.fg = .indexed(i); s.italic = italic; return s }
        return ["comment": f(8, italic: true), "string": f(2), "keyword": f(5), "type": f(6), "constant": f(3),
                "number": f(3), "function-name": f(4), "preprocessor": f(1), "builtin": f(6), "variable": f(4),
                "error": f(1), "warning": f(3), "error-location": { var s = f(4); s.underline = true; return s }(),
                // 文章（Markdown など）の顔。色はシステムの色（外観に合わせる）
                "bold": { var s = CellStyle(); s.bold = true; return s }(),
                "italic": { var s = CellStyle(); s.italic = true; return s }(),
                "bold-italic": { var s = CellStyle(); s.bold = true; s.italic = true; return s }(),
                "strike": { var s = CellStyle(); s.strike = true; s.fg = .named("secondary"); return s }(),
                "markup": { var s = CellStyle(); s.fg = .named("tertiary"); return s }(),
                "code": { var s = CellStyle(); s.fg = .named("pink"); s.bg = .named("code-bg"); return s }(),
                "code-block": { var s = CellStyle(); s.bg = .named("code-bg"); return s }(),
                "link": { var s = CellStyle(); s.fg = .named("link"); s.underline = true; return s }(),
                "url": { var s = CellStyle(); s.fg = .named("secondary"); return s }(),
                "heading-1": { var s = CellStyle(); s.fg = .named("blue"); s.bold = true; s.underline = true; return s }(),
                "heading-2": { var s = CellStyle(); s.fg = .named("purple"); s.bold = true; return s }(),
                "heading-3": { var s = CellStyle(); s.fg = .named("teal"); s.bold = true; return s }(),
                "heading-4": { var s = CellStyle(); s.fg = .named("indigo"); s.bold = true; return s }(),
                "quote": { var s = CellStyle(); s.fg = .named("secondary"); s.italic = true; s.bg = .named("quote-bg"); return s }(),
                "list-marker": { var s = CellStyle(); s.fg = .named("orange"); s.bold = true; return s }(),
                "checkbox": { var s = CellStyle(); s.fg = .named("green"); s.bold = true; return s }(),
                "checkbox-done": { var s = CellStyle(); s.fg = .named("secondary"); s.strike = true; return s }(),
                "table": { var s = CellStyle(); s.fg = .named("tertiary"); return s }(),
                "hr": { var s = CellStyle(); s.fg = .named("tertiary"); s.strike = true; return s }()]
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
        Highlighter.overlayCache = [:]
        for b in buffers { b.fontValidLines = 0; b.fontChangedFrom = nil; b.fontStates = [0] }
    }

    /// 在るメジャーモードの色付けの規則だけを置き換える（キー・フックなどは変えない。色付け済みのバッファは付け直す）。
    /// コアのモード（compilation-mode・grep-mode など）の規則を同梱の JS が宣言するための口（AD-5・nem.setModeSyntax）
    public func setModeSyntax(_ name: String, _ rules: SyntaxRules) throws {
        guard let m = majorModes[name] else { throw EditorError("モードがありません: \(name)") }
        m.syntax = rules
        for b in buffers { b.fontValidLines = 0; b.fontChangedFrom = nil; b.fontStates = [0]; b.tableCache = [:] }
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
            let (ids, exit) = fontifyLine(chars, b.fontStates[l], rules)
            b.setStyles(ids, at: ls)
            b.fontStates.append(exit)
            b.fontValidLines += 1
            n += 1
        }
        return n
    }
}

extension Editor {
    /// 1 行を色付けする。コードブロックの中は、その言語のモードの規則で色付けして背景を重ねる
    func fontifyLine(_ c: [Character], _ st: UInt8, _ r: SyntaxRules) -> ([UInt32], UInt8) {
        guard let cb = r.codeBlock else {
            let (ids, exit) = Highlighter.line(c, LineState(rawValue: min(st, 1)) ?? .normal, r)
            return (ids, exit.rawValue)
        }
        let s = String(c)
        let full = NSRange(location: 0, length: (s as NSString).length)
        let fence = Highlighter.overlay(Faces.id(cb.fenceFace), cb.face)
        if st >= 2 {
            let v = Int(st) - 2, li = v >> 1, inner = UInt8(v & 1)
            if cb.end.firstMatch(in: s, range: full) != nil {
                return (Array(repeating: fence, count: c.count), 0)
            }
            let lang = Highlighter.languages[li]
            guard let ir = embeddedRules(lang, cb) else {
                return (Array(repeating: Highlighter.overlay(0, cb.face), count: c.count), st)
            }
            let (ids, exit) = Highlighter.line(c, LineState(rawValue: inner) ?? .normal, ir)
            return (ids.map { Highlighter.overlay($0, cb.face) }, UInt8(2 + li * 2) + exit.rawValue)
        }
        if let m = cb.begin.firstMatch(in: s, range: full) {
            var lang = ""
            if cb.languageGroup > 0, cb.languageGroup < m.numberOfRanges, m.range(at: cb.languageGroup).location != NSNotFound {
                lang = (s as NSString).substring(with: m.range(at: cb.languageGroup)).lowercased()
            }
            return (Array(repeating: fence, count: c.count), UInt8(2 + Highlighter.languageIndex(lang) * 2))
        }
        let (ids, exit) = Highlighter.line(c, LineState(rawValue: min(st, 1)) ?? .normal, r)
        return (ids, exit.rawValue)
    }

    /// コードブロックの言語の規則（別名 → 拡張子からのモード → 名前-mode）
    func embeddedRules(_ lang: String, _ cb: CodeBlockRule) -> SyntaxRules? {
        guard !lang.isEmpty else { return nil }
        let mode = cb.aliases[lang]
            ?? { let m = modeFor(fileName: "x.\(lang)"); return m == "fundamental-mode" ? nil : m }()
            ?? (majorModes["\(lang)-mode"] != nil ? "\(lang)-mode" : nil)
        guard let mode else { return nil }
        var r = modeChain(mode).reversed().lazy.compactMap(\.syntax).first
        r?.codeBlock = nil   // 入れ子のコードブロックは見ない
        return r
    }
}

extension Editor {
    /// コードを言語のモードの規則で色付けし、HTML にする（<span class="f-顔の名前">。プレビューなどで使う）
    public func highlightHTML(_ code: String, language lang: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let none = CodeBlockRule(begin: try! NSRegularExpression(pattern: "$^"), end: try! NSRegularExpression(pattern: "$^"),
                                 languageGroup: 0, face: "", fenceFace: "", aliases: [:])
        guard let rules = embeddedRules(lang.lowercased(), none) else { return esc(code) }
        // 顔の id → 名前
        var names: [UInt32: String] = [:]
        for n in Faces.table.keys.sorted() { let i = Faces.id(n); if i != 0 && names[i] == nil { names[i] = n } }
        var out = ""
        var state = LineState.normal
        for (li, line) in code.components(separatedBy: "\n").enumerated() {
            if li > 0 { out += "\n" }
            let chars = Array(line)
            let (ids, exit) = Highlighter.line(chars, state, rules)
            state = exit
            var i = 0
            while i < chars.count {
                var j = i
                while j < chars.count && ids[j] == ids[i] { j += 1 }
                let text = esc(String(chars[i..<j]))
                if let n = names[ids[i]] { out += "<span class=\"f-\(n)\">\(text)</span>" } else { out += text }
                i = j
            }
        }
        return out
    }
}

/// 1 行の色付け
enum Highlighter {
    /// コードブロックの言語の一覧（行の状態に番号で入れる）
    static var languages: [String] = [""]
    static func languageIndex(_ l: String) -> Int {
        if let i = languages.firstIndex(of: l) { return i }
        guard languages.count < 126 else { return 0 }
        languages.append(l)
        return languages.count - 1
    }

    /// 見た目 id に、顔 face の背景を重ねる（コードブロックの背景）
    static var overlayCache: [String: UInt32] = [:]
    static func overlay(_ id: UInt32, _ face: String) -> UInt32 {
        let key = "\(id)/\(face)"
        if let v = overlayCache[key] { return v }
        var st = StyleTable.shared.style(id)
        let f = Faces.table[face] ?? CellStyle()
        if f.bg != .default { st.bg = f.bg }
        if st.fg == .default { st.fg = f.fg }
        let v = StyleTable.shared.id(st)
        overlayCache[key] = v
        return v
    }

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
                    guard let m, p.group >= 0, p.group < m.numberOfRanges else { return }
                    let rr = m.range(at: p.group)
                    guard rr.location != NSNotFound, rr.length > 0 else { return }
                    let a = u16ToChar[rr.location], b = u16ToChar[min(u16ToChar.count - 1, rr.location + rr.length)]
                    for k in a..<b where !marked[k] { ids[k] = id; if r.exclusivePatterns { marked[k] = true } }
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
