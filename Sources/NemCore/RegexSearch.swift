import Foundation

/// バッファを正規表現（ICU・今の書き方）で探す。位置は文字（Character）の番号で受け渡す
struct RegexText {
    let string: String
    /// 文字の番号 → UTF-16 の位置（末尾に全体の長さ）
    let u16: [Int]

    init(_ chars: [Character]) {
        string = String(chars)
        var a = [Int](); a.reserveCapacity(chars.count + 1)
        var o = 0
        for c in chars { a.append(o); o += c.utf16.count }
        a.append(o)
        u16 = a
    }

    /// UTF-16 の位置 → 文字の番号（文字の途中なら次の文字）
    func charIndex(_ off: Int) -> Int {
        var lo = 0, hi = u16.count - 1
        while lo < hi { let m = (lo + hi) / 2; if u16[m] < off { lo = m + 1 } else { hi = m } }
        return lo
    }

    func range(_ r: NSRange) -> Range<Int> { charIndex(r.location)..<charIndex(r.location + r.length) }
    func nsRange(_ r: Range<Int>) -> NSRange { NSRange(location: u16[r.lowerBound], length: u16[r.upperBound] - u16[r.lowerBound]) }
}

extension Editor {
    /// 正規表現の中に大文字があるか。エスケープの文字（\S・\W・\p{Lu}・\x{1F600}・\uFFFF など）は数えない
    /// （Emacs の search-upper-case と同じ考え。2026-11-29 に直した）。\Q…\E の中は字面なので数える
    public static func regexHasUppercase(_ pattern: String) -> Bool {
        let c = Array(pattern)
        var i = 0
        var quoted = false
        func isHex(_ ch: Character) -> Bool { ch.isHexDigit }
        while i < c.count {
            let ch = c[i]
            if quoted {
                if ch == "\\", i + 1 < c.count, c[i + 1] == "E" { quoted = false; i += 2; continue }
                if ch.isUppercase { return true }
                i += 1; continue
            }
            guard ch == "\\", i + 1 < c.count else {
                if ch.isUppercase { return true }
                i += 1; continue
            }
            let e = c[i + 1]
            i += 2
            switch e {
            case "Q": quoted = true
            case "p", "P", "N", "x":
                if i < c.count, c[i] == "{" {   // \p{Lu}・\N{NAME}・\x{hhhh}
                    while i < c.count && c[i] != "}" { i += 1 }
                    i += 1
                } else if e == "x" {           // \xhh
                    var k = 0; while k < 2 && i < c.count && isHex(c[i]) { i += 1; k += 1 }
                } else if e == "p" || e == "P" { // \pL（1 文字の名前）
                    if i < c.count { i += 1 }
                }
            case "u": var k = 0; while k < 4 && i < c.count && isHex(c[i]) { i += 1; k += 1 }
            case "U": var k = 0; while k < 8 && i < c.count && isHex(c[i]) { i += 1; k += 1 }
            case "c": if i < c.count { i += 1 }   // \cX（制御文字）
            default: break
            }
        }
        return false
    }

    /// 正規表現を作る（大文字が無ければ大小を区別しない。isearch と同じ。エスケープの文字は数えない）
    static func compileRegex(_ pattern: String) throws -> NSRegularExpression {
        let fold = !regexHasUppercase(pattern)
        do { return try NSRegularExpression(pattern: pattern, options: fold ? [.anchorsMatchLines, .caseInsensitive] : [.anchorsMatchLines]) }
        catch { throw EditorError("正規表現が読めません: \(pattern)") }
    }

    /// from から前（後ろ）へ探す。後ろへ探すときは、頭が from より前にある一致のうち最も後ろのもの
    static func findRegex(_ re: NSRegularExpression, in t: RegexText, from: Int, forward: Bool,
                          limit: Range<Int>? = nil) -> NSTextCheckingResult? {
        let lim = limit ?? 0..<(t.u16.count - 1)
        if forward {
            let start = max(from, lim.lowerBound)
            guard start <= lim.upperBound else { return nil }
            return re.firstMatch(in: t.string, options: [.withTransparentBounds],
                                 range: t.nsRange(start..<lim.upperBound))
        }
        var best: NSTextCheckingResult?
        let end = min(from, lim.upperBound)
        guard end >= lim.lowerBound else { return nil }
        re.enumerateMatches(in: t.string, options: [.withTransparentBounds], range: t.nsRange(lim.lowerBound..<lim.upperBound)) { m, _, stop in
            guard let m else { return }
            if t.charIndex(m.range.location) < end { best = m } else { stop.pointee = true }
        }
        return best
    }

    /// re-search-forward / backward の本体。移った位置を返す
    /// count が負なら逆向き、0 なら動かない。マークは対話で呼ばれたときだけ置く（search-* と同じ規則。2026-11-29 に直した）
    func reSearch(_ pattern: String, forward fwd: Bool, count: Int) throws -> Int {
        let re = try Editor.compileRegex(pattern)
        if count == 0 { return point }
        let forward = count < 0 ? !fwd : fwd
        let t = RegexText(currentBuffer.chars)
        var p = point
        for _ in 0..<abs(count) {
            guard let m = Editor.findRegex(re, in: t, from: p, forward: forward) else {
                throw EditorError("Search failed: \"\(pattern)\"")
            }
            let r = t.range(m.range)
            // 空の一致で止まらないように 1 文字進める
            p = forward ? (r.isEmpty && r.upperBound == p ? r.upperBound + 1 : r.upperBound) : r.lowerBound
        }
        if calledInteractively { currentBuffer.mark = currentBuffer.makeMarker(point) }
        point = min(p, currentBuffer.count)
        return point
    }
}
