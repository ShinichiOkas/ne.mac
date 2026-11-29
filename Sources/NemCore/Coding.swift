import Foundation

/// ファイルの文字コード（2026-11-29 師匠の決定: UTF-8 と CP932。ほかは保留）
public enum TextEncoding: String, CaseIterable {
    case utf8 = "utf-8"
    /// Windows の Shift_JIS（Microsoft の拡張を含む）
    case cp932 = "cp932"

    var foundation: String.Encoding {
        switch self {
        case .utf8: return .utf8
        case .cp932:
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)))
        }
    }
    /// モードラインの 1 文字（Emacs と同じく UTF-8 は U、Shift_JIS 系は S）
    public var mnemonic: String { self == .utf8 ? "U" : "S" }
}

/// 改行コード（LF と CRLF）
public enum LineEnding: String, CaseIterable {
    case lf, crlf
    /// モードラインの記号（Emacs と同じく LF は ":"、CRLF は "\"）
    public var mnemonic: String { self == .lf ? ":" : "\\" }
}

/// バッファとファイルの間の符号化（バッファの中は常に LF・Unicode）
public struct FileCoding: Equatable {
    public var encoding: TextEncoding = .utf8
    public var lineEnding: LineEnding = .lf
    /// UTF-8 の先頭の BOM を保つ
    public var bom = false
    public init(encoding: TextEncoding = .utf8, lineEnding: LineEnding = .lf, bom: Bool = false) {
        self.encoding = encoding; self.lineEnding = lineEnding; self.bom = bom
    }
    public var name: String { encoding.rawValue + (bom ? "-with-signature" : "") + "-" + (lineEnding == .lf ? "unix" : "dos") }

    /// 読む。encoding を指定しなければ UTF-8 → CP932 の順に試す
    public static func decode(_ data: Data, as forced: TextEncoding? = nil) throws -> (String, FileCoding) {
        var c = FileCoding()
        var body = data
        if forced != .cp932, data.starts(with: [0xEF, 0xBB, 0xBF]) { c.bom = true; body = data.dropFirst(3) }
        let order: [TextEncoding] = forced.map { [$0] } ?? [.utf8, .cp932]
        var text: String?
        for enc in order {
            if let s = String(data: body, encoding: enc.foundation) { text = s; c.encoding = enc; break }
        }
        guard var s = text else {
            throw EditorError("文字コードが読めません（\(order.map(\.rawValue).joined(separator: "・")) のどれでもない）")
        }
        if enc(s).contains("\r\n") {
            c.lineEnding = .crlf
            s = s.replacingOccurrences(of: "\r\n", with: "\n")
        }
        if c.encoding != .utf8 { c.bom = false }
        return (s, c)
    }

    /// 書く。表せない文字があれば誤り
    public func encode(_ text: String) throws -> Data {
        let s = lineEnding == .crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
        guard let d = s.data(using: encoding.foundation, allowLossyConversion: false) else {
            let bad = text.first { String($0).data(using: encoding.foundation, allowLossyConversion: false) == nil }
            throw EditorError("\(encoding.rawValue) で表せない文字があります\(bad.map { "（\($0)）" } ?? "")。M-x set-buffer-file-coding-system で utf-8 にしてください")
        }
        return bom && encoding == .utf8 ? Data([0xEF, 0xBB, 0xBF]) + d : d
    }

    /// "\r\n" は Swift では 1 つの Character なので、unicodeScalars で探す
    private static func enc(_ s: String) -> String.UnicodeScalarView { s.unicodeScalars }
}

private extension String.UnicodeScalarView {
    func contains(_ pair: String) -> Bool {
        var prevCR = false
        for u in self {
            if prevCR && u == "\n" { return true }
            prevCR = u == "\r"
        }
        return false
    }
}

