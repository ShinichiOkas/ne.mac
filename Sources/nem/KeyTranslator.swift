import AppKit

/// NSEvent を Emacs のキー表記に直す。修飾も特殊キーも無い普通の文字は nil（IME に渡す）。
enum KeyTranslator {
    static let special: [UInt16: String] = [
        36: "RET", 76: "RET", 48: "TAB", 51: "DEL", 117: "<deletechar>", 53: "ESC",
        123: "<left>", 124: "<right>", 125: "<down>", 126: "<up>",
        115: "<home>", 119: "<end>", 116: "<prior>", 121: "<next>", 114: "<help>",
        122: "<f1>", 120: "<f2>", 99: "<f3>", 118: "<f4>", 96: "<f5>", 97: "<f6>", 98: "<f7>", 100: "<f8>",
        101: "<f9>", 109: "<f10>", 103: "<f11>", 111: "<f12>",
    ]

    static func key(for e: NSEvent) -> String? {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if f.contains(.command) { return nil }
        let ctrl = f.contains(.control)
        // Option を Meta として使う（Emacs の作法）
        let meta = f.contains(.option)
        let prefix = (ctrl ? "C-" : "") + (meta ? "M-" : "")

        if let s = special[e.keyCode] {
            if s == "ESC" { return "ESC" }
            if s == "TAB" && f.contains(.shift) && !ctrl && !meta { return "<backtab>" }
            // Shift+Enter（Coding agent の入力欄で改行を入れる）
            if s == "RET" && f.contains(.shift) && !ctrl && !meta { return "S-RET" }
            return prefix + s
        }
        guard ctrl || meta else { return nil }
        guard var c = e.charactersIgnoringModifiers, !c.isEmpty else { return nil }
        if e.keyCode == 49 || c == " " { c = "SPC" }
        // Ctrl+Shift+- は "_"、Ctrl+2 は "@"（JIS でも C-@ を出せるように）
        if ctrl && !meta && c == "2" { c = "@" }
        return prefix + c
    }
}
