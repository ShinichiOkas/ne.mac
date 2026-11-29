import Foundation

// M-/（dabbrev-expand）: ポイントの前の語の頭に合う語を、近い順（前 → 後ろ → ほかのバッファ）に探して入れる。
// 続けて M-/ を押すと次の候補に入れ替える。

struct DabbrevState {
    /// 語の頭の位置と、打ってあった頭の文字列
    let start: Int
    let prefix: String
    /// 候補（近い順・重複なし）と、いま入れている候補の番号
    let candidates: [String]
    var index: Int
}

extension Editor {
    /// 語に使う文字（文字・数字・_。モードの規則に語の記号があれば足す）
    func dabbrevWordChar(_ c: Character, _ extra: Set<Character>) -> Bool {
        c.isLetter || c.isNumber || c == "_" || extra.contains(c)
    }

    /// バッファの語を、from を境に「前は近い順・後ろは近い順」に並べて返す
    func dabbrevWords(in b: Buffer, around from: Int, skip: Range<Int>?, extra: Set<Character>) -> (before: [String], after: [String]) {
        let c = b.chars
        var words: [(pos: Int, word: String)] = []
        var i = 0
        while i < c.count {
            if dabbrevWordChar(c[i], extra) {
                var j = i
                while j < c.count && dabbrevWordChar(c[j], extra) { j += 1 }
                if skip.map({ !(i..<j).overlaps($0) && i != $0.lowerBound }) ?? true { words.append((i, String(c[i..<j]))) }
                i = j
            } else { i += 1 }
        }
        let before = words.filter { $0.pos < from }.reversed().map(\.word)
        let after = words.filter { $0.pos >= from }.map(\.word)
        return (before, after)
    }

    func dabbrevExpand() throws {
        let b = currentBuffer
        // 続けて押したら次の候補へ
        if var s = dabbrev, lastCommand == "dabbrev-expand" {
            let cur = s.index >= 0 ? s.candidates[s.index] : s.prefix
            let curEnd = s.start + cur.count
            guard b.text(s.start..<min(curEnd, b.count)) == cur, point == curEnd else { dabbrev = nil; return try dabbrevExpand() }
            s.index += 1
            if s.index >= s.candidates.count {
                // 候補が尽きたら打ってあった頭に戻す
                b.delete(s.start..<curEnd); b.insert(s.prefix, at: s.start)
                point = s.start + s.prefix.count
                dabbrev = nil
                throw EditorError("No further dynamic expansion for ‘\(s.prefix)’ found")
            }
            let next = s.candidates[s.index]
            b.delete(s.start..<curEnd); b.insert(next, at: s.start)
            point = s.start + next.count
            dabbrev = s
            return
        }
        dabbrev = nil
        let extra = syntax(of: b)?.extraWordChars ?? []
        var start = point
        while start > 0, let ch = b.char(at: start - 1), dabbrevWordChar(ch, extra) { start -= 1 }
        let prefix = b.text(start..<point)
        guard !prefix.isEmpty else { throw EditorError("No dynamic expansion for “” found") }
        var seen: Set<String> = [prefix]
        var cands: [String] = []
        func take(_ ws: [String]) { for w in ws where w.hasPrefix(prefix) && !seen.contains(w) { seen.insert(w); cands.append(w) } }
        let here = dabbrevWords(in: b, around: start, skip: start..<point, extra: extra)
        take(here.before); take(here.after)
        for other in buffers.reversed() where other !== b && other.terminal == nil && !other.name.hasPrefix(" ") {
            take(dabbrevWords(in: other, around: 0, skip: nil, extra: extra).after)
        }
        guard let first = cands.first else { throw EditorError("No dynamic expansion for ‘\(prefix)’ found") }
        b.delete(start..<point); b.insert(first, at: start)
        point = start + first.count
        dabbrev = DabbrevState(start: start, prefix: prefix, candidates: cands, index: 0)
    }

    func registerDabbrev() {
        define("dabbrev-expand", doc: "ポイントの前の語を、バッファにある語で補う（M-/。続けて押すと次の候補。近い順: 前 → 後ろ → ほかのバッファ）") { e, _ in
            try e.dabbrevExpand(); return .null
        }
        globalMap.bind("M-/", "dabbrev-expand")
    }
}
