import Foundation

// Emacs の char-fold-to-regexp（lisp/char-fold.el）に相当する文字の折り畳み（ad1-commands §6.7・handoff #10）。
// Unicode の NFD/NFKD 分解から表を 1 回構築し、多字の合字（ﬁ ⇄ fi・ﬃ ⇄ ffi・Ǆ ⇄ DZ/DŽ・½ ⇄ 1⁄2 など）と
// 字の続きの折り畳み（naive → naïve）と末尾の部分一致（laxEnd）を正規表現へ変換する。

enum CharFold {
    private final class TrieNode {
        var children: [Character: TrieNode] = [:]
        var equivalents: Set<String> = []
    }

    private struct Table {
        /// 単一文字 → 一致させたい文字/文字列の集合（自身を除く）
        var single: [Character: Set<String>] = [:]
        /// 2 文字以上の列 → 合字などの集合（Trie）
        let multiRoot = TrieNode()
        /// Trie のノード配下にある全合字（laxEnd の部分一致用）
        func allUnder(_ node: TrieNode) -> Set<String> {
            var out = node.equivalents
            for child in node.children.values { out.formUnion(allUnder(child)) }
            return out
        }
        func insertMulti(_ seq: [Character], equiv: String) {
            var cur = multiRoot
            for c in seq {
                if let next = cur.children[c] { cur = next }
                else { let n = TrieNode(); cur.children[c] = n; cur = n }
            }
            cur.equivalents.insert(equiv)
        }
    }

    private static let table: Table = buildTable()

    private static func isCombining(_ s: UnicodeScalar) -> Bool {
        let cat = s.properties.generalCategory
        return cat == .nonspacingMark || cat == .spacingMark || cat == .enclosingMark
    }

    private static func stripCombining(_ str: String) -> String {
        String(String.UnicodeScalarView(str.unicodeScalars.filter { !isCombining($0) }))
    }

    private static func buildTable() -> Table {
        var t = Table()
        // char-fold-exclude: и (0438) に й (0439) を一致させない
        let excluded: Set<UInt32> = [0x0439, 0x0419]

        func sameScalars(_ a: String, _ b: String) -> Bool {
            a.unicodeScalars.elementsEqual(b.unicodeScalars)
        }

        func addMapping(from key: String, to target: String) {
            guard !key.isEmpty, !sameScalars(key, target) else { return }
            let chars = Array(key)
            if chars.count == 1 {
                t.single[chars[0], default: []].insert(target)
            } else {
                t.insertMulti(chars, equiv: target)
            }
        }

        // BMP（ハングル音節・サロゲート・CJK統合漢字・私用領域は除く）を走査して正準/互換分解から構築
        let ranges: [ClosedRange<UInt32>] = [
            0x00A0...0x2FFF,
            0xFB00...0xFFEF,
        ]
        for range in ranges {
            for cp in range {
                if excluded.contains(cp) { continue }
                guard let scalar = UnicodeScalar(cp) else { continue }
                let s = String(scalar)
                let nfd = s.decomposedStringWithCanonicalMapping
                let nfkd = s.decomposedStringWithCompatibilityMapping
                if !sameScalars(nfd, s) {
                    let base = stripCombining(nfd)
                    if !base.isEmpty && !sameScalars(base, s) {
                        addMapping(from: base, to: s)
                        // 正準分解は双方向（元の字と分解列）
                        addMapping(from: s, to: nfd)
                    }
                }
                if !sameScalars(nfkd, s) {
                    let base = stripCombining(nfkd)
                    if !base.isEmpty && !sameScalars(base, s) {
                        addMapping(from: base, to: s)
                        let lower = base.lowercased()
                        if !sameScalars(lower, base) { addMapping(from: lower, to: s) }
                    }
                    // 元の NFKD（結合記号付き、例 Ǆ → DZ\u{030C} = DŽ の合成形）からもマップ
                    let nfcFromNfkd = nfkd.precomposedStringWithCanonicalMapping
                    if !nfcFromNfkd.isEmpty && !sameScalars(nfcFromNfkd, s) && !sameScalars(nfcFromNfkd, base) {
                        addMapping(from: nfcFromNfkd, to: s)
                        let lowerNfc = nfcFromNfkd.lowercased()
                        if !sameScalars(lowerNfc, nfcFromNfkd) { addMapping(from: lowerNfc, to: s) }
                    }
                }
            }
        }

        // char-fold-include の既定追加
        let extras: [(String, [String])] = [
            ("'", ["‘", "’", "ʼ", "′", "＇"]),
            ("\"", ["“", "”", "″", "＂"]),
            ("`", ["‘", "‛"]),
            ("ss", ["ß"]),
            ("ß", ["ss"]),
            ("ae", ["æ"]),
            ("oe", ["œ"]),
            (" ", ["\u{00A0}", "\u{2000}", "\u{2001}", "\u{2002}", "\u{2003}", "\u{2004}", "\u{2005}", "\u{2006}", "\u{2007}", "\u{2008}", "\u{2009}", "\u{200A}", "\u{202F}", "\u{205F}", "\u{3000}"]),
        ]
        for (k, vs) in extras {
            for v in vs { addMapping(from: k, to: v) }
        }
        return t
    }

