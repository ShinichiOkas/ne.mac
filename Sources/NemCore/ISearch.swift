import Foundation

public struct ISearchState {
    public var forward: Bool
    public var query: String
    public var origin: Int
    public var match: Range<Int>?
    public var failing: Bool
    /// C-s / C-r で次の一致へ進んだ回数（記録では search-forward の count になる）
    public var steps = 0
    /// 正規表現で探す（C-M-s / C-M-r。書き方は ICU）
    public var regexp = false
    /// 正規表現が書きかけ（読めない）
    public var incomplete = false
}

extension Editor {
    func isearchStart(forward: Bool, regexp: Bool = false) {
        isearch = ISearchState(forward: forward, query: "", origin: point, match: nil, failing: false, regexp: regexp)
        isearchEcho()
    }

    func isearchEcho() {
        guard let s = isearch else { return }
        message("\(s.failing ? "Failing " : "")\(s.regexp ? "Regexp " : "")I-search\(s.forward ? "" : " backward"): \(s.query)\(s.incomplete ? " [incomplete input]" : "")")
    }

    /// 書記素の並びで query を探す（小文字だけの query は大小を区別しない）
    static func find(_ q: [Character], in chars: [Character], from: Int, forward: Bool) -> Range<Int>? {
        guard !q.isEmpty, q.count <= chars.count else { return nil }
        let fold = !q.contains { $0.isUppercase }
        func eq(_ a: Character, _ b: Character) -> Bool {
            fold ? a.lowercased() == b.lowercased() : a == b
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

    func isearchSearch(from: Int) {
        guard var s = isearch else { return }
        if s.query.isEmpty {
            s.match = nil; s.failing = false; isearch = s
            point = s.origin
            isearchEcho(); return
        }
        s.incomplete = false
        var found: Range<Int>?
        if s.regexp {
            if let re = try? Editor.compileRegex(s.query) {
                let t = RegexText(currentBuffer.chars)
                found = Editor.findRegex(re, in: t, from: from, forward: s.forward).map { t.range($0.range) }
            } else {
                s.incomplete = true
                isearch = s; isearchEcho(); return
            }
        } else {
            found = Editor.find(Array(s.query), in: currentBuffer.chars, from: from, forward: s.forward)
        }
        if let r = found {
            s.match = r
            s.failing = false
            point = s.forward ? r.upperBound : r.lowerBound
        } else {
            s.failing = true
            beepHandler?()
        }
        isearch = s
        isearchEcho()
    }

    func isearchAppend(_ text: String) {
        guard var s = isearch else { return }
        s.query += text
        isearch = s
        // 今の一致の頭から探し直す（文字を足すと一致が伸びる）
        let from = s.match.map { s.forward ? $0.lowerBound : $0.upperBound + text.count } ?? s.origin
        isearchSearch(from: from)
    }

    func isearchExit() {
        // 記録の口へは、対話の途中経過ではなく結果を search-forward / search-backward として流す（AD-2）
        if let s = isearch, !s.query.isEmpty, s.match != nil, !s.failing {
            var args: [String: Value] = ["string": .string(s.query)]
            if s.steps > 0 { args["count"] = .int(s.steps + 1) }
            if s.regexp { args["regexp"] = args.removeValue(forKey: "string") }
            emit(Invocation(s.regexp ? (s.forward ? "re-search-forward" : "re-search-backward")
                                     : (s.forward ? "search-forward" : "search-backward"), args))
        }
        if let s = isearch, s.origin != point {
            currentBuffer.mark = currentBuffer.makeMarker(s.origin)
            message("Mark saved where search started")
        } else {
            message("")
        }
        if let s = isearch, !s.query.isEmpty { if s.regexp { lastRegexpSearch = s.query } else { lastSearch = s.query } }
        isearch = nil
    }

    /// 検索中のキー。処理したら true、検索を抜けて通常処理に回すなら false
    func isearchHandle(_ key: String) -> Bool {
        guard var s = isearch else { return false }
        switch key {
        case "C-s", "C-r", "C-M-s", "C-M-r":
            let fwd = key == "C-s" || key == "C-M-s"
            if s.query.isEmpty { s.query = s.regexp ? lastRegexpSearch : lastSearch }
            let dirChanged = fwd != s.forward
            s.forward = fwd
            if s.match != nil && !dirChanged { s.steps += 1 }
            isearch = s
            if dirChanged, let m = s.match {
                isearchSearch(from: fwd ? m.lowerBound : m.upperBound)
            } else if let m = s.match {
                isearchSearch(from: fwd ? m.lowerBound + 1 : m.upperBound - 1)
            } else if s.failing {
                // 端で失敗した後はもう一周（wrap）
                isearchSearch(from: fwd ? 0 : currentBuffer.count)
            } else {
                isearchSearch(from: point)
            }
            return true
        case "DEL":
            if !s.query.isEmpty { s.query.removeLast() }
            s.match = nil
            s.steps = 0
            isearch = s
            isearchSearch(from: s.origin)
            return true
        case "C-g":
            if s.failing && !s.query.isEmpty {
                // Emacs と同じく、失敗部分だけを捨てる
                while isearch?.failing == true, let q = isearch?.query, !q.isEmpty {
                    var t = isearch!
                    t.query.removeLast()
                    t.match = nil
                    isearch = t
                    isearchSearch(from: t.origin)
                }
                return true
            }
            point = s.origin
            isearch = nil
            message("Quit")
            return true
        case "RET":
            isearchExit()
            return true
        default:
            if key.count == 1 { isearchAppend(key); return true }
            isearchExit()
            return false
        }
    }
}
