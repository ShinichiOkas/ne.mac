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

    /// from から前（後ろ）へ探す。
    /// 後ろへ探すときは、一致の終わりが end（= min(from, lim.upperBound)）以下のうち、頭が最も後ろのものを採る（Emacs の search_buffer_re）。
    /// 探す頭は書記素の境目だけ（features §12・handoff #7）。
    static func findRegex(_ re: NSRegularExpression, in t: RegexText, from: Int, forward: Bool,
                          limit: Range<Int>? = nil) -> NSTextCheckingResult? {
        let lim = limit ?? 0..<(t.u16.count - 1)
        if forward {
            let start = max(from, lim.lowerBound)
            guard start <= lim.upperBound else { return nil }
            return re.firstMatch(in: t.string, options: [.withTransparentBounds, .withoutAnchoringBounds],
                                 range: t.nsRange(start..<lim.upperBound))
        }
        let end = min(from, lim.upperBound)
        guard end >= lim.lowerBound else { return nil }
        let endU16 = t.u16[end]
        // 頭を書記素の境目ごとに end から lim.lowerBound へ戻しながら anchored で試す。
        // 最初に見つかったものが定義上「終わり <= end のうち頭が最も後ろのもの」。
        // 遠くまで探す場合（4096 文字超）は前方走査にフォールバックし、書記素の境目の頭だけ採る。
        let probeLimit = max(lim.lowerBound, end - 4096)
        var pos = end
        while pos >= probeLimit {
            let startU16 = t.u16[pos]
            let r = NSRange(location: startU16, length: endU16 - startU16)
            if let m = re.firstMatch(in: t.string, options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds], range: r) {
                return m
            }
            if pos == probeLimit { break }
            pos -= 1
        }
        if probeLimit == lim.lowerBound { return nil }
        // 遠い一致のフォールバック: lim.lowerBound ..< end の範囲で頭を書記素境目で順に探す
        let graphemeStarts = Set(t.u16[lim.lowerBound...probeLimit])
        var best: NSTextCheckingResult?
        var scanPos = lim.lowerBound
        while scanPos <= probeLimit {
            let startU16 = t.u16[scanPos]
            let r = NSRange(location: startU16, length: endU16 - startU16)
            guard let m = re.firstMatch(in: t.string, options: [.withTransparentBounds, .withoutAnchoringBounds], range: r) else {
                break
            }
            let mStart = t.charIndex(m.range.location)
            if mStart > probeLimit { break }
            if graphemeStarts.contains(m.range.location) {
                best = m
                scanPos = mStart + 1
            } else {
                scanPos = mStart
            }
        }
        return best
    }

    /// re-search-forward / backward の本体。移った位置を返す
    /// count が負なら逆向き、0 なら動かない。空の一致は飛ばさず採る（features §12・#100）。
    /// マークは対話で呼ばれたときだけ置く（search-* と同じ規則）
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
            p = forward ? r.upperBound : r.lowerBound
        }
        if calledInteractively { currentBuffer.pushMark(point) }
        point = min(p, currentBuffer.count)
        return point
    }
}
