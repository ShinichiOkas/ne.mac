import Foundation

/// キーの割り当て。キーは Emacs の表記（"C-x", "M-<", "RET", "<up>" など）。
public final class Keymap {
    public enum Binding {
        case command(String)
        case prefix(Keymap)
    }

    public private(set) var table: [String: Binding] = [:]
    public private(set) var whenTable: [String: String] = [:]
    public private(set) var sourceTable: [String: String] = [:]
    /// 値が null で宣言されたキー（下位のキーマップへ譲る印。terminal-char の C-x・M-x など）
    public private(set) var passThroughKeys: Set<String> = []
    public var parent: Keymap?
    public init() {}

    /// 下位へ譲る印（null）を付ける
    public func bindPassThrough(_ sequence: String) {
        let keys = Keymap.parse(sequence).map(Keymap.normalize)
        guard let first = keys.first else { return }
        if keys.count == 1 {
            passThroughKeys.insert(first)
            table[first] = nil
            whenTable[first] = nil
            sourceTable[first] = nil
        }
    }

    /// "C-x C-f" のような列に名前を割り当てる
    public func bind(_ sequence: String, _ command: String, when: String? = nil, source: String? = nil) {
        // 入力の側と同じ書き方にそろえる（"M-C-s" も "C-M-s" として効く。2026-11-29 に直した）
        let keys = Keymap.parse(sequence).map(Keymap.normalize)
        guard !keys.isEmpty else { return }
        var map = self
        for k in keys.dropLast() {
            if case .prefix(let sub)? = map.table[k] {
                map = sub
            } else {
                let sub = Keymap()
                map.table[k] = .prefix(sub)
                map.whenTable[k] = nil
                map.sourceTable[k] = nil
                map = sub
            }
        }
        let last = keys.last!
        map.table[last] = .command(command)
        map.whenTable[last] = when
        map.sourceTable[last] = source
    }

    public func lookup(_ key: String) -> Binding? { table[key] }

    /// 列を引く（途中が prefix なら prefix を返す）。when が偽なら無視し、無ければ parent へ続く
    public func lookup(sequence keys: [String], predicate: ((String) -> Bool)? = nil) -> Binding? {
        if let b = lookupOwn(sequence: keys, predicate: predicate) { return b }
        if let p = parent { return p.lookup(sequence: keys, predicate: predicate) }
        return nil
    }

    private func lookupOwn(sequence keys: [String], predicate: ((String) -> Bool)?) -> Binding? {
        var map = self
        for (i, k) in keys.enumerated() {
            guard let b = map.table[k] else { return nil }
            if i == keys.count - 1 {
                if case .command = b, let w = map.whenTable[k], let pred = predicate, !pred(w) {
                    return nil
                }
                return b
            }
            guard case .prefix(let sub) = b else { return nil }
            map = sub
        }
        return nil
    }

    /// 定義元を引く（describe-key 用）
    public func lookupSource(sequence keys: [String], predicate: ((String) -> Bool)? = nil) -> String? {
        var map = self
        for (i, k) in keys.enumerated() {
            guard let b = map.table[k] else { return parent?.lookupSource(sequence: keys, predicate: predicate) }
            if i == keys.count - 1 {
                if case .command = b, let w = map.whenTable[k], let pred = predicate, !pred(w) {
                    return parent?.lookupSource(sequence: keys, predicate: predicate)
                }
                return map.sourceTable[k]
            }
            guard case .prefix(let sub) = b else { return parent?.lookupSource(sequence: keys, predicate: predicate) }
            map = sub
        }
        return nil
    }

    /// すべての割り当てを (key, command, when) の組に展開する（登録簿出力用）
    public func flattenEntries(prefix: String = "") -> [(key: String, command: String, when: String?)] {
        table.keys.sorted().flatMap { k -> [(key: String, command: String, when: String?)] in
            let full = prefix.isEmpty ? k : "\(prefix) \(k)"
            switch table[k]! {
            case .command(let c): return [(full, c, whenTable[k])]
            case .prefix(let sub): return sub.flattenEntries(prefix: full)
            }
        }
    }

    /// command に割り当てられた最初の列（表示用）
    public func whereIs(_ command: String) -> String? {
        for (k, b) in table.sorted(by: { $0.key < $1.key }) {
            switch b {
            case .command(let c) where c == command: return k
            case .prefix(let sub):
                if let rest = sub.whereIs(command) { return "\(k) \(rest)" }
            default: break
            }
        }
        return nil
    }

    /// command に割り当てられたすべての列（名前の順。where-is が実際に効くかを検めるのに使う）
    public func allKeys(for command: String) -> [String] {
        var out: [String] = []
        for (k, b) in table.sorted(by: { $0.key < $1.key }) {
            switch b {
            case .command(let c) where c == command: out.append(k)
            case .prefix(let sub): out += sub.allKeys(for: command).map { "\(k) \($0)" }
            default: break
            }
        }
        return out
    }

