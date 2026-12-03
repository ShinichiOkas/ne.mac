import Foundation

// occur（ad1-commands §6.7）・hi-lock（highlight-regexp 系）・入力法（toggle-input-method 系）

/// *Occur* の 1 行が指す元バッファの位置
struct OccurLocation {
    weak var buffer: Buffer?
    let line: Int
    let position: Int
}

/// バッファごとの hi-lock 強調規則
public struct HiLockRule {
    public let regexp: String
    public let regex: NSRegularExpression
    public let face: String
    public let wholeLine: Bool
}

extension Editor {
    // MARK: - occur

    @discardableResult
    func runOccur(pattern: String, nlines: Int?) throws -> Int {
        let re = try Editor.compileRegex(pattern)
        let src = currentBuffer
        let totalLines = src.lineCount
        let ctx = max(0, nlines ?? 0)

        var matchLineInfo: [(line: Int, firstCol: Int, matchCount: Int)] = []
        var totalMatches = 0
        for l in 0..<totalLines {
            let text = src.lineText(l)
            let ns = text as NSString
            let ms = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            if !ms.isEmpty {
                let u16Loc = ms[0].range.location
                let prefixStr = ns.substring(to: u16Loc)
                let col = prefixStr.count
                matchLineInfo.append((l, col, ms.count))
                totalMatches += ms.count
            }
        }
        if totalMatches == 0 {
            message("No matches for `\(pattern)'")
            return 0
        }

        let matchMap = Dictionary(uniqueKeysWithValues: matchLineInfo.map { ($0.line, $0.firstCol) })
        var includeLines = Set<Int>()
        for info in matchLineInfo {
            let lo = max(0, info.line - ctx)
            let hi = min(totalLines - 1, info.line + ctx)
            for k in lo...hi { includeLines.insert(k) }
        }
        let sortedLines = includeLines.sorted()

        let header: String
        if totalMatches == 1 {
            header = "1 match for \"\(pattern)\" in buffer: \(src.name)"
        } else if totalMatches == matchLineInfo.count {
            header = "\(totalMatches) matches for \"\(pattern)\" in buffer: \(src.name)"
        } else {
            header = "\(totalMatches) matches in \(matchLineInfo.count) lines for \"\(pattern)\" in buffer: \(src.name)"
        }

        var lines: [String] = [header]
        var locs: [Int: OccurLocation] = [:]
        var prevLine: Int? = nil
        for l in sortedLines {
            if ctx > 0, let p = prevLine, l > p + 1 {
                lines.append("-------")
            }
            let lineIdx = lines.count
            let numStr = String(l + 1)
            let padded = numStr.count >= 7 ? numStr : String(repeating: " ", count: 7 - numStr.count) + numStr
            let sep = matchMap[l] != nil ? ":" : "-"
            lines.append("\(padded)\(sep)\(src.lineText(l))")
            let col = matchMap[l] ?? 0
            locs[lineIdx] = OccurLocation(buffer: src, line: l, position: src.lineStart(l) + col)
            prevLine = l
        }

        let out = buffer(named: "*Occur*") ?? createBuffer("*Occur*")
        out.readOnly = false
        out.setText(lines.joined(separator: "\n") + "\n")
        out.modified = false
        out.occurLocations = locs
        if majorModes["occur-mode"] != nil {
            try? setMajorMode(out, "occur-mode")
        } else {
            try? setMajorMode(out, "special-mode")
        }
        out.readOnly = true
        showInOtherWindow(out)
        for w in allWindows where w.buffer === out { w.goto(0) }
        out.point.position = 0
        return totalMatches
    }

    // MARK: - hi-lock

    func addHiLock(pattern: String, face: String?, wholeLine: Bool) throws -> String {
        let re = try Editor.compileRegex(pattern)
        let f = (face?.isEmpty == false) ? face! : "hi-yellow"
        currentBuffer.hiLockRules.removeAll { $0.regexp == pattern && $0.wholeLine == wholeLine }
        currentBuffer.hiLockRules.append(HiLockRule(regexp: pattern, regex: re, face: f, wholeLine: wholeLine))
        currentBuffer.fontValidLines = 0
        currentBuffer.fontChangedFrom = 0
        return pattern
    }

