import Foundation

// インクリメンタル検索（AD-1・ad1-commands §6・features §9・S-80・S-81・S-94）

public struct ISearchState {
    public var forward: Bool
    public var query: String
    /// 各追加操作で足した文字数の履歴（DEL が C-w や C-y の分を 1 まとまりで戻すため）
    public var queryChunks: [Int] = []
    public var origin: Int
    public var match: Range<Int>?
    public var failing: Bool
    public var wrapped: Bool = false
    public var overwrapped: Bool = false
    /// C-s / C-r で次の一致へ進んだ回数
    public var steps = 0
    /// 検索方式（排他: regexp / wordMode / symbolMode / charFold）
    public var regexp = false
    public var wordMode = false
    public var symbolMode = false
    public var charFold = false
    /// 空白のゆるい照合（文字列は既定 true、正規表現は既定 false。ad1-commands §6.7）
    public var laxWhitespace: Bool
    /// 大小の区別の強制（nil は検索語から決める、true は区別なし、false は区別あり）
    public var caseFoldOverride: Bool? = nil
    /// 見えない文字の一致（初期値 true = search-invisible open。1 回目の M-s i で false → [match only visible text]）
    public var invisible: Bool = true
    /// 正規表現が書きかけ（読めない）
    public var incomplete = false
    /// 直前の操作が char-fold の末尾部分一致を許す操作か（文字入力・isearch-del-char・貼り付け）
    public var lastOpWasLaxEnd: Bool = true
    /// 失敗中に続けて yank する位置の続き
    public var yankEndPos: Int? = nil
    /// 直前の操作が C-y / M-y（kill-ring 貼り付け）か
    public var lastWasYankKill: Bool = false
    public var yankKillIndex: Int = 0
    public var yankKillBaseQuery: String = ""
    public var yankKillBaseChunks: [Int] = []
    /// 履歴参照のインデックス（M-p / M-n）
    public var ringIndex: Int? = nil
    /// エコー末尾の一時注記
    public var echoSuffix: String = ""

    public init(forward: Bool, query: String = "", origin: Int, match: Range<Int>? = nil,
                failing: Bool = false, regexp: Bool = false) {
        self.forward = forward
        self.query = query
        self.origin = origin
        self.match = match
        self.failing = failing
        self.regexp = regexp
        self.laxWhitespace = !regexp
    }
}

struct ISearchQuoteState {
    let count: Int
    var octalDigits: String = ""
}

extension Editor {
    // MARK: - 開始・終了

    func isearchStart(forward: Bool, regexp: Bool = false) {
        // すでに検索中なら前の検索を確定・記録してから新しく始める（S-81 ⒟）
        if isearch != nil { isearchExit() }
        let st = ISearchState(forward: forward, query: "", origin: point, match: nil, failing: false, regexp: regexp)
        isearch = st
        pushISearchKeyState()
        isearchEcho()
    }

    func pushISearchKeyState() {
        _ = popKeyState(named: "isearch")
        let km = namedKeymaps["isearch"] ?? Keymap()
        pushKeyState(KeyState(name: "isearch", keymap: km, unbound: .exitAndProcess,
                              printingCommand: "isearch-printing-char", allowPrefix: true,
                              onExit: { ed in ed.isearchExit() }))
    }

    /// 検索状態を取得（スタック最上位が isearch のときだけ。S-81 §6.3）
    func requireISearch() throws -> ISearchState {
        guard topKeyState(named: "isearch") != nil, let s = isearch else {
            throw EditorError("isearch is not active")
        }
        return s
    }

    /// 検索中でなければ文字列の前向き検索を始めてから状態を返す（isearch-yank-kill・isearch-toggle-* 用。§6.3）
    func ensureISearch() -> ISearchState {
        if topKeyState(named: "isearch") == nil || isearch == nil {
            isearchStart(forward: true, regexp: false)
        }
        return isearch!
    }

    func pushSearchHistory(_ q: String, regexp: Bool) {
        guard !q.isEmpty else { return }
        if regexp {
            lastRegexpSearch = q
            regexpSearchRing.removeAll { $0 == q }
            regexpSearchRing.append(q)
            if regexpSearchRing.count > 16 { regexpSearchRing.removeFirst() }
        } else {
            lastSearch = q
            searchRing.removeAll { $0 == q }
            searchRing.append(q)
            if searchRing.count > 16 { searchRing.removeFirst() }
        }
    }

    func isearchDisplayQuery(_ q: String) -> String {
        q.replacingOccurrences(of: "\n", with: "^J").replacingOccurrences(of: "\t", with: "^I")
    }

    func isearchEcho(suffix: String? = nil) {
        guard let s = isearch else { return }
        var pfx = ""
        if s.failing { pfx += "Failing " }
        if s.overwrapped { pfx += "Overwrapped " }
        else if s.wrapped { pfx += "Wrapped " }
        if s.caseFoldOverride == false { pfx += "case-sensitive " }
        if s.regexp { pfx += "Regexp " }
        else if s.wordMode { pfx += "Word " }
        else if s.symbolMode { pfx += "Symbol " }
        else if s.charFold { pfx += "Char-fold " }
        let dir = s.forward ? "" : " backward"
        let suf = suffix ?? s.echoSuffix
        let inc = s.incomplete ? " [incomplete input]" : ""
        let sufText = suf.isEmpty ? "" : " \(suf)"
        message("\(pfx)I-search\(dir): \(isearchDisplayQuery(s.query))\(inc)\(sufText)", log: false)
    }

    // MARK: - 検索の照合

    /// 書記素の並びで query を探す（fold が true なら大小を区別しない）
    static func find(_ q: [Character], in chars: [Character], from: Int, forward: Bool, fold: Bool? = nil) -> Range<Int>? {
        guard !q.isEmpty, q.count <= chars.count else { return nil }
        let cf = fold ?? !q.contains { $0.isUppercase }
        func eq(_ a: Character, _ b: Character) -> Bool {
            cf ? a.lowercased() == b.lowercased() : a == b
        }
        func matches(at i: Int) -> Bool {
            for j in 0..<q.count where !eq(chars[i + j], q[j]) { return false }
            return true
        }
        let last = chars.count - q.count
        if forward {
            var i = max(0, from)
            while i <= last { if matches(at: i) { return i..<(i + q.count) }; i += 1 }
        } else {
            var i = min(last, from - q.count)
            while i >= 0 { if matches(at: i) { return i..<(i + q.count) }; i -= 1 }
        }
        return nil
    }

    func isearchCaseFold(_ s: ISearchState) -> Bool {
        if let ov = s.caseFoldOverride { return ov }
        if s.regexp { return !Editor.regexHasUppercase(s.query) }
        return !s.query.contains { $0.isUppercase }
    }

