import Foundation

// 部分ごとの読み書き（大きなファイルを扱う。AI のツールにも人にも）:
//   buffer-lines（行番号つきで一部を読む）・search-lines（合う行の一覧）・apply-patch（unified diff で部分を書き換える）・
//   replace-text（ちょうど 1 か所の置き換え）・sleep-for（待つ）
// Emacs の narrowing のように状態を持たず、毎回「どこを読む／どこをどう変える」を引数で渡す。

public struct PatchHunk {
    public var oldStart: Int      // 1 始まり（目安）
    public var oldLines: [String]
    public var newLines: [String]
    /// 行ごとの種類（" " 文脈・"-" 削除・"+" 追加）。文脈の行は当てるときバッファの元の行を残す
    public var ops: [(kind: Character, text: String)] = []
}

extension Editor {
    /// 名前のバッファ（省略でいまのバッファ）
    func targetBuffer(_ a: Args) throws -> Buffer {
        guard let n = a["buffer"]?.stringValue else { return currentBuffer }
        guard let b = buffer(named: n) else { throw EditorError("No such buffer: \(n)") }
        return b
    }

    /// buffer の行（0 始まり）の配列
    static func lines(of b: Buffer) -> [String] { (0..<b.lineCount).map { b.lineText($0) } }

    // MARK: - パッチ

    /// unified diff を読む。@@ の行の番号は目安
    /// - ファイルの見出し（diff・index・--- a/…・+++ b/…）は塊の外でだけ飛ばす。塊の中の行は行頭の 1 文字（空白・-・+）で決める
    ///   （「-- x」という行を消す「--- x」、「++ x」を足す「+++ x」も中身。2026-11-29 に直した）
    /// - 塊の中の「--- 」の行は、次の行が「+++ 」、その次が「@@」で、しかも @@ の行数をもう読み終えているときだけ次のファイルの見出しとみなす
    public static func parsePatch(_ text: String) throws -> [PatchHunk] {
        var hunks: [PatchHunk] = []
        var cur: PatchHunk?
        var want: (old: Int, new: Int)?     // @@ に書かれた行数（無ければ nil）
        var got = (old: 0, new: 0)
        let header = try! NSRegularExpression(pattern: "^@@ -(\\d+)(?:,(\\d+))? \\+\\d+(?:,(\\d+))? @@")
        let all = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        // 見出しの行（行頭が空白・+・- でないので中身にはなりえない）
        let headerWords = ["diff ", "index ", "new file", "deleted file", "similarity ", "rename ", "old mode", "new mode", "Binary files", "Only in "]
        func endHunk() { if let c = cur { hunks.append(c) }; cur = nil }
        var i = 0
        while i < all.count {
            let line = all[i]
            defer { i += 1 }
            if line.hasPrefix("@@") {
                endHunk()
                let ns = line as NSString
                let m = header.firstMatch(in: line, range: NSRange(location: 0, length: ns.length))
                let start = m.map { Int(ns.substring(with: $0.range(at: 1))) ?? 1 } ?? 0
                func num(_ k: Int) -> Int? {
                    guard let m else { return nil }
                    return m.range(at: k).location == NSNotFound ? 1 : Int(ns.substring(with: m.range(at: k)))
                }
                want = m == nil ? nil : num(2).flatMap { o in num(3).map { (o, $0) } }
                got = (0, 0)
                cur = PatchHunk(oldStart: start, oldLines: [], newLines: [])
                continue
            }
            guard cur != nil else { continue }   // 塊の外の見出し（diff・---・+++・index）は飛ばす
            if headerWords.contains(where: { line.hasPrefix($0) }) { endHunk(); continue }
            if line.hasPrefix("--- "), i + 2 < all.count, all[i + 1].hasPrefix("+++ "), all[i + 2].hasPrefix("@@"),
               want.map({ got.old >= $0.old && got.new >= $0.new }) ?? true {
                endHunk(); continue   // 次のファイルの見出し
            }
            if line.hasPrefix("\\") { continue }  // \ No newline at end of file
            if line.hasPrefix("+") { cur!.newLines.append(String(line.dropFirst())); cur!.ops.append(("+", String(line.dropFirst()))); got.new += 1 }
            else if line.hasPrefix("-") { cur!.oldLines.append(String(line.dropFirst())); cur!.ops.append(("-", String(line.dropFirst()))); got.old += 1 }
            else if line.hasPrefix(" ") || line.isEmpty {   // 空の行は先頭の空白が落ちた文脈行
                let t = line.isEmpty ? "" : String(line.dropFirst())
                cur!.oldLines.append(t); cur!.newLines.append(t); cur!.ops.append((" ", t)); got.old += 1; got.new += 1
            }
            else { throw EditorError("パッチの行が読めません（行頭は空白・+・- のどれか）: \(line)") }
        }
        if let c = cur { hunks.append(c) }
        // 末尾の空の文脈行（パッチの最後の改行で生じたもの）は捨てる
        for i in hunks.indices {
            while let l = hunks[i].oldLines.last, l.isEmpty, let n = hunks[i].newLines.last, n.isEmpty,
                  hunks[i].oldLines.count > 0, hunks[i].ops.last?.kind == " " {
                hunks[i].oldLines.removeLast(); hunks[i].newLines.removeLast(); hunks[i].ops.removeLast()
            }
        }
        guard !hunks.isEmpty else { throw EditorError("パッチに @@ の塊がありません（unified diff で書く）") }
        return hunks
    }