    func removeHiLock(pattern: String?) -> Int {
        let b = currentBuffer
        let before = b.hiLockRules.count
        if let p = pattern {
            b.hiLockRules.removeAll { $0.regexp == p }
        } else {
            b.hiLockRules.removeAll()
        }
        let removed = before - b.hiLockRules.count
        if removed > 0 {
            b.fontValidLines = 0
            b.fontChangedFrom = 0
        }
        return removed
    }

    // MARK: - 入力法（OS の入力ソース。ad1-commands §6.7）

    func toggleInputMethod(method: String?) throws {
        if let m = method, !m.isEmpty {
            let list = inputMethodList?() ?? []
            guard list.contains(m), let chosen = inputMethodSelect?(m) else {
                throw EditorError("Can't activate input method `\(m)'")
            }
            message("Input method: \(chosen)")
            return
        }
        guard let toggled = inputMethodSelect?(nil) else {
            throw EditorError("No input method is available")
        }
        message("Input method: \(toggled)")
    }

    func registerOccurHiLockAndInputMethodCommands() {
        define("occur",
               doc: "正規表現に合う行を *Occur*（occur-mode）に一覧する（M-s o）。戻り値は一致の数",
               params: [Param("regexp", .string, "探す正規表現（ICU）"),
                        Param("nlines", .int, "前後に見せる文脈の行数", default: .null)],
               returns: "一致の数", returnType: "integer") { e, a in
            return .int(try e.runOccur(pattern: a.string("regexp"), nlines: a["nlines"]?.intValue))
        }
        define("occur-mode-goto-occurrence",
               doc: "*Occur* のいまの行の一致の場所（元のバッファ）へ移る（RET・C-c C-c）") { e, _ in
            let b = e.currentBuffer
            let line = b.line(of: e.point)
            guard let loc = b.occurLocations[line], let target = loc.buffer,
                  e.buffers.contains(where: { $0 === target }) else {
                throw EditorError("No occurrence on this line")
            }
            e.switchTo(target)
            e.point = target.clamp(loc.position)
            return .null
        }
        define("highlight-regexp",
               doc: "いまのバッファで正規表現 regexp に合う箇所を顔 face（既定 hi-yellow）で強調する（M-s h r）",
               params: [Param("regexp", .string, "強調する正規表現（ICU）"),
                        Param("face", .string, "顔の名前（省略で hi-yellow）", default: .null)],
               returns: "強調した正規表現", returnType: "string") { e, a in
            .string(try e.addHiLock(pattern: a.string("regexp"), face: a["face"]?.stringValue, wholeLine: false))
        }
        define("highlight-lines-matching-regexp",
               doc: "いまのバッファで正規表現 regexp に合う行全体を顔 face（既定 hi-yellow）で強調する（M-s h l）",
               params: [Param("regexp", .string, "強調する正規表現（ICU）"),
                        Param("face", .string, "顔の名前（省略で hi-yellow）", default: .null)],
               returns: "強調した正規表現", returnType: "string") { e, a in
            .string(try e.addHiLock(pattern: a.string("regexp"), face: a["face"]?.stringValue, wholeLine: true))
        }
        define("unhighlight-regexp",
               doc: "いまのバッファの強調（highlight-regexp 等）を外す（M-s h u）。regexp を省くと全部外す",
               params: [Param("regexp", .string, "外す正規表現（省略で全部）", default: .null)],
               returns: "外した件数", returnType: "integer") { e, a in
            .int(e.removeHiLock(pattern: a["regexp"]?.stringValue))
        }
        define("toggle-input-method",
               doc: "入力法（OS の入力ソース）を切り替える（C-\\）。method を渡す（C-u C-\\）と指定の入力ソースへ切り替える",
               params: [Param("method", .string, "入力ソースの名前（省略で IME 開閉を切り替え）", default: .null)],
               recordable: false) { e, a in
            try e.toggleInputMethod(method: a["method"]?.stringValue)
            return .null
        }
        define("help-quit", doc: "ヘルプの画面（isearch-help）を閉じる（q）", recordable: false) { e, _ in
            guard e.topKeyState(named: "isearch-help") != nil else {
                throw EditorError("help-quit is not active")
            }
            _ = e.popKeyState(named: "isearch-help")
            e.isearchEcho()
            return .null
        }
    }
}
