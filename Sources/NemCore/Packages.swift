import Foundation

// パッケージ（js-api.md §3.12・files-state.md §1.3。S-71〜S-76・nem.win の W-36）。
// ヘッダの解析・要求の判定・package-load-list の判定と、読み込みの記録（nem.packages() の行）。
// AD-5: 読み込みの処理・ヘッダの解析・要求の判定はコア（同じ入力から同じ出力が出る関数）。nem.win の src/core/Packages.cpp と同じ規則・同じ文言。
public enum Packages {
    /// 共通仕様の版（大.小。nem.specVersion・Package-Requires の nem）。Info.plist の版 0.1.x の大版.小版と同じ番号
    public static let specVersion = "0.1"

    /// 本体が持つ機能の版の表（順は表のとおり。nem.features()）
    public static let featureTable: [(String, String)] = [
        ("buffer", "1.0"), ("command", "1.0"), ("option", "1.0"), ("mode", "1.0"),
        ("hook", "1.0"), ("face", "1.0"), ("project", "1.0"), ("timer", "1.0"),
        ("ai-preset", "1.0"), ("platform", "1.0"), ("generate", "1.0"), ("package", "1.0"),
    ]

    public struct Requirement: Equatable { public let name: String; public let version: String }

    /// ファイル先頭のヘッダ
    public struct Header {
        public var present = false
        public var declaredName = ""
        public var description: String?
        public var version: String?
        public var versionBroken = false
        public var versionRaw = ""
        public var needs: [Requirement] = []
        public var requiresBroken = false
        public var requiresRaw = ""
        public var keywords: [String] = []
        public var url: String?
        public var author: String?
    }

    /// nem.packages() の 1 行
    public struct Entry {
        public var name = ""
        public var file = ""
        public var origin = ""          // built-in | user
        public var version: String?
        public var description: String?
        public var needs: [Requirement] = []
        public var keywords: [String] = []
        public var url: String?
        public var author: String?
        public var status = ""          // loaded | skipped | error | disabled
        public var reason = ""
        public var notes: [String] = []
        public init() {}
    }

    static func trim(_ s: Substring) -> String {
        String(s.drop { $0 == " " || $0 == "\t" || $0 == "\r" }.reversed().drop { $0 == " " || $0 == "\t" || $0 == "\r" }.reversed())
    }
    static func trim(_ s: String) -> String { trim(Substring(s)) }

    /// 数字と . だけ（"1"・"1.2"・"1.2.3"）
    static func validVersion(_ v: String) -> Bool {
        guard !v.isEmpty, v.first != ".", v.last != ".", !v.contains("..") else { return false }
        return v.allSatisfy { $0 == "." || ("0"..."9").contains($0) }
    }

    static func versionParts(_ v: String) -> [Int] {
        var out = [0]
        for c in v {
            if c == "." { out.append(0) } else if let d = c.wholeNumberValue { out[out.count - 1] = min(out[out.count - 1] * 10 + d, 1_000_000_000) }
        }
        return out
    }

    /// 欠けた桁は 0。a < b なら負
    static func compareVersions(_ a: String, _ b: String) -> Int {
        let x = versionParts(a), y = versionParts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }

    public static func excerpt(_ s: String) -> String { s.count <= 40 ? s : String(s.prefix(40)) + "…" }

    static func validName(_ n: String) -> Bool {
        !n.isEmpty && n.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." || $0 == "+" }
    }

    static func splitComma(_ s: String) -> [String] { s.split(separator: ",", omittingEmptySubsequences: false).map { trim($0) } }

    static let knownKeys: Set<String> = ["version", "package-requires", "keywords", "url", "author", "maintainer"]

