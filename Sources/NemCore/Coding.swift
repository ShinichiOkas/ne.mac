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
        // 改行の判定（files-state §3.2・S-39・Emacs の detect_eol）:
        // 最初の 3 つの改行（CR LF か LF）がそろって CR LF なら crlf、そうでなければ lf（CR はそのまま文字として残る）
        var seenCRLF = 0
        var seenLF = 0
        var prevCR = false
        for u in s.unicodeScalars {
            if u == "\n" {
                if prevCR { seenCRLF += 1 } else { seenLF += 1 }
                if seenCRLF + seenLF >= 3 { break }
            }
            prevCR = (u == "\r")
        }
        if seenCRLF > 0 && seenLF == 0 {
            c.lineEnding = .crlf
            s = s.replacingOccurrences(of: "\r\n", with: "\n")
        }
        if c.encoding != .utf8 { c.bom = false }
        return (s, c)
    }

    /// コマンドの出力を読む（shell-command・compile・grep で同じ読み方。2026-11-29 に揃えた）:
    /// UTF-8 → CP932 の順に試し、どちらでもなければ UTF-8 として読めない所を置き換える。CRLF は LF に
    public static func decodeOutput(_ data: Data) -> String {
        if let s = try? decode(data).0 { return s.replacingOccurrences(of: "\r\n", with: "\n") }
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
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
        /// 文字コードの名前を読む。describe-coding-system の name（utf-8-with-signature-unix など）もそのまま受ける（2026-11-29 に直した）:
        /// 末尾 -unix／-dos は改行、-with-signature は BOM 付き（utf-8 だけ）。utf-8 と書けば BOM なし（Emacs と同じ）
        func parse(_ a: Args) throws -> (TextEncoding?, LineEnding?, Bool?) {
            var eolFromName: LineEnding?
            var bom: Bool?
            let c = try a["coding"]?.stringValue.map { n0 -> TextEncoding in
                var n = n0.lowercased()
                if n.hasSuffix("-dos") { eolFromName = .crlf; n = String(n.dropLast(4)) }
                else if n.hasSuffix("-unix") { eolFromName = .lf; n = String(n.dropLast(5)) }
                if n.hasSuffix("-with-signature") { bom = true; n = String(n.dropLast(15)) }
                guard let x = TextEncoding(rawValue: n) ?? (["sjis", "shift_jis", "shift-jis", "windows-31j"].contains(n) ? .cp932 : nil)
                else { throw EditorError("文字コードは utf-8・utf-8-with-signature・cp932 のどれか（末尾に -unix・-dos を付けてよい）: \(n0)") }
                if bom == true && x != .utf8 { throw EditorError("-with-signature（BOM）は utf-8 だけ: \(n0)") }
                if bom == nil { bom = false }
                return x
            }
            let l = try a["eol"]?.stringValue.map { n -> LineEnding in
                guard let x = LineEnding(rawValue: n.lowercased()) ?? (n.lowercased() == "unix" ? .lf : n.lowercased() == "dos" ? .crlf : nil)
                else { throw EditorError("改行は lf・crlf のどれか: \(n)") }
                return x
            }
            return (c, l ?? eolFromName, bom)
        }
        let codingNames = CompletionTable.list(["utf-8", "utf-8-with-signature", "cp932", "utf-8-unix", "utf-8-dos",
                                                "utf-8-with-signature-unix", "utf-8-with-signature-dos", "cp932-unix", "cp932-dos"])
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
        define("set-buffer-file-coding-system", doc: "保存するときの文字コード・改行を変える（C-x RET f。例: cp932-dos・utf-8-with-signature-unix で BOM 付き）",
               params: [coding, eol], interactive: askCoding("Coding system for saving file (utf-8, utf-8-with-signature, cp932, -unix/-dos): ")) { e, a in
            let (c, l, bom) = try parse(a)
            let b = e.currentBuffer
            if let c { b.coding.encoding = c; b.coding.bom = bom ?? false }
            if let l { b.coding.lineEnding = l }
            b.writeCodingExplicit = b.coding   // 読み直しても保つ（Emacs と同じ）
            b.modified = true
            e.message("Coding system: \(b.coding.name)"); return .null
        }
        define("revert-buffer-with-coding-system", doc: "ファイルを文字コードを指定して読み直す（C-x RET r。省略なら判定し直す）",
               params: [coding], interactive: askCoding("Coding system for visited file (utf-8, cp932): ")) { e, a in
            let (c, _, _) = try parse(a)
            // 読む文字コードを指定したら、保存の側の明示も忘れて読んだ文字コードで保存する（Emacs: explicit を (読む . nil) にする）。
            // 読めなかったときは何も変えない
            let saved = e.currentBuffer.writeCodingExplicit
            if c != nil { e.currentBuffer.writeCodingExplicit = nil }
            do { try e.revert(e.currentBuffer, as: c) } catch { e.currentBuffer.writeCodingExplicit = saved; throw error }
            e.currentBuffer.readCodingExplicit = c   // 指定したら覚え、後の revert-buffer もこれで読む。省略なら忘れる
            return .null
        }
        define("revert-buffer", doc: "ファイルの内容で読み直す（編集は捨てる。Dired では一覧を読み直す・g）") { e, _ in
            // 一覧のバッファ（Dired・*compilation*・*Customize*）は自分の読み直し方で
            if let h = e.currentBuffer.revertHandler { try h(e); return .null }
            if e.currentBuffer.fileURL != nil {
                // Emacs と同じ: C-x RET r で文字コードを指定して読んだバッファはその文字コードで、ほかは判定し直す（2026-11-29 に直した）
                try e.revert(e.currentBuffer, as: e.currentBuffer.readCodingExplicit); return .null
            }
            // モードの revert（子→親の順で最初のもの。packages.md §6.2・S-91）
            if let rev = e.modeChain(e.currentBuffer.majorMode).reversed().lazy.compactMap(\.revert).first {
                try rev(e, e.currentBuffer)
                return .null
            }
            throw EditorError("このバッファは読み直せません")
        }
        define("describe-coding-system", doc: "いまのバッファの文字コード・改行を返す", returns: "{coding, eol, bom, name}",
               recordable: false) { e, _ in
            let c = e.currentBuffer.coding
            e.message("Coding system: \(c.name)")
            return .object(["coding": .string(c.encoding.rawValue), "eol": .string(c.lineEnding.rawValue),
                            "bom": .bool(c.bom), "name": .string(c.name)])
        }
    }

    /// ファイルから読み直す（ポイントの位置はできるだけ保つ）
    func revert(_ b: Buffer, as enc: TextEncoding?) throws {
        guard let url = b.fileURL else { throw EditorError("ファイルの無いバッファです") }
        let (text, c) = try FileCoding.decode(try Data(contentsOf: url), as: enc)
        let p = b === currentBuffer ? point : b.point.position
        b.setText(text)
        b.coding = b.writeCodingExplicit ?? c   // 保存の側の明示（set-buffer-file-coding-system）は判定した値で消さない
        b.modified = false
        b.visitedModTime = Editor.fileModTime(url)
        b.confirmedDiskModTime = nil
        if b === currentBuffer { point = min(p, b.count) }
        message("Reverted \(url.lastPathComponent) (\(c.name))")
    }
}
