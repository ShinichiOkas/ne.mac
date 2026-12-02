import Foundation

// Dired（Survival Card の Dired）。ファイルの一覧をバッファに出し、印を付けて消す・写す・開く。
// ファイルに触れる処理なので仕組みは Swift（AD-5）。消すときは今風にゴミ箱へ移す（delete-by-moving-to-trash）。

struct DiredEntry {
    let name: String
    let isDir: Bool
    let size: Int64
    let modified: Date
    let perms: String
}

final class DiredState {
    var directory: String
    var entries: [DiredEntry] = []
    var sortByDate = false
    /// 消す印（D）を付けた名前
    var flagged: Set<String> = []
    init(directory: String) { self.directory = directory }
}

extension Editor {
    /// 一覧の頭の行の数（"  /path:" の 1 行）
    static let diredHeaderLines = 1
    /// 行の中でファイル名が始まる桁
    static let diredNameColumn = 41

    func diredState(_ b: Buffer) -> DiredState? { diredStates[ObjectIdentifier(b)] }

    func requireDired() throws -> (Buffer, DiredState) {
        let b = currentBuffer
        guard let s = diredState(b) else { throw EditorError("Dired のバッファではありません") }
        return (b, s)
    }

    /// ディレクトリの中身を読む
    func diredRead(_ s: DiredState) throws {
        let fm = FileManager.default
        let names: [String]
        do { names = try fm.contentsOfDirectory(atPath: s.directory) }
        catch { throw EditorError("ディレクトリを読めません: \(s.directory)") }
        var out: [DiredEntry] = []
        for n in [".."] + names {
            let path = (s.directory as NSString).appendingPathComponent(n)
            guard let a = try? fm.attributesOfItem(atPath: path) else { continue }
            let type = a[.type] as? FileAttributeType
            var isDir = type == .typeDirectory
            if type == .typeSymbolicLink { var d: ObjCBool = false; fm.fileExists(atPath: path, isDirectory: &d); isDir = d.boolValue }
            let p = (a[.posixPermissions] as? NSNumber)?.intValue ?? 0
            let rwx = (0..<9).map { i -> Character in
                let bit = 1 << (8 - i)
                return p & bit == 0 ? "-" : ["r", "w", "x"][i % 3]
            }
            let kind: Character = type == .typeSymbolicLink ? "l" : isDir ? "d" : "-"
            out.append(DiredEntry(name: n, isDir: isDir, size: (a[.size] as? NSNumber)?.int64Value ?? 0,
                                  modified: a[.modificationDate] as? Date ?? .distantPast, perms: String(kind) + String(rwx)))
        }
        let parent = out.filter { $0.name == ".." }
        var rest = out.filter { $0.name != ".." }
        if s.sortByDate { rest.sort { $0.modified > $1.modified } }
        else { rest.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        s.entries = parent + rest
        s.flagged = s.flagged.filter { f in s.entries.contains { $0.name == f } }
    }

    static func humanSize(_ n: Int64) -> String {
        if n < 1024 { return "\(n)" }
        let units = ["K", "M", "G", "T"]
        var v = Double(n) / 1024, i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return v < 10 ? String(format: "%.1f%@", v, units[i]) : String(format: "%.0f%@", v, units[i])
    }

    /// 一覧をバッファに書く（ポイントは同じ名前の行に保つ）
    func diredRender(_ b: Buffer, _ s: DiredState, keep name: String? = nil) {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        var lines = ["  \((s.directory as NSString).abbreviatingWithTildeInPath):"]
        for e in s.entries {
            let flag = s.flagged.contains(e.name) ? "D" : " "
            let size = Editor.humanSize(e.size)
            let left = "\(flag) \(e.perms)  \(String(repeating: " ", count: max(0, 7 - size.count)))\(size)  \(df.string(from: e.modified))  "
            lines.append(left.padding(toLength: Editor.diredNameColumn, withPad: " ", startingAt: 0) + e.name + (e.isDir ? "/" : ""))
        }
        b.readOnly = true
        b.setText(lines.joined(separator: "\n") + "\n")
        b.modified = false
        b.defaultDirectory = s.directory
        let target = name.flatMap { n in s.entries.firstIndex { $0.name == n } } ?? (s.entries.count > 1 ? 1 : 0)
        diredGoto(b, target)
    }

    /// i 番目の項目の行の、ファイル名の頭へ
    func diredGoto(_ b: Buffer, _ i: Int) {
        let l = Editor.diredHeaderLines + max(0, min(i, max(0, diredState(b)!.entries.count - 1)))
        let pos = min(b.lineEnd(l), b.lineStart(l) + Editor.diredNameColumn)
        if b === currentBuffer { point = pos } else { b.point.position = pos }
        for w in allWindows where w.buffer === b { w.goto(pos) }
    }

    /// ポイントの行の項目
    func diredEntry(_ b: Buffer, _ s: DiredState) -> (index: Int, entry: DiredEntry)? {
        let i = b.line(of: point) - Editor.diredHeaderLines
        guard i >= 0 && i < s.entries.count else { return nil }
        return (i, s.entries[i])
    }

    /// 1 行の印だけを書き換える（一覧を作り直さない）
    func diredSetFlag(_ b: Buffer, _ i: Int, _ ch: Character) {
        let p = b.lineStart(Editor.diredHeaderLines + i)
        b.undoEnabled = false
        b.withInhibitReadOnly { b.delete(p..<(p + 1)); b.insert(String(ch), at: p) }
        b.undoEnabled = true
        b.modified = false
    }

    /// ディレクトリを Dired で開く（同じディレクトリのバッファがあればそれを使う）
    @discardableResult
    public func dired(_ path: String) throws -> Buffer {
        let dir = (expandPath(path) as NSString).standardizingPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
            throw EditorError("ディレクトリではありません: \(path)")
        }
        if let b = buffers.first(where: { diredState($0)?.directory == dir }) {
            switchTo(b); return b
        }
        let b = createBuffer(((dir as NSString).lastPathComponent.isEmpty ? "/" : (dir as NSString).lastPathComponent) + "/")
        let s = DiredState(directory: dir)
        diredStates[ObjectIdentifier(b)] = s
        // g（special-mode の revert-buffer）で一覧を読み直す
        b.revertHandler = { [weak b] e in
            guard let b else { return }
            try e.diredRefresh(b, s, keep: e.currentBuffer === b ? e.diredEntry(b, s)?.entry.name : nil)
        }
        try diredRead(s)
        try? setMajorMode(b, "dired-mode")
        switchTo(b)
        diredRender(b, s)
        return b
    }