    /// ファイルの中身（BOM は外してある）の先頭のヘッダを読む
    public static func parseHeader(_ source: String) -> Header {
        var h = Header()
        var keys: [(String, String)] = []   // 同じ鍵は最初の物
        var firstLine = true
        var current = ""
        // 行で分ける（\n。\r は行末から外す）
        for raw in source.components(separatedBy: "\n") {
            var line = Substring(raw)
            if line.last == "\r" { line = line.dropLast() }
            guard line.hasPrefix("//") else { break }   // ヘッダの終わり（空行も終わり）
            let body = line.dropFirst(2)
            let spaces = body.prefix { $0 == " " }.count
            let rest = body.dropFirst(spaces)
            if firstLine {
                firstLine = false
                // "// <名前> --- <説明>"（名前に空白は無い）
                if spaces == 1, !rest.isEmpty, let sp = rest.firstIndex(of: " "), sp > rest.startIndex {
                    let after = rest[sp...]
                    if after.hasPrefix(" --- ") || after == " ---" {
                        h.present = true
                        h.declaredName = String(rest[..<sp])
                        let d = after == " ---" ? "" : trim(after.dropFirst(5))
                        if !d.isEmpty { h.description = d }
                        current = ""
                        continue
                    }
                }
            }
            if rest.isEmpty { current = ""; continue }
            if spaces >= 3 {   // 続きの行
                if !current.isEmpty, let i = keys.firstIndex(where: { $0.0 == current }) { keys[i].1 += " " + trim(rest) }
                continue
            }
            current = ""
            guard spaces == 1, let colon = rest.firstIndex(of: ":"), colon > rest.startIndex else { continue }
            let key = rest[..<colon].lowercased()
            guard let f = key.first, f.isLetter, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), knownKeys.contains(key) else { continue }
            h.present = true
            if keys.contains(where: { $0.0 == key }) { continue }   // 重複は最初の物
            keys.append((key, trim(rest[rest.index(after: colon)...])))
            current = key
        }
        func find(_ k: String) -> String? { keys.first { $0.0 == k }?.1 }

        if let v = find("version") {
            if validVersion(v) { h.version = v } else { h.versionBroken = true; h.versionRaw = v }
        }
        if let r = find("package-requires") {
            h.requiresRaw = r
            if !r.isEmpty {
                for item in splitComma(r) {
                    var ok = false
                    if let sp = item.firstIndex(where: { $0 == " " || $0 == "\t" }) {
                        let name = String(item[..<sp]), ver = trim(item[sp...])
                        ok = validName(name) && validVersion(ver)
                        if ok { h.needs.append(Requirement(name: name, version: ver)) }
                    }
                    if !ok { h.requiresBroken = true; h.needs = []; break }
                }
            }
        }
        if let k = find("keywords") { h.keywords = splitComma(k).filter { !$0.isEmpty } }
        if let u = find("url"), !u.isEmpty { h.url = u }
        if let a = find("author"), !a.isEmpty { h.author = a } else if let m = find("maintainer"), !m.isEmpty { h.author = m }
        return h
    }

    /// 要求を満たさない理由。全部満たせば空。複数は「／」でつなぐ
    public static func unmetReason(_ needs: [Requirement], specVersion: String = Packages.specVersion,
                                   features: [(String, String)] = Packages.featureTable) -> String {
        var out: [String] = []
        for r in needs {
            let need = "\(r.name) \(r.version) が要る・"
            if r.name == "nem" {
                if compareVersions(specVersion, r.version) < 0 { out.append(need + "この nem は " + specVersion) }
                continue
            }
            guard let have = features.first(where: { $0.0 == r.name })?.1 else { out.append(need + "この nem には無い"); continue }
            let hv = versionParts(have), wv = versionParts(r.version)
            if hv[0] != wv[0] { out.append(need + "この nem は \(have)（大版が違う）") }
            else if compareVersions(have, r.version) < 0 { out.append(need + "この nem は " + have) }
        }
        return out.joined(separator: "／")
    }

    /// package-load-list。読まないなら理由
    public static func loadListReason(_ list: [String], _ name: String) -> String? {
        var all = false, named = false, excluded = false
        for e in list {
            if e == "all" { all = true } else if e == name { named = true } else if e.count > 1, e.hasPrefix("!"), e.dropFirst() == name { excluded = true }
        }
        if excluded { return "package-load-list で除外されている" }
        if all || named { return nil }
        return "package-load-list に無い"
    }

    /// ヘッダから表の 1 行の中身を埋める（status・reason・file・origin・name は呼び手）
    public static func fill(_ e: inout Entry, _ h: Header) {
        e.version = h.version
        e.description = h.description
        e.needs = h.needs
        e.keywords = h.keywords
        e.url = h.url
        e.author = h.author
        e.notes = []
        if !h.declaredName.isEmpty && h.declaredName != e.name {
            e.notes.append("ヘッダの名前 \(h.declaredName) はファイル名と違う（名前はファイル名で決まる）")
        }
        if h.versionBroken { e.notes.append("Version の形が読めない（版は不明として読む）: " + excerpt(h.versionRaw)) }
        if h.requiresBroken { e.notes.append("Package-Requires の形が読めない: " + excerpt(h.requiresRaw)) }
    }

    /// 直下の *.js をファイル名の順（バイトの順）に。skipTemporary なら .・#・~ で始まる名前は飛ばす。無ければ空
    public static func listScripts(_ dir: URL, skipTemporary: Bool) -> [URL] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        return items.filter { u in
            guard u.pathExtension == "js", (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
            let n = u.lastPathComponent
            return !(skipTemporary && (n.hasPrefix(".") || n.hasPrefix("#") || n.hasPrefix("~")))
        }.sorted { Array($0.lastPathComponent.utf8).lexicographicallyPrecedes(Array($1.lastPathComponent.utf8)) }
    }

    /// user-scripts-directory の値を絶対パスにする（~/.nem は状態の置き場 nemDirectory。~ はホーム。相対は nemDirectory からの相対）
    public static func resolveScriptsDirectory(_ p: String, nemDirectory: URL) -> URL {
        if p == "~/.nem" || p.hasPrefix("~/.nem/") { return nemDirectory.appendingPathComponent(String(p.dropFirst(min(p.count, 7)))) }
        if p.hasPrefix("~") { return URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
        if p.hasPrefix("/") { return URL(fileURLWithPath: p) }
        return nemDirectory.appendingPathComponent(p)
    }

    /// 値を JSON の文字列に（鍵の順は nem.win と同じ: name・file・origin・version・description・requires・keywords・url・author・status・reason・notes）
    public static func json(_ e: Entry) -> String {
        func s(_ x: String) -> String { Value.string(x).jsonString }
        func o(_ x: String?) -> String { x.map(s) ?? "null" }
        let req = "[" + e.needs.map { "{\"name\":\(s($0.name)),\"version\":\(s($0.version))}" }.joined(separator: ",") + "]"
        let kw = "[" + e.keywords.map(s).joined(separator: ",") + "]"
        let notes = "[" + e.notes.map(s).joined(separator: ",") + "]"
        return "{\"name\":\(s(e.name)),\"file\":\(s(e.file)),\"origin\":\(s(e.origin)),\"version\":\(o(e.version)),"
            + "\"description\":\(o(e.description)),\"requires\":\(req),\"keywords\":\(kw),\"url\":\(o(e.url)),"
            + "\"author\":\(o(e.author)),\"status\":\(s(e.status)),\"reason\":\(e.reason.isEmpty ? "null" : s(e.reason)),\"notes\":\(notes)}"
    }

    public static func featuresJSON() -> String {
        "{" + featureTable.map { "\(Value.string($0.0).jsonString):\(Value.string($0.1).jsonString)" }.joined(separator: ",") + "}"
    }
}