    private static func esc(_ s: String) -> String {
        NSRegularExpression.escapedPattern(for: s)
    }

    /// 1 文字の正規表現（自身 + single テーブルの等価文字/列）
    private static func singleRegex(_ ch: Character, foldCase: Bool) -> String {
        var alts: Set<String> = [String(ch)]
        if let eq = table.single[ch] { alts.formUnion(eq) }
        if foldCase {
            for lc in String(ch).lowercased() {
                if let eq = table.single[lc] { alts.formUnion(eq) }
            }
            for uc in String(ch).uppercased() {
                if let eq = table.single[uc] { alts.formUnion(eq) }
            }
        }
        if alts.count == 1 { return esc(String(ch)) }
        let sorted = alts.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            return a < b
        }
        return "(?:" + sorted.map(esc).joined(separator: "|") + ")"
    }

    /// query を char-fold の正規表現（ICU）に変換する。
    /// - laxEnd: 末尾の多字合字の部分一致を許す（文字入力・isearch-del-char・貼り付けの直後）
    /// - laxWhitespace: 空白の連なりを `[ \t]+` にする
    /// - foldCase: 大文字小文字を区別しないか
    public static func toRegexp(_ query: String, laxEnd: Bool, laxWhitespace: Bool, foldCase: Bool) -> String {
        let chars = Array(query)
        var memo: [Int: String] = [:]

        func convert(_ i: Int) -> String {
            if i >= chars.count { return "" }
            if let cached = memo[i] { return cached }

            // 空白の連なり
            if laxWhitespace && (chars[i] == " " || chars[i] == "\t") {
                var j = i
                while j < chars.count && (chars[j] == " " || chars[j] == "\t") { j += 1 }
                let res = "[ \\t]+" + convert(j)
                memo[i] = res
                return res
            }

            // Trie で i から始まる多字一致（長さ 2 以上）と末尾部分一致（laxEnd）を集める
            var multiHits: [(len: Int, equivs: Set<String>)] = []
            var partialEndEquivs: Set<String> = []

            func walkTrie(_ node: TrieNode, _ pos: Int) {
                if pos > i + 1 && !node.equivalents.isEmpty {
                    multiHits.append((pos - i, node.equivalents))
                }
                if pos == chars.count {
                    if laxEnd && pos > i {
                        // 残り全体 chars[i..<count] が長い合字の接頭辞になっているなら、その子孫の合字を部分一致に含める
                        for child in node.children.values {
                            partialEndEquivs.formUnion(table.allUnder(child))
                        }
                    }
                    return
                }
                let ch = chars[pos]
                var candidates: Set<Character> = [ch]
                if foldCase {
                    for c in String(ch).lowercased() { candidates.insert(c) }
                    for c in String(ch).uppercased() { candidates.insert(c) }
                }
                // 基底文字（例: Ž → Z）も試す
                let base = stripCombining(String(ch).decomposedStringWithCanonicalMapping)
                if base.count == 1, let bc = base.first {
                    candidates.insert(bc)
                    if foldCase {
                        for c in String(bc).lowercased() { candidates.insert(c) }
                        for c in String(bc).uppercased() { candidates.insert(c) }
                    }
                }
                for cand in candidates {
                    if let next = node.children[cand] {
                        walkTrie(next, pos + 1)
                    }
                }
            }
            walkTrie(table.multiRoot, i)

            // 同じ長さの multiHits をまとめる（長い長さから順に試す）
            var byLen: [Int: Set<String>] = [:]
            for h in multiHits { byLen[h.len, default: []].formUnion(h.equivs) }

            let tailFromNext = convert(i + 1)
            let singleAlt = singleRegex(chars[i], foldCase: foldCase) + tailFromNext

            if byLen.isEmpty && partialEndEquivs.isEmpty {
                memo[i] = singleAlt
                return singleAlt
            }

            var alts: [String] = []
            // まず長い多字一致（合字）＋ 続きの折り畳み
            for len in byLen.keys.sorted(by: >) {
                let eqs = byLen[len]!.sorted()
                let head = eqs.count == 1 ? esc(eqs[0]) : "(?:" + eqs.map(esc).joined(separator: "|") + ")"
                alts.append(head + convert(i + len))
            }
            // 字そのものの展開 ＋ 続きの折り畳み（handoff #10: 落とさない！）
            alts.append(singleAlt)
            // laxEnd の末尾部分一致（残り全体が合字の頭）
            if !partialEndEquivs.isEmpty {
                for eq in partialEndEquivs.sorted() { alts.append(esc(eq)) }
            }
            let res = alts.count == 1 ? alts[0] : "(?:" + alts.joined(separator: "|") + ")"
            memo[i] = res
            return res
        }

        return convert(0)
    }
}