    /// 塊の当たる行（0 始まり）を探す: 目安の行に近い順に、まず完全一致、だめなら行末の空白を無視して
    static func locate(_ h: PatchHunk, in lines: [String], hint: Int) -> Int? {
        let n = h.oldLines.count
        guard n > 0 else { return min(max(0, hint), lines.count) }
        guard n <= lines.count else { return nil }
        func trimR(_ s: String) -> String { String(s.reversed().drop { $0 == " " || $0 == "\t" }.reversed()) }
        for loose in [false, true] {
            let old = loose ? h.oldLines.map(trimR) : h.oldLines
            func at(_ i: Int) -> Bool {
                for k in 0..<n where (loose ? trimR(lines[i + k]) : lines[i + k]) != old[k] { return false }
                return true
            }
            let last = lines.count - n
            let h0 = min(max(0, hint), last)
            for d in 0...max(h0, last - h0) {
                if h0 - d >= 0 && at(h0 - d) { return h0 - d }
                if d > 0 && h0 + d <= last && at(h0 + d) { return h0 + d }
            }
        }
        return nil
    }

    /// パッチを当てる。全部の塊が当たったときだけ書き換える（1 回の取り消しで戻せる）。当てた塊の説明を返す
    @discardableResult
    public func applyPatch(_ text: String, to b: Buffer) throws -> [String] {
        if b.readOnly { throw EditorError("Buffer is read-only: \(b.name)") }
        try checkSupersessionForModify(b)
        let hunks = try Editor.parsePatch(text)
        let lines = Editor.lines(of: b)
        var placed: [(start: Int, hunk: PatchHunk)] = []
        var shift = 0
        for (i, h) in hunks.enumerated() {
            let hint = max(0, h.oldStart - 1 + shift)
            guard let at = Editor.locate(h, in: lines, hint: hint) else {
                // 近い所を添えて返す（直し方の手がかり）
                let first = h.oldLines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
                let near = first.isEmpty ? [] : lines.enumerated().filter { $0.element.contains(first.trimmingCharacters(in: .whitespaces)) }.prefix(5).map { "\($0.offset + 1): \($0.element)" }
                throw EditorError("塊 \(i + 1)（@@ -\(h.oldStart)）が当たりません。文脈の行がバッファと一致しません" +
                                  (near.isEmpty ? "" : "。似た行: " + near.joined(separator: " / ")) + "（buffer-lines で今の中身を読み直す）")
            }
            if let prev = placed.last, at < prev.start + prev.hunk.oldLines.count {
                throw EditorError("塊 \(i + 1) が前の塊と重なります（@@ の順に、重ならないように）")
            }
            placed.append((at, h))
            // 照合は元の行に対して行うので、ずれは「見つけた位置 − 書かれた位置」だけ（2026-11-29 に直した。新旧の行数の差は足さない）
            shift = at - (h.oldStart - 1)
        }
        // 下から当てる（上の位置がずれないように）
        b.undoBoundary()
        var notes: [String] = []
        for (at, h) in placed.reversed() {
            let startPos = at < b.lineCount ? b.lineStart(at) : b.count
            let endLine = at + h.oldLines.count
            let endPos: Int
            if h.oldLines.isEmpty { endPos = startPos }
            else if endLine < b.lineCount { endPos = b.lineStart(endLine) }
            else { endPos = b.count }
            // 新しい行: 文脈の行はバッファの元の行（行末の空白の違いを許して当てたときも元のまま）
            var newLines: [String] = []
            var k = at
            for op in h.ops {
                switch op.kind {
                case " ": newLines.append(k < lines.count ? lines[k] : op.text); k += 1
                case "-": k += 1
                default: newLines.append(op.text)
                }
            }
            var new = newLines.joined(separator: "\n")
            // 置き換える範囲が改行で終わる（次の行がある）なら改行を付ける
            let endsWithNewline = h.oldLines.isEmpty ? true : endLine < b.lineCount
            if !h.newLines.isEmpty && endsWithNewline { new += "\n" }
            if h.oldLines.isEmpty && startPos == b.count && b.count > 0 && b.char(at: b.count - 1) != "\n" { new = "\n" + new }
            b.delete(startPos..<endPos)
            b.insert(new, at: startPos)
            notes.insert("\(at + 1) 行目: -\(h.oldLines.count) +\(h.newLines.count)", at: 0)
        }
        b.undoBoundary()
        return notes
    }