    /// 正規表現文字列の中の（[...] の外・非エスケープ・量指定子直前でない）空白の連なりを `[ \t]+` に直す
    static func applyRegexpLaxWhitespace(_ pattern: String) -> String {
        let cs = Array(pattern)
        var out = ""
        var i = 0
        var inClass = false
        while i < cs.count {
            let c = cs[i]
            if c == "\\" && i + 1 < cs.count {
                out.append(c); out.append(cs[i + 1]); i += 2; continue
            }
            if c == "[" && !inClass {
                inClass = true; out.append(c); i += 1; continue
            }
            if c == "]" && inClass {
                inClass = false; out.append(c); i += 1; continue
            }
            if !inClass && (c == " " || c == "\t") {
                var j = i
                while j < cs.count && (cs[j] == " " || cs[j] == "\t") { j += 1 }
                // 後ろが * + ? { または \{ なら字面のまま
                let nextQuant: Bool = {
                    if j >= cs.count { return false }
                    if "*+?{".contains(cs[j]) { return true }
                    if cs[j] == "\\" && j + 1 < cs.count && cs[j + 1] == "{" { return true }
                    return false
                }()
                if nextQuant {
                    for k in i..<j { out.append(cs[k]) }
                } else {
                    out += "[ \\t]+"
                }
                i = j
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// 語文字か（_ を含めない: Emacs の構文 w・C-w 用）
    static func isWordCharNoUnderscore(_ c: Character) -> Bool {
        c.isLetter || c.isNumber
    }

    /// 記号・語文字か（_ を含む: C-M-w・forward-word・Symbol 検索用）
    static func isSymbolChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_"
    }

    /// 現在の ISearchState を正規表現として組み立てる（通常の単純文字列検索で済む場合は nil を返す）
    func isearchEffectiveRegexPattern(_ s: ISearchState, forRecording: Bool = false) -> String? {
        if s.regexp {
            let body = s.laxWhitespace ? Editor.applyRegexpLaxWhitespace(s.query) : s.query
            if forRecording && (s.caseFoldOverride != nil || s.laxWhitespace) {
                return (isearchCaseFold(s) ? "(?i)" : "(?-i)") + body
            }
            return body
        }
        if s.wordMode {
            // 語の塊を非語連なりでつなぎ前後を語の境目 \b に（word-search-regexp）
            let cs = Array(s.query)
            var words: [String] = []
            var cur = ""
            for c in cs {
                if Editor.isWordCharNoUnderscore(c) {
                    cur.append(c)
                } else {
                    if !cur.isEmpty { words.append(cur); cur = "" }
                }
            }
            if !cur.isEmpty { words.append(cur) }
            let body: String
            if words.isEmpty {
                body = NSRegularExpression.escapedPattern(for: s.query)
            } else {
                body = "\\b" + words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "\\W+") + "\\b"
            }
            return forRecording ? (isearchCaseFold(s) ? "(?i)" : "(?-i)") + body : body
        }
        if s.symbolMode {
            let trimmed = s.query
            let inner: String
            if s.laxWhitespace {
                inner = Editor.escapeWithLaxWhitespace(trimmed)
            } else {
                inner = NSRegularExpression.escapedPattern(for: trimmed)
            }
            let body = "(?<!\\w)" + inner + "(?!\\w)"
            return forRecording ? (isearchCaseFold(s) ? "(?i)" : "(?-i)") + body : body
        }
        if s.charFold {
            let body = CharFold.toRegexp(s.query, laxEnd: forRecording ? false : s.lastOpWasLaxEnd,
                                         laxWhitespace: s.laxWhitespace, foldCase: isearchCaseFold(s))
            return forRecording ? (isearchCaseFold(s) ? "(?i)" : "(?-i)") + body : body
        }
        if s.laxWhitespace && s.query.contains(where: { $0 == " " || $0 == "\t" }) {
            let body = Editor.escapeWithLaxWhitespace(s.query)
            return forRecording ? (isearchCaseFold(s) ? "(?i)" : "(?-i)") + body : body
        }
        if forRecording && s.caseFoldOverride != nil {
            let body = NSRegularExpression.escapedPattern(for: s.query)
            return (isearchCaseFold(s) ? "(?i)" : "(?-i)") + body
        }
        return nil
    }

    static func escapeWithLaxWhitespace(_ s: String) -> String {
        let cs = Array(s)
        var out = ""
        var i = 0
        while i < cs.count {
            if cs[i] == " " || cs[i] == "\t" {
                while i < cs.count && (cs[i] == " " || cs[i] == "\t") { i += 1 }
                out += "[ \\t]+"
            } else {
                var j = i
                while j < cs.count && cs[j] != " " && cs[j] != "\t" { j += 1 }
                out += NSRegularExpression.escapedPattern(for: String(cs[i..<j]))
                i = j
            }
        }
        return out
    }

    func compileISearchRegex(_ pattern: String, fold: Bool) throws -> NSRegularExpression {
        let opts: NSRegularExpression.Options = fold ? [.anchorsMatchLines, .caseInsensitive] : [.anchorsMatchLines]
        return try NSRegularExpression(pattern: pattern, options: opts)
    }

    func isearchFind(state s: ISearchState, from: Int) -> (range: Range<Int>?, incomplete: Bool) {
        guard !s.query.isEmpty else { return (nil, false) }
        let fold = isearchCaseFold(s)
        if let pat = isearchEffectiveRegexPattern(s, forRecording: false) {
            guard let re = try? compileISearchRegex(pat, fold: fold) else { return (nil, true) }
            let t = RegexText(currentBuffer.chars)
            let m = Editor.findRegex(re, in: t, from: from, forward: s.forward)
            return (m.map { t.range($0.range) }, false)
        }
        return (Editor.find(Array(s.query), in: currentBuffer.chars, from: from, forward: s.forward, fold: fold), false)
    }

    func isearchSearch(from: Int) {
        guard var s = isearch else { return }
        s.echoSuffix = ""
        if s.query.isEmpty {
            s.match = nil; s.failing = false; s.incomplete = false; isearch = s
            point = s.origin
            isearchEcho(); return
        }
        let clampedFrom = max(0, min(from, currentBuffer.count))
        let res = isearchFind(state: s, from: clampedFrom)
        s.incomplete = res.incomplete
        if res.incomplete {
            isearch = s; isearchEcho(); return
        }
        if let r = res.range {
            s.match = r
            s.failing = false
            s.yankEndPos = r.upperBound
            point = s.forward ? r.upperBound : r.lowerBound
        } else {
            s.failing = true
            beepHandler?()
        }
        isearch = s
        isearchEcho()
    }

    /// 検索語に text を足して探し直す（文字入力・yank 系共通）
    func isearchAppend(_ text: String, chunked: Bool = false, laxEnd: Bool = true, isYankKill: Bool = false) {
        guard var s = isearch else { return }
        if !text.isEmpty {
            s.query += text
            if chunked {
                s.queryChunks.append(text.count)
            } else {
                for _ in text { s.queryChunks.append(1) }
            }
        }
        s.lastOpWasLaxEnd = laxEnd
        s.lastWasYankKill = isYankKill
        s.ringIndex = nil
        isearch = s
        let from: Int
        if let m = s.match {
            if s.forward {
                from = m.lowerBound
            } else {
                // 後ろ向き: 今の一致の頭から新しい長さ分伸ばした位置（バッファ末尾まで）から探し直す
                from = min(currentBuffer.count, m.upperBound + text.count)
            }
        } else {
            from = s.forward ? s.origin : min(currentBuffer.count, s.origin + text.count)
        }
        isearchSearch(from: from)
    }

    /// yank 系で検索語へ足す前の加工（大文字が無ければ小文字化、正規表現ならエスケープ）
    func prepareISearchYank(_ raw: String, state s: ISearchState) -> String {
        var str = raw
        if !s.query.contains(where: \.isUppercase) && s.caseFoldOverride != false {
            str = str.lowercased()
        }
        if s.regexp {
            str = NSRegularExpression.escapedPattern(for: str)
        }
        return str
    }

    // MARK: - 繰り返し（C-s / C-r / C-M-s / C-M-r）

    func isearchRepeat(forward: Bool, count: Int) throws {
        var s = try requireISearch()
        let fwd = count < 0 ? !forward : forward
        let times = max(1, abs(count))
        s.lastWasYankKill = false
        s.lastOpWasLaxEnd = false
        s.echoSuffix = ""
        if s.query.isEmpty {
            let prev = s.regexp ? (regexpSearchRing.last ?? lastRegexpSearch) : (searchRing.last ?? lastSearch)
            if !prev.isEmpty {
                s.query = prev
                s.queryChunks = Array(repeating: 1, count: prev.count)
                s.forward = fwd
                isearch = s
                isearchSearch(from: point)
                if times <= 1 { return }
                s = isearch!
            } else {
                s.forward = fwd
                isearch = s
                isearchEcho()
                return
            }
        }
        for _ in 0..<times {
            let dirChanged = (fwd != s.forward)
            s.forward = fwd
            if s.match != nil && !dirChanged { s.steps += 1 }
            isearch = s
            let nextFrom: Int
            if dirChanged, let m = s.match {
                nextFrom = fwd ? m.lowerBound : m.upperBound
            } else if s.failing {
                // 端で失敗した後は回り込み（wrap）
                if s.wrapped { s.overwrapped = true } else { s.wrapped = true }
                isearch = s
                nextFrom = fwd ? 0 : currentBuffer.count
            } else if let m = s.match {
                // 重なる一致を 1 つの一致として次へ進む（#82）。空の一致だけ向きへ 1 文字進める（#100）
                if m.isEmpty {
                    let moved = fwd ? m.upperBound + 1 : m.lowerBound - 1
                    if moved < 0 || moved > currentBuffer.count {
                        s.failing = true
                        isearch = s
                        beepHandler?()
                        isearchEcho()
                        return
                    }
                    nextFrom = moved
                } else {
                    nextFrom = fwd ? m.upperBound : m.lowerBound
                }
            } else {
                nextFrom = point
            }
            isearchSearch(from: nextFrom)
            guard let updated = isearch else { return }
            s = updated
            if s.failing { break }
        }
    }

    // MARK: - 終了・取り消し

    func isearchExit(recordResult: Bool = true) {
        _ = popKeyState(named: "isearch")
        _ = popKeyState(named: "isearch-help")
        isearchQuoteState = nil
        guard let s = isearch else { return }
        if recordResult && !s.query.isEmpty && s.match != nil && !s.failing {
            for inv in isearchReplay(s) { emit(inv) }
        }
        if s.origin != point {
            currentBuffer.pushMark(s.origin)
            message("Mark saved where search started")
        } else {
            message("", log: false)
        }
        if !s.query.isEmpty {
            pushSearchHistory(s.query, regexp: s.regexp)
        }
        isearch = nil
    }

    func isearchCancel() {
        _ = popKeyState(named: "isearch")
        _ = popKeyState(named: "isearch-help")
        isearchQuoteState = nil
        if let s = isearch {
            point = s.origin
            isearch = nil
        }
        message("Quit")
        beepHandler?()
    }

    /// 検索の記録（commands §9.3.1・#100・ad1-commands §6.7）:
    /// 始めた位置から再生して今のポイントに着く呼び出しの列。空の一致を重ねたときは forward-char / backward-char を挟む
    func isearchReplay(_ s: ISearchState) -> [Invocation] {
        let target = point
        let chars = currentBuffer.chars
        let useRegex = (s.regexp || s.wordMode || s.symbolMode || s.charFold || s.caseFoldOverride != nil
                        || (s.laxWhitespace && s.query.contains(where: { $0 == " " || $0 == "\t" })))
        let recPattern = useRegex ? (isearchEffectiveRegexPattern(s, forRecording: true) ?? s.query) : s.query
        let re = useRegex ? (try? Editor.compileRegex(recPattern)) : nil
        let t = useRegex ? RegexText(chars) : nil
        let q = Array(s.query)

        func step(forward: Bool, from p: Int) -> (pos: Int, empty: Bool)? {
            if let re, let t {
                guard let m = Editor.findRegex(re, in: t, from: p, forward: forward) else { return nil }
                let r = t.range(m.range)
                return (forward ? r.upperBound : r.lowerBound, r.isEmpty)
            }
            if useRegex { return nil }
            guard let r = Editor.find(q, in: chars, from: p, forward: forward) else { return nil }
            return (forward ? r.upperBound : r.lowerBound, r.isEmpty)
        }

        func cmdName(_ fwd: Bool) -> String {
            useRegex ? (fwd ? "re-search-forward" : "re-search-backward")
                     : (fwd ? "search-forward" : "search-backward")
        }
        func makeInv(_ fwd: Bool, _ n: Int) -> Invocation {
            var args: [String: Value] = [useRegex ? "regexp" : "string": .string(recPattern)]
            if n != 1 { args["count"] = .int(n) }
            return Invocation(cmdName(fwd), args)
        }

        // 始めた位置そのものに空の一致で留まった場合（C-M-s ^ RET）
        if target == s.origin, let first = step(forward: s.forward, from: s.origin), first.pos == target {
            return [makeInv(s.forward, 1)]
        }

        // 単純な単方向（空の一致で進まない場合は nil 扱い）
        func simpleCount(_ fwd: Bool, from: Int, to: Int) -> Int? {
            var p = from
            for n in 1...10_000 {
                guard let next = step(forward: fwd, from: p) else { return nil }
                if next.pos == p { return nil }
                p = next.pos
                if p == to { return n }
                if fwd ? p > to : p < to { return nil }
            }
            return nil
        }

        if let n = simpleCount(s.forward, from: s.origin, to: target) {
            return [makeInv(s.forward, n)]
        }
        // 空の一致を重ねて進んだ場合: 空の一致の次の探し始めの前に forward-char / backward-char を挟む
        func replayWithEmptySteps(_ fwd: Bool, from: Int, to: Int) -> [Invocation]? {
            var p = from
            var out: [Invocation] = []
            var runCount = 0
            func flushSearch() {
                if runCount > 0 { out.append(makeInv(fwd, runCount)); runCount = 0 }
            }
            for _ in 0..<10_000 {
                guard let next = step(forward: fwd, from: p) else { return nil }
                runCount += 1
                p = next.pos
                if p == to {
                    flushSearch()
                    return out
                }
                if fwd ? p > to : p < to { return nil }
                if next.empty {
                    flushSearch()
                    let moved = fwd ? p + 1 : p - 1
                    if moved < 0 || moved > chars.count { return nil }
                    out.append(Invocation(fwd ? "forward-char" : "backward-char", [:]))
                    p = moved
                }
            }
            return nil
        }
        if let seq = replayWithEmptySteps(s.forward, from: s.origin, to: target) {
            return seq
        }
        // 向きを替えた・一周した検索（2 つの呼び出し）
        if let m = s.match {
            let far = s.forward ? m.lowerBound : m.upperBound
            if let k = simpleCount(!s.forward, from: s.origin, to: far),
               let back = step(forward: s.forward, from: far), back.pos == target {
                return [makeInv(!s.forward, k), makeInv(s.forward, 1)]
            }
        }
        return [makeInv(s.forward, s.steps + 1)]
    }

    // MARK: - C-q（8 進の引用読み取り。handoff #2・36-isearch-final）

    func feedISearchQuote(_ rawKey: String) -> Bool {
        guard var qs = isearchQuoteState else { return false }
        let key = Keymap.normalize(rawKey)
        // 8 進数字 0〜7
        if key.count == 1, let c = key.first, c >= "0" && c <= "7" {
            qs.octalDigits.append(c)
            isearchQuoteState = qs
            return true
        }
        isearchQuoteState = nil
        if !qs.octalDigits.isEmpty {
            // 8 進コードの確定（桁数に上限なし）
            let code = UInt32(qs.octalDigits, radix: 8) ?? 0
            let ch = UnicodeScalar(code).map { String($0) } ?? ""
            if !ch.isEmpty {
                isearchAppend(String(repeating: ch, count: max(1, qs.count)), chunked: false, laxEnd: true)
            }
            // 終わりが RET / C-m なら捨てる。ほかの打は字を足してから普通に処理する
            if key == "RET" || key == "C-m" {
                return true
            }
            handleKey(key)
            return true
        }
        // 8 進でない 1 打を字として足す
        let ch: String
        switch key {
        case "C-j": ch = "\n"
        case "TAB", "C-i": ch = "\t"
        case "RET", "C-m": ch = "\r"
        case "SPC", "S-SPC": ch = " "
        default:
            if key.hasPrefix("C-"), key.count == 3, let a = key.last?.asciiValue {
                let lower = (a >= 65 && a <= 90) ? a - 64 : (a >= 97 && a <= 122 ? a - 96 : a & 0x1F)
                ch = UnicodeScalar(UInt32(lower)).map { String($0) } ?? ""
            } else if key.count == 1 {
                ch = key
            } else {
                ch = ""
            }
        }
        if !ch.isEmpty {
            isearchAppend(String(repeating: ch, count: max(1, qs.count)), chunked: false, laxEnd: true)
        }
        return true
    }

    // MARK: - ヘルパ（C-w / C-M-w / C-M-y / M-s C-e / C-M-z）

    func isearchYankStart(_ s: ISearchState) -> Int {
        if s.failing, let y = s.yankEndPos { return min(y, currentBuffer.count) }
        if !s.forward, let m = s.match { return m.upperBound }
        return point
    }

    func isearchYankText(_ raw: String, count: Int = 1) {
        guard var s = isearch else { return }
        if raw.isEmpty {
            message("End of buffer")
            beepHandler?()
            return
        }
        let prepared = prepareISearchYank(raw, state: s)
        s.yankEndPos = min(currentBuffer.count, isearchYankStart(s) + raw.count)
        isearch = s
        isearchAppend(prepared, chunked: true, laxEnd: true)
    }

    /// 語/記号を 1 つ（または 1 文字）取り出す（Emacs の isearch--yank-char-or-syntax）
    func yankWordSlice(from start: Int, count: Int, includeUnderscore: Bool) -> String {
        let chars = currentBuffer.chars
        guard start < chars.count else { return "" }
        let isW: (Character) -> Bool = includeUnderscore ? Editor.isSymbolChar : Editor.isWordCharNoUnderscore
        var p = start
        for _ in 0..<max(1, count) {
            guard p < chars.count else { break }
            let nextIsWord = isW(chars[p]) || (p + 1 < chars.count && isW(chars[p + 1]))
            if nextIsWord {
                while p < chars.count && !isW(chars[p]) { p += 1 }
                while p < chars.count && isW(chars[p]) { p += 1 }
            } else {
                p += 1
            }
        }
        return String(chars[start..<p])
    }

    // MARK: - ミニバッファ編集（M-e / M-p / M-n / C-u M-y / C-^）

    func isearchOpenEditString(initial: String) {
        guard let saved = isearch else { return }
        _ = popKeyState(named: "isearch")
        isearch = nil
        let prompt = "\(saved.regexp ? "Regexp " : "")I-search\(saved.forward ? "" : " backward"): "
        let histName = saved.regexp ? "replace-regexp" : "minibuffer"
        readString(prompt, initial: initial, history: histName) { [weak self] edited in
            guard let self else { return }
            var resumed = saved
            let q = edited.isEmpty ? (saved.regexp ? (self.regexpSearchRing.last ?? self.lastRegexpSearch)
                                                   : (self.searchRing.last ?? self.lastSearch)) : edited
            resumed.query = q
            resumed.queryChunks = Array(repeating: 1, count: q.count)
            resumed.lastWasYankKill = false
            resumed.lastOpWasLaxEnd = false
            self.isearch = resumed
            self.pushISearchKeyState()
            let from = saved.match.map { saved.forward ? $0.lowerBound : $0.upperBound } ?? saved.origin
            self.isearchSearch(from: from)
        }
    }

    func isearchOpenKillRingPicker() throws {
        let saved = try requireISearch()
        if let clip = clipboardRead?(), clip != lastClipboardRead, !clip.isEmpty {
            killRing.append(clip)
            lastClipboardRead = clip
        }
        guard !killRing.isEmpty else { throw EditorError("Kill ring is empty") }
        _ = popKeyState(named: "isearch")
        isearch = nil
        let candidates = Array(killRing.reversed())
        let table = CompletionTable(candidates: { _ in candidates }, spaceCompletes: false, requireMatch: false)
        readString("Yank from kill-ring: ", completion: table) { [weak self] chosen in
            guard let self else { return }
            let text = chosen.isEmpty ? (candidates.first ?? "") : chosen
            var resumed = saved
            resumed.lastWasYankKill = false
            self.isearch = resumed
            self.pushISearchKeyState()
            let prepared = self.prepareISearchYank(text, state: resumed)
            self.isearchAppend(prepared, chunked: true, laxEnd: true, isYankKill: false)
        }
    }

    // MARK: - コマンド登録（全 40+ コマンド）

    func isearchFromEdge(beginning: Bool, count: Int) throws {
        var s = try requireISearch()
        if s.query.isEmpty {
            s.query = s.regexp ? (regexpSearchRing.last ?? lastRegexpSearch) : (searchRing.last ?? lastSearch)
            s.queryChunks = Array(repeating: 1, count: s.query.count)
        }
        guard !s.query.isEmpty else { isearchEcho(); return }
        let goBegin = count < 0 ? !beginning : beginning
        let n = max(1, abs(count == 0 ? 1 : count))
        let b = currentBuffer
        var probe = s
        probe.forward = goBegin
        probe.lastOpWasLaxEnd = false
        var pos = goBegin ? 0 : b.count
        var found: Range<Int>? = nil
        for _ in 0..<n {
            let res = isearchFind(state: probe, from: pos)
            guard let m = res.range else {
                found = nil
                break
            }
            found = m
            pos = goBegin ? max(m.upperBound, m.lowerBound + 1) : min(m.lowerBound, m.upperBound - 1)
        }
        s.lastWasYankKill = false
        s.lastOpWasLaxEnd = false
        s.echoSuffix = ""
        if let m = found {
            s.match = m
            s.failing = false
            s.wrapped = false
            s.overwrapped = false
            s.incomplete = false
            point = s.forward ? m.upperBound : m.lowerBound
        } else {
            s.failing = true
            beepHandler?()
        }
        isearch = s
        isearchEcho()
    }

    func registerISearchCommands() {
        let count = Param.count

        // 段 1 の 7 コマンド
        define("isearch-repeat-forward", doc: "検索中だけ。次の一致へ進む（C-s・C-M-s）",
               params: [count], recordable: false) { e, a in
            try e.isearchRepeat(forward: true, count: a.count); return .null
        }
        define("isearch-repeat-backward", doc: "検索中だけ。前の一致へ戻る（C-r・C-M-r）",
               params: [count], recordable: false) { e, a in
            try e.isearchRepeat(forward: false, count: a.count); return .null
        }
        define("isearch-delete-char", doc: "検索中だけ。検索語の最後（C-w 等のまとまり）を消して探し直す（DEL）",
               recordable: false) { e, _ in
            var s = try e.requireISearch()
            s.lastWasYankKill = false
            s.lastOpWasLaxEnd = false
            if !s.query.isEmpty {
                let drop = s.queryChunks.popLast() ?? 1
                let n = min(drop, s.query.count)
                s.query.removeLast(n)
            }
            s.match = nil
            s.steps = 0
            s.wrapped = false
            s.overwrapped = false
            e.isearch = s
            e.isearchSearch(from: s.origin)
            return .null
        }
        define("isearch-exit", doc: "検索中だけ。検索を終える（RET・C-m）", recordable: false) { e, _ in
            _ = try e.requireISearch()
            e.isearchExit()
            return .null
        }
        define("isearch-abort", doc: "検索中だけ。失敗部分があれば削り、成功していれば始めた位置に戻ってやめる（C-g）",
               recordable: false) { e, _ in
            let s = try e.requireISearch()
            if s.failing && !s.query.isEmpty {
                while e.isearch?.failing == true, let q = e.isearch?.query, !q.isEmpty {
                    var t = e.isearch!
                    let drop = t.queryChunks.popLast() ?? 1
                    t.query.removeLast(min(drop, t.query.count))
                    t.match = nil
                    t.wrapped = false
                    t.overwrapped = false
                    e.isearch = t
                    e.isearchSearch(from: t.origin)
                }
                return .null
            }
            e.isearchCancel()
            return .null
        }
        define("isearch-yank-word-or-char", doc: "検索中だけ。ポイントの語（語でなければ 1 文字）を検索語へ足す（C-w）",
               params: [count], recordable: false) { e, a in
            let s = try e.requireISearch()
            let slice = e.yankWordSlice(from: e.isearchYankStart(s), count: a.count, includeUnderscore: false)
            e.isearchYankText(slice)
            return .null
        }
        define("isearch-printing-char", doc: "検索中だけ。文字を検索語へ足す（暗黙の割り当て・C-j・TAB・SPC）",
               params: [Param("text", .string, "足す文字列（省略で呼んだキーの文字）", default: .null), count],
               recordable: false) { e, a in
            _ = try e.requireISearch()
            let t: String
            if let explicit = a["text"]?.stringValue {
                t = explicit
            } else if !e.pendingInsert.isEmpty {
                t = e.pendingInsert
            } else if e.lastKey == "C-j" {
                t = "\n"
            } else if e.lastKey == "TAB" || e.lastKey == "C-i" {
                t = "\t"
            } else if e.lastKey == "SPC" || e.lastKey == "S-SPC" {
                t = " "
            } else if e.lastKey.count == 1 {
                t = e.lastKey
            } else {
                t = ""
            }
            let rep = max(1, a.count)
            e.isearchAppend(String(repeating: t, count: rep), chunked: false, laxEnd: true)
            return .null
        }

        // 段 7: 取り消し・削除・引用
        define("isearch-cancel", doc: "検索中だけ。始めた位置に戻って検索をやめる（ESC ESC ESC）", recordable: false) { e, _ in
            _ = try e.requireISearch()
            e.isearchCancel()
            return .null
        }
        define("isearch-del-char", doc: "検索中だけ。検索語の末尾 count 文字だけを消し、いまの一致の頭から探し直す（C-M-d）",
               params: [count], recordable: false) { e, a in
            var s = try e.requireISearch()
            let n = min(max(1, a.count), s.query.count)
            s.query.removeLast(n)
            var rem = n
            while rem > 0 && !s.queryChunks.isEmpty {
                let last = s.queryChunks.removeLast()
                if last > rem { s.queryChunks.append(last - rem); rem = 0 }
                else { rem -= last }
            }
            s.lastOpWasLaxEnd = true
            s.lastWasYankKill = false
            e.isearch = s
            let from = s.match.map { s.forward ? $0.lowerBound : $0.upperBound } ?? s.origin
            e.isearchSearch(from: from)
            return .null
        }
        define("isearch-quote-char", doc: "検索中だけ。次の 1 打（または 8 進コード）を検索語へ足す（C-q）",
               params: [count], recordable: false) { e, a in
            _ = try e.requireISearch()
            e.isearchQuoteState = ISearchQuoteState(count: max(1, a.count))
            return .null
        }

        // 段 7: 貼り付け（yank 系）
        define("isearch-yank-kill", doc: "検索中（外なら前方検索開始）。キルリングの先頭を検索語へ足す（C-y）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            if let clip = e.clipboardRead?(), clip != e.lastClipboardRead, !clip.isEmpty {
                e.killRing.append(clip)
                e.lastClipboardRead = clip
            }
            guard let top = e.killRing.last else { throw EditorError("Kill ring is empty") }
            s.yankKillBaseQuery = s.query
            s.yankKillBaseChunks = s.queryChunks
            s.yankKillIndex = e.killRing.count - 1
            e.isearch = s
            let prepared = e.prepareISearchYank(top, state: s)
            e.isearchAppend(prepared, chunked: true, laxEnd: true, isYankKill: true)
            return .null
        }
        define("isearch-yank-from-kill-ring", doc: "検索中だけ。キルリングから選んで検索語へ足す（C-u M-y）",
               recordable: false) { e, _ in
            try e.isearchOpenKillRingPicker()
            return .null
        }
        define("isearch-yank-pop-only",
               doc: "検索中だけ。直前が C-y/M-y なら 1 つ前の kill に差し替え、C-u 1 回だけならキルリングから選ぶ（M-y）",
               params: [count], recordable: false) { e, a in
            var s = try e.requireISearch()
            // 生の前置引数が C-u 1 回だけのときだけキルリングから選ぶ（handoff #12・36-isearch-final）
            if e.calledInteractively && e.lastConsumedPrefixState?.isRawSingleUniversal == true {
                try e.isearchOpenKillRingPicker()
                return .null
            }
            if s.lastWasYankKill && !e.killRing.isEmpty {
                let n = e.killRing.count
                let step = a.count
                let nextIdx = ((s.yankKillIndex - step) % n + n) % n
                s.yankKillIndex = nextIdx
                s.query = s.yankKillBaseQuery
                s.queryChunks = s.yankKillBaseChunks
                s.match = nil
                e.isearch = s
                let prepared = e.prepareISearchYank(e.killRing[nextIdx], state: s)
                e.isearchAppend(prepared, chunked: true, laxEnd: true, isYankKill: true)
                return .null
            }
            _ = try e.call("isearch-yank-kill")
            return .null
        }
        define("isearch-yank-pop", doc: "検索中だけ。直前が yank 系なら 1 つ前の kill に差し替え、そうでなければキルリングから選ぶ",
               recordable: false) { e, _ in
            var s = try e.requireISearch()
            if s.lastWasYankKill && !e.killRing.isEmpty {
                let n = e.killRing.count
                let nextIdx = ((s.yankKillIndex - 1) % n + n) % n
                s.yankKillIndex = nextIdx
                s.query = s.yankKillBaseQuery
                s.queryChunks = s.yankKillBaseChunks
                s.match = nil
                e.isearch = s
                let prepared = e.prepareISearchYank(e.killRing[nextIdx], state: s)
                e.isearchAppend(prepared, chunked: true, laxEnd: true, isYankKill: true)
                return .null
            }
            try e.isearchOpenKillRingPicker()
            return .null
        }
        define("isearch-yank-char", doc: "検索中だけ。ポイントから count 文字を検索語へ足す（C-M-y）",
               params: [count], recordable: false) { e, a in
            let s = try e.requireISearch()
            let start = e.isearchYankStart(s)
            let end = min(e.currentBuffer.count, start + max(1, a.count))
            e.isearchYankText(e.currentBuffer.text(start..<end))
            return .null
        }
        define("isearch-yank-symbol-or-char", doc: "検索中だけ。ポイントの記号（語の字と _）を検索語へ足す（C-M-w）",
               params: [count], recordable: false) { e, a in
            let s = try e.requireISearch()
            let slice = e.yankWordSlice(from: e.isearchYankStart(s), count: a.count, includeUnderscore: true)
            e.isearchYankText(slice)
            return .null
        }
        define("isearch-yank-line", doc: "検索中だけ。行末まで（行末なら次の行末まで）を検索語へ足す（M-s C-e）",
               params: [count], recordable: false) { e, a in
            let s = try e.requireISearch()
            let b = e.currentBuffer
            let start = e.isearchYankStart(s)
            var p = start
            for _ in 0..<max(1, a.count) {
                guard p < b.count else { break }
                let l = b.line(of: p)
                let le = b.lineEnd(l)
                if p == le {
                    if p < b.count {
                        p += 1 // 改行を越えて次の行末へ
                        if p < b.count { p = b.lineEnd(b.line(of: p)) }
                    }
                } else {
                    p = le
                }
            }
            e.isearchYankText(b.text(start..<p))
            return .null
        }
        define("isearch-yank-until-char", doc: "検索中だけ。次の char の手前までを検索語へ足す（C-M-z）",
               params: [Param("char", .string, "区切りの 1 文字（省略で次の 1 打を読む）", default: .null), count],
               recordable: false) { e, a in
            let s = try e.requireISearch()
            let runWith: (Character) -> Void = { target in
                let chars = e.currentBuffer.chars
                let start = e.isearchYankStart(s)
                var p = start
                var found = false
                for _ in 0..<max(1, a.count) {
                    var i = p
                    while i < chars.count && chars[i] != target { i += 1 }
                    if i < chars.count { p = i; found = true; if a.count > 1 { p = min(chars.count, i + 1) } }
                    else { found = false; break }
                }
                if !found { e.message("Char not found: \(target)"); e.beepHandler?(); return }
                let endPos = a.count > 1 ? max(start, p - 1) : p
                e.isearchYankText(e.currentBuffer.text(start..<endPos))
            }
            if let ch = a["char"]?.stringValue?.first {
                runWith(ch)
            } else {
                e.readChar("Yank until char: ") { k in
                    let c: Character = (k == "SPC") ? " " : (k.first ?? " ")
                    runWith(c)
                }
            }
            return .null
        }

        // 段 7: 履歴・編集（M-p / M-n / M-e）
        define("isearch-ring-retreat", doc: "検索中だけ。検索履歴の古い語を選んで編集する（M-p）", recordable: false) { e, _ in
            let s = try e.requireISearch()
            let ring = s.regexp ? e.regexpSearchRing : e.searchRing
            guard !ring.isEmpty else { e.message("No previous search ring entry"); e.beepHandler?(); return .null }
            let idx = s.ringIndex.map { max(0, $0 - 1) } ?? (ring.count - 1)
            var t = s; t.ringIndex = idx; e.isearch = t
            e.isearchOpenEditString(initial: ring[idx])
            return .null
        }
        define("isearch-ring-advance", doc: "検索中だけ。検索履歴の新しい語を選んで編集する（M-n）", recordable: false) { e, _ in
            let s = try e.requireISearch()
            let ring = s.regexp ? e.regexpSearchRing : e.searchRing
            guard !ring.isEmpty else { e.message("No next search ring entry"); e.beepHandler?(); return .null }
            let idx = s.ringIndex.map { min(ring.count - 1, $0 + 1) } ?? 0
            var t = s; t.ringIndex = idx; e.isearch = t
            e.isearchOpenEditString(initial: ring[idx])
            return .null
        }
        define("isearch-edit-string", doc: "検索中だけ。検索語をミニバッファで編集する（M-e・M-s e）", recordable: false) { e, _ in
            let s = try e.requireISearch()
            e.isearchOpenEditString(initial: s.query)
            return .null
        }

        // 段 7: 切り替え（検索外なら前方検索開始して切り替え）
        func researchFromCurrent(_ e: Editor, suffix: String = "") {
            guard var s = e.isearch else { return }
            s.lastOpWasLaxEnd = false
            s.lastWasYankKill = false
            s.echoSuffix = suffix
            e.isearch = s
            let from = s.match.map { s.forward ? $0.lowerBound : $0.upperBound } ?? s.origin
            e.isearchSearch(from: from)
            if !suffix.isEmpty { e.isearchEcho(suffix: suffix) }
        }
        define("isearch-toggle-case-fold", doc: "検索中（外なら開始）。大文字小文字の区別を切り替える（M-c・M-s c）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            let cur = e.isearchCaseFold(s)
            s.caseFoldOverride = !cur
            e.isearch = s
            researchFromCurrent(e, suffix: cur ? "[case sensitive]" : "[case insensitive]")
            return .null
        }
        define("isearch-toggle-regexp", doc: "検索中（外なら開始）。正規表現の検索を切り替える（M-r・M-s r）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            s.regexp.toggle()
            if s.regexp { s.wordMode = false; s.symbolMode = false; s.charFold = false }
            s.laxWhitespace = !s.regexp
            e.isearch = s
            researchFromCurrent(e)
            return .null
        }
        define("isearch-toggle-word", doc: "検索中（外なら開始）。語の検索を切り替える（M-s w）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            s.wordMode.toggle()
            if s.wordMode { s.regexp = false; s.symbolMode = false; s.charFold = false }
            e.isearch = s
            researchFromCurrent(e)
            return .null
        }
        define("isearch-toggle-symbol", doc: "検索中（外なら開始）。記号の検索を切り替える（M-s _）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            s.symbolMode.toggle()
            if s.symbolMode { s.regexp = false; s.wordMode = false; s.charFold = false }
            e.isearch = s
            researchFromCurrent(e)
            return .null
        }
        define("isearch-toggle-char-fold", doc: "検索中（外なら開始）。文字の折り畳み（char-fold）を切り替える（M-s '）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            s.charFold.toggle()
            if s.charFold { s.regexp = false; s.wordMode = false; s.symbolMode = false }
            e.isearch = s
            researchFromCurrent(e)
            return .null
        }
        define("isearch-toggle-lax-whitespace", doc: "検索中（外なら開始）。空白のゆるい照合を切り替える（M-s SPC）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            s.laxWhitespace.toggle()
            e.isearch = s
            researchFromCurrent(e, suffix: s.laxWhitespace ? "[lax whitespace]" : "[strict whitespace]")
            return .null
        }
        define("isearch-toggle-invisible", doc: "検索中（外なら開始）。見えない文字の一致を切り替える（M-s i）",
               recordable: false) { e, _ in
            var s = e.ensureISearch()
            s.invisible.toggle()
            e.isearch = s
            e.message(s.invisible ? "[match also invisible text]" : "[match only visible text]")
            return .null
        }

        // 段 7: バッファ先頭・末尾から検索（M-s M-< / M-s M->）
        func isearchFromEdge(beginning: Bool, count: Int) throws {
            var s = try requireISearch()
            let fromStart = count < 0 ? !beginning : beginning
            let n = max(1, abs(count))
            s.lastOpWasLaxEnd = false
            s.lastWasYankKill = false
            let savedFwd = s.forward
            s.forward = fromStart
            var pos = fromStart ? 0 : currentBuffer.count
            var lastMatch: Range<Int>? = nil
            for i in 0..<n {
                let res = isearchFind(state: s, from: pos)
                guard let r = res.range else {
                    s.forward = savedFwd
                    s.failing = true
                    isearch = s
                    beepHandler?()
                    isearchEcho()
                    return
                }
                lastMatch = r
                if i + 1 < n {
                    if r.isEmpty {
                        pos = fromStart ? r.upperBound + 1 : r.lowerBound - 1
                    } else {
                        pos = fromStart ? r.upperBound : r.lowerBound
                    }
                }
            }
            s.forward = savedFwd
            if let r = lastMatch {
                s.match = r
                s.failing = false
                point = savedFwd ? r.upperBound : r.lowerBound
            }
            isearch = s
            isearchEcho()
        }
        define("isearch-beginning-of-buffer", doc: "検索中だけ。先頭から count 個目の一致へ（M-s M-<）",
               params: [count], recordable: false) { e, a in
            try e.isearchFromEdge(beginning: true, count: a.count); return .null
        }
        define("isearch-end-of-buffer", doc: "検索中だけ。末尾から count 個目の一致へ（M-s M->）",
               params: [count], recordable: false) { e, a in
            try e.isearchFromEdge(beginning: false, count: a.count); return .null
        }

        // 段 7: 置換・occur・hi-lock へ移行
        func isearchToQueryReplace(_ e: Editor, forceRegexp: Bool, delimited: Bool, backward: Bool) throws {
            let s = try e.requireISearch()
            if e.currentBuffer.readOnly { throw EditorError("Buffer is read-only: \(e.currentBuffer.name)") }
            let useRe = forceRegexp || s.regexp || s.wordMode || s.symbolMode || s.charFold
                || (s.laxWhitespace && s.query.contains(where: { $0 == " " || $0 == "\t" }))
            let fromStr = useRe ? (e.isearchEffectiveRegexPattern(s, forRecording: false) ?? s.query) : s.query
            if let m = s.match { e.point = backward ? m.upperBound : m.lowerBound }
            e.isearchExit(recordResult: false)
            let prompt = "Query replace\(useRe ? " regexp" : "") \(fromStr) with: "
            e.readString(prompt, history: useRe ? "replace-regexp" : "replace") { to in
                e.startQueryReplaceInteractive(from: fromStr, to: to, regexp: useRe, delimited: delimited, backward: backward)
            }
        }
        define("isearch-query-replace", doc: "検索中だけ。検索語で query-replace を始める（M-%。C-u で語境目、M-- で後ろ向き）",
               params: [Param("delimited", .bool, "語の境目に挟まれた一致だけ（C-u M-%）", default: .bool(false)),
                        Param("backward", .bool, "後ろ向きに置換する（M-- M-%）", default: .bool(false))],
               recordable: false) { e, a in
            var delim = a["delimited"]?.boolValue ?? false
            var back = a["backward"]?.boolValue ?? false
            if e.calledInteractively, let raw = e.lastConsumedPrefixState {
                if raw.digits.hasPrefix("-") { back = true }
                else { delim = true }
            }
            try isearchToQueryReplace(e, forceRegexp: false, delimited: delim, backward: back)
            return .null
        }
        define("isearch-query-replace-regexp", doc: "検索中だけ。検索語で query-replace-regexp を始める（C-M-%）",
               params: [Param("delimited", .bool, "語の境目に挟まれた一致だけ", default: .bool(false)),
                        Param("backward", .bool, "後ろ向きに置換する", default: .bool(false))],
               recordable: false) { e, a in
            var delim = a["delimited"]?.boolValue ?? false
            var back = a["backward"]?.boolValue ?? false
            if e.calledInteractively, let raw = e.lastConsumedPrefixState {
                if raw.digits.hasPrefix("-") { back = true }
                else { delim = true }
            }
            try isearchToQueryReplace(e, forceRegexp: true, delimited: delim, backward: back)
            return .null
        }
        define("isearch-occur", doc: "検索中だけ。検索語で occur を開く（M-s o）", recordable: false) { e, _ in
            let s = try e.requireISearch()
            let pat = e.isearchEffectiveRegexPattern(s, forRecording: false) ?? NSRegularExpression.escapedPattern(for: s.query)
            e.isearchExit(recordResult: false)
            _ = try e.runOccur(pattern: pat, nlines: nil)
            return .null
        }
        define("isearch-highlight-regexp", doc: "検索中だけ。検索語を highlight-regexp で強調する（M-s h r）",
               recordable: false) { e, _ in
            let s = try e.requireISearch()
            let pat = e.isearchEffectiveRegexPattern(s, forRecording: false) ?? NSRegularExpression.escapedPattern(for: s.query)
            e.isearchExit(recordResult: false)
            if e.calledInteractively {
                let faces = CompletionTable(candidates: { _ in Faces.table.keys.sorted() }, spaceCompletes: true, requireMatch: false)
                    .with { $0.history = "face" }
                e.readString("Highlight regexp \(pat) with face (default hi-yellow): ", completion: faces) { face in
                    _ = try? e.addHiLock(pattern: pat, face: face.isEmpty ? nil : face, wholeLine: false)
                }
            } else {
                _ = try e.addHiLock(pattern: pat, face: nil, wholeLine: false)
            }
            return .null
        }
        define("isearch-highlight-lines-matching-regexp", doc: "検索中だけ。検索語に合う行を強調する（M-s h l）",
               recordable: false) { e, _ in
            let s = try e.requireISearch()
            let pat = e.isearchEffectiveRegexPattern(s, forRecording: false) ?? NSRegularExpression.escapedPattern(for: s.query)
            e.isearchExit(recordResult: false)
            if e.calledInteractively {
                let faces = CompletionTable(candidates: { _ in Faces.table.keys.sorted() }, spaceCompletes: true, requireMatch: false)
                    .with { $0.history = "face" }
                e.readString("Highlight lines matching \(pat) with face (default hi-yellow): ", completion: faces) { face in
                    _ = try? e.addHiLock(pattern: pat, face: face.isEmpty ? nil : face, wholeLine: true)
                }
            } else {
                _ = try e.addHiLock(pattern: pat, face: nil, wholeLine: true)
            }
            return .null
        }

        // 段 7: ヘルプ（検索外でも呼べる）
        define("isearch-help-for-help", doc: "isearch のヘルプ画面を出して次の 1 打を読む（C-h C-h・C-h ?）",
               recordable: false) { e, _ in
            let text = """
            Isearch Help:
              b   isearch-describe-bindings（キー一覧）
              k   isearch-describe-key（キーの説明）
              m   isearch-describe-mode（モードの説明）
              q   help-quit（ヘルプを閉じる）
            """
            e.showHelp(text)
            if e.topKeyState(named: "isearch-help") == nil {
                let km = e.namedKeymaps["isearch-help"] ?? Keymap()
                e.pushKeyState(KeyState(name: "isearch-help", keymap: km, unbound: .call("isearch-help-for-help")))
            } else {
                e.beepHandler?()
            }
            return .null
        }
        define("isearch-describe-bindings", doc: "isearch のキー割り当て一覧を *Help* に出す（C-h b）",
               recordable: false) { e, _ in
            _ = e.popKeyState(named: "isearch-help")
            let km = e.namedKeymaps["isearch"] ?? Keymap()
            var rows = ["  \("SPC .. ~".padding(toLength: 16, withPad: " ", startingAt: 0)) isearch-printing-char"]
            rows += km.flatten().map { "  \($0.0.padding(toLength: 16, withPad: " ", startingAt: 0)) \($0.1)" }
            e.showHelp("Isearch Mode Bindings:\n\n" + rows.joined(separator: "\n") + "\n")
            return .null
        }
        define("isearch-describe-key", doc: "次の 1 打を isearch のキーマップで引いて *Help* に出す（C-h k）",
               recordable: false) { e, _ in
            _ = e.popKeyState(named: "isearch-help")
            e.readKeySequence("Describe isearch key: ") { k, c in
                guard let c else { e.message("\(k) is undefined"); return }
                if let t = try? e.describeCommandText(c) { e.showHelp(t) }
                e.message("\(k) runs the command \(c)")
            }
            return .null
        }
        define("isearch-describe-mode", doc: "isearch-forward の説明を *Help* に出す（C-h m）",
               recordable: false) { e, _ in
            _ = e.popKeyState(named: "isearch-help")
            if let t = try? e.describeCommandText("isearch-forward") { e.showHelp(t) }
            return .null
        }

        // 段 7: 入力法（C-\ / C-^）
        define("isearch-toggle-input-method", doc: "検索中だけ。入力法を切り替えて検索を続ける（C-\\）",
               recordable: false) { e, _ in
            _ = try e.requireISearch()
            try e.toggleInputMethod(method: nil)
            return .null
        }
        define("isearch-toggle-specified-input-method", doc: "検索中だけ。入力法の名前を選んで切り替えて検索を続ける（C-^）",
               recordable: false) { e, _ in
            let saved = try e.requireISearch()
            let list = e.inputMethodList?() ?? []
            if list.isEmpty { throw EditorError("No input method is available") }
            _ = e.popKeyState(named: "isearch")
            e.isearch = nil
            let tbl = CompletionTable(candidates: { _ in list }, spaceCompletes: false, requireMatch: true)
            e.readString("Input method: ", completion: tbl) { [weak e] chosen in
                guard let e else { return }
                _ = try? e.toggleInputMethod(method: chosen)
                e.isearch = saved
                e.pushISearchKeyState()
                e.isearchEcho()
            }
            return .null
        }
    }
}