extension Editor {
    func registerCodingCommands() {
        let coding = Param("coding", .string, "文字コード（utf-8・cp932）", default: .null)
        let eol = Param("eol", .string, "改行（lf・crlf）", default: .null)
        func parse(_ a: Args) throws -> (TextEncoding?, LineEnding?) {
            let c = try a["coding"]?.stringValue.map { n -> TextEncoding in
                guard let x = TextEncoding(rawValue: n.lowercased()) ?? (["sjis", "shift_jis", "shift-jis", "windows-31j"].contains(n.lowercased()) ? .cp932 : nil)
                else { throw EditorError("文字コードは utf-8・cp932 のどれか: \(n)") }
                return x
            }
            let l = try a["eol"]?.stringValue.map { n -> LineEnding in
                guard let x = LineEnding(rawValue: n.lowercased()) ?? (n.lowercased() == "unix" ? .lf : n.lowercased() == "dos" ? .crlf : nil)
                else { throw EditorError("改行は lf・crlf のどれか: \(n)") }
                return x
            }
            return (c, l)
        }
        let codingNames = CompletionTable.list(["utf-8", "cp932", "utf-8-unix", "utf-8-dos", "cp932-unix", "cp932-dos"])
        func askCoding(_ prompt: String) -> Interactive {
            { e, _, proceed in
                e.readString(prompt, completion: codingNames) { s in
                    var a: [String: Value] = [:]
                    var n = s.lowercased()
                    if n.hasSuffix("-dos") { a["eol"] = "crlf"; n = String(n.dropLast(4)) }
                    else if n.hasSuffix("-unix") { a["eol"] = "lf"; n = String(n.dropLast(5)) }
                    if !n.isEmpty { a["coding"] = .string(n) }
                    proceed(a)
                }
            }
        }
        define("set-buffer-file-coding-system", doc: "保存するときの文字コード・改行を変える（C-x RET f。例: cp932-dos）",
               params: [coding, eol], interactive: askCoding("Coding system for saving file (utf-8, cp932, -unix/-dos): ")) { e, a in
            let (c, l) = try parse(a)
            let b = e.currentBuffer
            if let c { b.coding.encoding = c; if c != .utf8 { b.coding.bom = false } }
            if let l { b.coding.lineEnding = l }
            b.modified = true
            e.message("Coding system: \(b.coding.name)"); return .null
        }
        define("revert-buffer-with-coding-system", doc: "ファイルを文字コードを指定して読み直す（C-x RET r）",
               params: [coding], interactive: askCoding("Coding system for visited file (utf-8, cp932): ")) { e, a in
            let (c, _) = try parse(a)
            try e.revert(e.currentBuffer, as: c); return .null
        }
        define("revert-buffer", doc: "ファイルの内容で読み直す（編集は捨てる。Dired では一覧を読み直す・g）") { e, _ in
            // 一覧のバッファ（Dired・*compilation*・*Customize*）は自分の読み直し方で
            if let h = e.currentBuffer.revertHandler { try h(e); return .null }
            guard e.currentBuffer.fileURL != nil else { throw EditorError("このバッファは読み直せません") }
            try e.revert(e.currentBuffer, as: e.currentBuffer.coding.encoding); return .null
        }
        define("describe-coding-system", doc: "いまのバッファの文字コード・改行を返す", returns: "{coding, eol, bom, name}",
               recordable: false) { e, _ in
            let c = e.currentBuffer.coding
            e.message("Coding system: \(c.name)")
            return .object(["coding": .string(c.encoding.rawValue), "eol": .string(c.lineEnding.rawValue),
                            "bom": .bool(c.bom), "name": .string(c.name)])
        }
        globalMap.bind("C-x RET f", "set-buffer-file-coding-system")
        globalMap.bind("C-x RET r", "revert-buffer-with-coding-system")
    }

    /// ファイルから読み直す（ポイントの位置はできるだけ保つ）
    func revert(_ b: Buffer, as enc: TextEncoding?) throws {
        guard let url = b.fileURL else { throw EditorError("ファイルの無いバッファです") }
        let (text, c) = try FileCoding.decode(try Data(contentsOf: url), as: enc)
        let p = b === currentBuffer ? point : b.point.position
        b.setText(text)
        b.coding = c
        b.modified = false
        if b === currentBuffer { point = min(p, b.count) }
        message("Reverted \(url.lastPathComponent) (\(c.name))")
    }
}