    func diredRefresh(_ b: Buffer, _ s: DiredState, keep: String? = nil) throws {
        try diredRead(s)
        diredRender(b, s, keep: keep)
    }

    func registerDired() {
        try? defineOption(Option("delete-by-moving-to-trash", .bool, default: .bool(true),
                                 doc: "Dired の x で消すとき、ゴミ箱へ移す（nil ならすぐ消す）", group: "dired"))
        let mode = MajorMode(name: "dired-mode", lighter: "Dired", doc: "ファイルの一覧。d 消す印・u 印を外す・x 印のものを消す・C 写す・RET/f 開く・^ 上へ・s 並べ替え・g 読み直し・q 閉じる",
                             parent: "special-mode")
        var syn = SyntaxRules(); syn.numbers = false
        syn.patterns = [(try! NSRegularExpression(pattern: "^  [/~].*:$", options: [.anchorsMatchLines]), 0, "keyword"),
                        (try! NSRegularExpression(pattern: "^[ D] d.{38}(.+)$", options: [.anchorsMatchLines]), 1, "function-name"),
                        (try! NSRegularExpression(pattern: "^D.*$", options: [.anchorsMatchLines]), 0, "error")]
        mode.syntax = syn
        for (k, c) in [("d", "dired-flag-file-deletion"), ("u", "dired-unmark"), ("x", "dired-do-flagged-delete"),
                       ("C", "dired-do-copy"), ("f", "dired-find-file"), ("RET", "dired-find-file"),
                       ("s", "dired-sort-toggle-or-edit"), ("^", "dired-up-directory"), ("n", "dired-next-line"),
                       ("p", "dired-previous-line"), ("SPC", "dired-next-line"), ("<down>", "dired-next-line"),
                       ("<up>", "dired-previous-line"), ("C-n", "dired-next-line"), ("C-p", "dired-previous-line")] {
            mode.keymap.bind(k, c)
        }
        try? defineMajorMode(mode)

        define("dired", doc: "ディレクトリのファイルの一覧を開く（C-x d）", params: [Param("directory", .string, "ディレクトリ（ホームの省略記法可）")],
               returns: "バッファ名",
               interactive: ask("directory", { _ in "Dired (directory): " }, initial: { $0.defaultDirectory() },
                                completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory, directoriesOnly: true) })) { e, a in
            .string(try e.dired(a.string("directory")).name)
        }
        define("dired-flag-file-deletion", doc: "ポイントの行に消す印（D）を付けて次の行へ（d）", params: [Param.count]) { e, a in
            let (b, s) = try e.requireDired()
            for _ in 0..<max(1, a.count) {
                guard let (i, en) = e.diredEntry(b, s) else { break }
                if en.name != ".." { s.flagged.insert(en.name); e.diredSetFlag(b, i, "D") }
                e.diredGoto(b, i + 1)
            }
            return .null
        }
        define("dired-unmark", doc: "ポイントの行の印を外して次の行へ（u）", params: [Param.count]) { e, a in
            let (b, s) = try e.requireDired()
            for _ in 0..<max(1, a.count) {
                guard let (i, en) = e.diredEntry(b, s) else { break }
                s.flagged.remove(en.name); e.diredSetFlag(b, i, " ")
                e.diredGoto(b, i + 1)
            }
            return .null
        }
        define("dired-do-flagged-delete", doc: "消す印のあるファイルを消す（x。確かめてから。既定はゴミ箱へ移す）",
               params: [Param("confirm", .bool, "確かめずに消す（ツール・マクロ用）", default: .bool(false))],
               returns: "消した数",
               interactive: { e, _, proceed in
                   guard let s = e.diredState(e.currentBuffer) else { e.signal(EditorError("Dired のバッファではありません")); return }
                   guard !s.flagged.isEmpty else { e.message("(No deletions requested)"); return }
                   let trash = e.boolOption("delete-by-moving-to-trash")
                   let names = s.flagged.sorted()
                   e.readString("\(trash ? "Move to Trash" : "Delete") \(names.count == 1 ? names[0] : "\(names.count) files")? (yes or no) ") { ans in
                       if ans.lowercased().hasPrefix("y") { proceed(["confirm": .bool(true)]) } else { e.message("") }
                   }
               }) { e, a in
            let (b, s) = try e.requireDired()
            guard a["confirm"]?.boolValue == true else { throw EditorError("confirm: true で消す") }
            let trash = e.boolOption("delete-by-moving-to-trash")
            var done = 0
            var failed: [String] = []
            for n in s.flagged.sorted() {
                let url = URL(fileURLWithPath: (s.directory as NSString).appendingPathComponent(n))
                do {
                    if trash { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                    else { try FileManager.default.removeItem(at: url) }
                    done += 1
                } catch { failed.append(n) }
            }
            s.flagged = Set(failed)
            let keep = e.diredEntry(b, s)?.entry.name
            try e.diredRefresh(b, s, keep: keep)
            e.message(failed.isEmpty ? "\(trash ? "Moved to Trash" : "Deleted") \(done) file\(done == 1 ? "" : "s")"
                                     : "\(done) 件を消し、\(failed.count) 件は消せませんでした: \(failed.joined(separator: ", "))")
            return .int(done)
        }
        define("dired-do-copy", doc: "ポイントの行のファイルを写す（C。行き先がディレクトリならその中へ）",
               params: [Param("to", .string, "行き先のパス")],
               interactive: { e, _, proceed in
                   guard let s = e.diredState(e.currentBuffer), let en = e.diredEntry(e.currentBuffer, s)?.entry, en.name != ".." else {
                       e.signal(EditorError("写すファイルの行で使います")); return
                   }
                   e.readString("Copy \(en.name) to: ", initial: e.defaultDirectory(),
                                completion: .files(relativeTo: s.directory)) { proceed(["to": .string($0)]) }
               }) { e, a in
            let (b, s) = try e.requireDired()
            guard let en = e.diredEntry(b, s)?.entry, en.name != ".." else { throw EditorError("写すファイルの行で使います") }
            let src = (s.directory as NSString).appendingPathComponent(en.name)
            var dst = e.expandPath(a.string("to"))
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dst, isDirectory: &isDir), isDir.boolValue {
                dst = (dst as NSString).appendingPathComponent(en.name)
            }
            if FileManager.default.fileExists(atPath: dst) { throw EditorError("既にあります: \(dst)") }
            do { try FileManager.default.copyItem(atPath: src, toPath: dst) }
            catch { throw EditorError("写せません: \(error.localizedDescription)") }
            try e.diredRefresh(b, s, keep: en.name)
            e.message("Copied \(en.name) → \((dst as NSString).abbreviatingWithTildeInPath)")
            return .null
        }
        define("dired-find-file", doc: "ポイントの行のファイルを開く（ディレクトリなら Dired で）（f・RET）") { e, _ in
            let (b, s) = try e.requireDired()
            guard let en = e.diredEntry(b, s)?.entry else { throw EditorError("ファイルの行で使います") }
            let path = ((s.directory as NSString).appendingPathComponent(en.name) as NSString).standardizingPath
            if en.isDir { try e.dired(path) } else { _ = try e.findFile(path, display: e.switchTo) }
            return .null
        }
        define("dired-up-directory", doc: "一つ上のディレクトリの Dired へ（^）") { e, _ in
            let (_, s) = try e.requireDired()
            let here = (s.directory as NSString).lastPathComponent
            let b = try e.dired((s.directory as NSString).deletingLastPathComponent)
            if let st = e.diredState(b), let i = st.entries.firstIndex(where: { $0.name == here }) { e.diredGoto(b, i) }
            return .null
        }
        define("dired-sort-toggle-or-edit", doc: "名前順と日付順（新しい順）を切り替える（s）") { e, _ in
            let (b, s) = try e.requireDired()
            s.sortByDate.toggle()
            b.majorModeLighterSuffix = s.sortByDate ? " by date" : " by name"
            try e.diredRefresh(b, s, keep: e.diredEntry(b, s)?.entry.name)
            return .null
        }
        define("dired-next-line", doc: "次の行のファイル名へ", params: [Param.count]) { e, a in
            let (b, s) = try e.requireDired()
            e.diredGoto(b, (e.diredEntry(b, s)?.index ?? -1) + a.count); return .null
        }
        define("dired-previous-line", doc: "前の行のファイル名へ", params: [Param.count]) { e, a in
            let (b, s) = try e.requireDired()
            e.diredGoto(b, (e.diredEntry(b, s)?.index ?? 1) - a.count); return .null
        }
        define("quit-window", doc: "この窓から今のバッファを外し、前のバッファを出す（q）") { e, _ in
            let b = e.currentBuffer
            if let o = e.otherBuffer(), o !== b { e.switchTo(o) }
            // 外したバッファは一覧の先頭へ（C-x b の既定にならないように）
            e.buryBuffer(b)
            return .null
        }
        define("dired-list", doc: "Dired の一覧を返す", returns: "{directory, entries: [{name, dir, size, modified, flagged}]}",
               recordable: false) { e, _ in
            let (_, s) = try e.requireDired()
            let iso = ISO8601DateFormatter()
            return .object(["directory": .string(s.directory), "entries": .list(s.entries.map {
                .object(["name": .string($0.name), "dir": .bool($0.isDir), "size": .int(Int($0.size)),
                         "modified": .string(iso.string(from: $0.modified)), "flagged": .bool(s.flagged.contains($0.name))])
            })])
        }
    }
}