extension Editor {
    /// パッケージの設定項目と describe-package（Builtins が呼ぶ）
    func registerPackageCommands() {
        // user package・init.js より前に要るので、効くのは custom.json の値だけ（変えたら起動し直す）
        try? defineOption(Option("user-scripts-directory", .string, default: .string("~/.nem/scripts"),
                                 doc: "利用者の JS（user package）を置く場所。直下の *.js を名前順に起動時に読む（変えたら nem を起動し直す。custom.json の値だけが効く）",
                                 group: "package"))
        try? defineOption(Option("package-load-list", .list, default: .list([.string("all")]),
                                 doc: "読む user package。\"all\"（全部）・\"名前\"（その名前を読む）・\"!名前\"（読まない）の文字列の配列（変えたら nem を起動し直す。built-in package には効かない）",
                                 group: "package"))
        // 名前の確認と問いはコア、表示は同梱の packages.js の package-describe（AD-5。JS のコマンドは引数 name を受けられない）
        define("describe-package", doc: "パッケージの名前・版・由来・状態・理由・要求などを *Help* に出す。同名が 2 つ（built-in と user）あれば両方",
               params: [Param("name", .string, "パッケージの名前（list-packages の名前の列）")], recordable: false,
               interactive: ask("name", { _ in "Describe package: " }, completion: { e in
                   var names: [String] = []
                   for p in e.packages where !names.contains(p.name) { names.append(p.name) }
                   return CompletionTable.list(names).with { $0.history = "package" }
               })) { e, a in
            let name = a.string("name")
            guard e.packages.contains(where: { $0.name == name }) else { throw EditorError("describe-package: 知らないパッケージ: \(name)") }
            _ = try e.call("package-describe", ["args": .object(["name": .string(name)])])   // packages.js が無ければ「未実装」の誤り
            return .null
        }
    }
}
