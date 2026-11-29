import Foundation

/// キーの割り当て。キーは Emacs の表記（"C-x", "M-<", "RET", "<up>" など）。
public final class Keymap {
    public enum Binding {
        case command(String)
        case prefix(Keymap)
    }

    public private(set) var table: [String: Binding] = [:]
    public init() {}

    /// "C-x C-f" のような列に名前を割り当てる
    public func bind(_ sequence: String, _ command: String) {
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
                map = sub
            }
        }
        map.table[keys.last!] = .command(command)
    }

    public func lookup(_ key: String) -> Binding? { table[key] }

    /// 列を引く（途中が prefix なら prefix を返す）
    public func lookup(sequence keys: [String]) -> Binding? {
        var map = self
        for (i, k) in keys.enumerated() {
            guard let b = map.table[k] else { return nil }
            if i == keys.count - 1 { return b }
            guard case .prefix(let sub) = b else { return nil }
            map = sub
        }
        return nil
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

    public static func parse(_ s: String) -> [String] {
        s.split(separator: " ").map(String.init)
    }
}