    /// キーの名前の修飾を決まった順（C- M- S- s-）にそろえる（"M-C-s" → "C-M-s"）。重なった修飾は 1 つにする
    public static func normalize(_ key: String) -> String {
        var mods = Set<Character>()
        var rest = Substring(key)
        while rest.count > 2, let c = rest.first, "CMSs".contains(c), rest.dropFirst().first == "-" {
            mods.insert(c)
            rest = rest.dropFirst(2)
        }
        if mods.isEmpty { return key }
        return "CMSs".filter { mods.contains($0) }.map { "\($0)-" }.joined() + rest
    }

    /// 中断キー（C-g）か（AD-1: 鍵の層の判定関数）
    public static func isQuitKey(_ key: String) -> Bool { normalize(key) == "C-g" }

    /// ESC キーか
    public static func isEscKey(_ key: String) -> Bool { key == "ESC" }

    /// RET / C-m キーか
    public static func isReturnKey(_ key: String) -> Bool { key == "RET" || key == "C-m" }

    /// SPC / S-SPC キーか
    public static func isSpaceKey(_ key: String) -> Bool { key == "SPC" || key == "S-SPC" }

    /// 普通の印字文字または空白キーから挿入文字列を返す（該当しなければ nil）
    public static func insertedText(for key: String) -> String? {
        if key == "SPC" || key == "S-SPC" { return " " }
        return key.count == 1 ? key : nil
    }

    /// isearch-printing-char がキー名から得る文字（C-j・TAB・C-i・SPC・S-SPC・1 文字）
    public static func isearchText(for key: String) -> String {
        switch key {
        case "C-j": return "\n"
        case "TAB", "C-i": return "\t"
        case "SPC", "S-SPC": return " "
        default: return key.count == 1 ? key : ""
        }
    }

    /// isearch-quote-char（C-q）が 8 進以外の 1 打から得る文字
    public static func quotedChar(for key: String) -> String {
        switch key {
        case "C-j": return "\n"
        case "TAB", "C-i": return "\t"
        case "RET", "C-m": return "\r"
        case "SPC", "S-SPC": return " "
        default:
            if key.hasPrefix("C-"), key.count == 3, let a = key.last?.asciiValue {
                let lower = (a >= 65 && a <= 90) ? a - 64 : (a >= 97 && a <= 122 ? a - 96 : a & 0x1F)
                return UnicodeScalar(UInt32(lower)).map { String($0) } ?? ""
            }
            return key.count == 1 ? key : ""
        }
    }

    /// ESC 前置きの後ろに来たキーへ Meta を畳み込む
    public static func applyMetaPrefix(to key: String) -> String {
        if key == "ESC" { return "M-ESC" }
        if key.hasPrefix("M-") || key.hasPrefix("C-M-") { return key }
        return key.hasPrefix("C-") ? "C-M-" + key.dropFirst(2) : "M-" + key
    }

    /// terminal-char キーマップ未読時のフォールバック透過キー集合
    public static let defaultTerminalPassThroughKeys: Set<String> = ["C-x", "M-x", "C-c"]

    public static func parse(_ s: String) -> [String] {
        s.split(separator: " ").map(String.init)
    }

    private static let namedBaseKeys: Set<String> = ["RET", "TAB", "DEL", "ESC", "SPC"]

    /// 単一のキー名として有効か（修飾 C-/M-/S-/s- の後ろが 1 文字、namedBaseKeys、または <...>）
    public static func isSingleKeyName(_ word: String) -> Bool {
        var rest = Substring(word)
        while rest.count > 2, let c = rest.first, "CMSs".contains(c), rest.dropFirst().first == "-" {
            rest = rest.dropFirst(2)
        }
        guard !rest.isEmpty else { return false }
        let base = String(rest)
        if base.count == 1 { return true }
        if namedBaseKeys.contains(base) { return true }
        if base.hasPrefix("<") && base.hasSuffix(">") && base.count > 2 { return true }
        return false
    }

    /// 入力として流すキー列を kbd 書式で読む（keys.md §1.1）。
    /// 不正な修飾つきの語があれば何も返さず EditorError を投げる。
    public static func parseKbd(_ s: String) throws -> [String] {
        var out: [String] = []
        for raw in s.split(separator: " ") {
            let word = String(raw)
            if isSingleKeyName(word) {
                out.append(word)
                continue
            }
            // M- と数字（先頭任意の -）だけの語（M-10, M--1 など）
            if word.hasPrefix("M-") && word.count >= 4 {
                let tail = String(word.dropFirst(2))
                let digitsPart = tail.hasPrefix("-") ? String(tail.dropFirst()) : tail
                if !digitsPart.isEmpty && digitsPart.allSatisfy({ $0 >= "0" && $0 <= "9" }) {
                    for ch in tail { out.append("M-\(ch)") }
                    continue
                }
            }
            // 修飾があるか確認（C-/M-/S-/s- で始まる）
            let hasMod: Bool = {
                guard word.count >= 2, let c = word.first, "CMSs".contains(c), word.dropFirst().first == "-" else { return false }
                return true
            }()
            if hasMod {
                throw EditorError("未知のキー名: \(word)（修飾つきの語は 1 キーでなければならない）")
            }
            // 修飾なしの複数文字語は 1 字ずつ打つ
            for ch in word { out.append(String(ch)) }
        }
        return out
    }
}