    func registerPartialEdit() {
        let bufferParam = Param("buffer", .string, "バッファ名（省略でいまのバッファ）", default: .null)
        define("buffer-lines", doc: "バッファの行を行番号（1 始まり）つきで一部だけ返す（大きなファイルを部分ごとに読む）",
               params: [Param("start", .int, "最初の行（1 始まり）", default: .int(1)),
                        Param("count", .int, "行の数", default: .int(200)), bufferParam],
               returns: "「行番号| 本文」の行と、全体の行数", recordable: false) { e, a in
            let b = try e.targetBuffer(a)
            let total = b.lineCount
            let s = max(1, a["start"]?.intValue ?? 1)
            let n = max(1, min(2000, a["count"]?.intValue ?? 200))
            guard s <= total else { return .string("（\(b.name) は全 \(total) 行。\(s) 行目はありません）") }
            let last = min(total, s + n - 1)
            let w = String(last).count
            var out = "\(b.name): \(s)-\(last) 行目 / 全 \(total) 行\n"
            for l in s...last { out += String(repeating: " ", count: w - String(l).count) + "\(l)| " + b.lineText(l - 1) + "\n" }
            return .string(out)
        }
        define("search-lines", doc: "正規表現（ICU）に合う行を行番号つきで返す（大きなファイルの中で場所を探す。Emacs の occur）",
               params: [Param("regexp", .string, "正規表現"), Param("limit", .int, "最大の件数", default: .int(100)), bufferParam],
               returns: "「行番号| 本文」の行", recordable: false) { e, a in
            let b = try e.targetBuffer(a)
            let re = try Editor.compileRegex(a.string("regexp"))
            let limit = max(1, a["limit"]?.intValue ?? 100)
            var out: [String] = []
            var hits = 0
            for l in 0..<b.lineCount {
                let t = b.lineText(l)
                if re.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil {
                    hits += 1
                    if out.count < limit { out.append("\(l + 1)| \(t)") }
                }
            }
            if hits == 0 { return .string("（合う行はありません。全 \(b.lineCount) 行）") }
            return .string(out.joined(separator: "\n") + (hits > limit ? "\n…ほか \(hits - limit) 件" : "") + "\n（\(hits) 件 / 全 \(b.lineCount) 行）")
        }
        define("apply-patch", doc: "unified diff（@@ -行,数 +行,数 @@ と、行頭が空白・-・+ の行）でバッファを部分ごとに書き換える。行番号は目安で、文脈の行で場所を探す。全部の塊が当たったときだけ書き換える",
               params: [Param("patch", .string, "unified diff"), bufferParam], returns: "当てた塊の説明") { e, a in
            let b = try e.targetBuffer(a)
            let notes = try e.applyPatch(a.string("patch"), to: b)
            e.message("パッチを当てました: \(notes.joined(separator: "、"))")
            return .string("ok: " + notes.joined(separator: ", ") + "（全 \(b.lineCount) 行）")
        }
        define("replace-text", doc: "文字列 old をちょうど 1 か所だけ new に置き換える（小さな修正。0 か所・複数なら書き換えずに行番号を返す。all が真なら全部）",
               params: [Param("old", .string, "今の文字列（複数行でよい）"), Param("new", .string, "置き換える文字列"),
                        Param("all", .bool, "合うものを全部置き換える", default: .bool(false)), bufferParam],
               returns: "置き換えた数と行") { e, a in
            let b = try e.targetBuffer(a)
            if b.readOnly { throw EditorError("Buffer is read-only: \(b.name)") }
            try e.checkSupersessionForModify(b)
            let old = Array(a.string("old")), new = a.string("new")
            guard !old.isEmpty else { throw EditorError("old が空です") }
            var found: [Int] = []
            var i = 0
            let c = b.chars
            while i + old.count <= c.count {
                if c[i] == old[0] && Array(c[i..<(i + old.count)]) == old { found.append(i); i += old.count } else { i += 1 }
            }
            if found.isEmpty { throw EditorError("old に合う所がありません（空白・字下げまで同じに。buffer-lines で今の中身を確かめる）") }
            let all = a["all"]?.boolValue ?? false
            if found.count > 1 && !all {
                throw EditorError("old に合う所が \(found.count) か所あります（\(found.prefix(10).map { "\(b.line(of: $0) + 1) 行目" }.joined(separator: "・"))）。前後の行を含めて 1 か所に絞るか、all: true")
            }
            b.undoBoundary()
            for p in found.reversed() { b.delete(p..<(p + old.count)); b.insert(new, at: p) }
            b.undoBoundary()
            // 行番号は置き換えた後のバッファで、各置き換えの頭の位置から引く（k 番目の頭は前の k 個の長さの差だけずれる。2026-11-30 に直した）
            let delta = Array(new).count - old.count
            let starts = found.enumerated().map { $0.element + $0.offset * delta }
            return .string("ok: \(found.count) か所（\(starts.prefix(10).map { "\(b.line(of: $0) + 1) 行目" }.joined(separator: "・"))）")
        }
        define("create-file", doc: "ファイル path の中身を text にして保存する（新しいファイル・小さなファイルを一度に書く。大きなファイルは apply-patch で部分を）",
               params: [Param("path", .string, "ファイルのパス（相対ならいまのディレクトリから）"), Param("text", .string, "中身の全体")],
               returns: "行数") { e, a in
            let b = try e.findFile(a.string("path"))
            if b.readOnly { throw EditorError("Buffer is read-only: \(b.name)") }
            try e.checkSupersessionForModify(b)
            b.undoBoundary()
            b.delete(0..<b.count)
            b.insert(a.string("text"), at: 0)
            try e.save(b)
            if b !== e.currentBuffer { e.switchTo(b) }
            return .string("ok: \(b.lineCount) 行を \(b.fileURL?.path ?? "") に保存")
        }
        define("sleep-for", doc: "seconds 秒待つ（タイマーやアニメーション・外の処理が進むのを待ってから確かめる。最大 10 秒）",
               params: [Param("seconds", .int, "秒", default: .int(1))], recordable: false) { e, a in
            let s = Double(max(0, min(10, a["seconds"]?.intValue ?? 1)))
            let end = Date().addingTimeInterval(s)
            while Date() < end { RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.02))) }
            e.redisplayHandler?()
            return .null
        }
    }
}
