import Foundation

/// 置換の対話（M-% / C-M-%）の 1 回の置換記録（u・U で戻すため）
struct QueryReplaceRecord {
    let start: Marker
    let end: Marker
    let oldText: String
    /// 置き換えた時点の一致範囲の長さ（元の文字列の長さ）
    let oldCount: Int
}

/// 置換の対話（M-% / C-M-%）の状態（AD-1 KeyState）
public final class QueryReplaceState {
    public var from: String
    public var initialTo: String
    public var to: String
    public var regexp: Bool
    public var delimited: Bool
    public var backward: Bool
    /// いまの一致（文字の番号）
    public var match: Range<Int>?
    /// 置換する範囲の始め・終わり（領域があれば領域、無ければ前向きは開始位置〜末尾・後ろ向きは先頭〜開始位置）
    let begin: Marker
    let end: Marker
    let buffer: Buffer
    /// 「,」や C-w で置き換えたが、まだ次へ動いていない
    var replacedHere = false
    /// 応答の記録（y n ! . , ^ u U e r w q）。マクロ・ツールではこの列で再生する（AD-2）
    var answers = ""
    /// 応答 e で編集した置換文字列の列
    var edits: [String] = []
    var replaced = 0
    /// 「^」で戻るための、通った一致の頭
    var history: [Int] = []
    /// 「u」「U」で取り消すための置換記録
    var undoStack: [QueryReplaceRecord] = []
    /// 終えたときに記録の口へ流す（対話のときだけ）
    var emitOnFinish = true
    /// 再帰編集（C-r・C-w）後の続き区間なら true（query-replace-continue として記録する）
    var isContinued = false
    /// 再帰編集または構造化再生の r・w で一時停止中か
    var pausedForEdit = false
    /// C-w（一致を消して再帰編集）か、C-r（そのまま再帰編集）か
    var deleteEdit = false
    /// 再帰編集に入ったときの一致の頭位置（C-r なら探し直し位置、C-w なら挿入開始位置）
    var savedMatchStart: Marker?
    /// 後ろ向き C-r 用に一致の終わり位置も保持
    var savedMatchEnd: Marker?

    init(from: String, to: String, regexp: Bool, delimited: Bool, backward: Bool,
         begin: Marker, end: Marker, buffer: Buffer) {
        self.from = from
        self.initialTo = to
        self.to = to
        self.regexp = regexp
        self.delimited = delimited
        self.backward = backward
        self.begin = begin
        self.end = end
        self.buffer = buffer
    }
}

extension Editor {
    // MARK: - 検索・置換

    /// 探すための正規表現（regexp または delimited のとき使う）
    private func qrRegex(_ s: QueryReplaceState) throws -> NSRegularExpression? {
        if s.delimited {
            let inner = s.regexp ? "(?:\(s.from))" : NSRegularExpression.escapedPattern(for: s.from)
            return try Editor.compileRegex("\\b\(inner)\\b")
        }
        if s.regexp {
            return try Editor.compileRegex(s.from)
        }
        return nil
    }

    /// pos から次の一致を探す（前向き: pos..<end、後ろ向き: begin..<pos）
    func qrFind(_ s: QueryReplaceState, from pos: Int) throws -> Range<Int>? {
        let b = s.buffer
        let lo = s.begin.position
        let hi = s.end.position
        guard lo <= hi else { return nil }
        if !s.backward {
            guard pos <= hi else { return nil }
            let start = max(lo, pos)
            if let re = try qrRegex(s) {
                let t = RegexText(b.chars)
                guard let m = Editor.findRegex(re, in: t, from: start, forward: true, limit: lo..<hi) else { return nil }
                var r = t.range(m.range)
                if r.isEmpty {
                    guard r.lowerBound < hi else { return nil }
                    guard let m2 = Editor.findRegex(re, in: t, from: r.lowerBound + 1, forward: true, limit: lo..<hi) else { return nil }
                    r = t.range(m2.range)
                    if r.isEmpty { return nil }
                }
                return r
            }
            guard let r = Editor.find(Array(s.from), in: b.chars, from: start, forward: true), r.upperBound <= hi else { return nil }
            return r
        } else {
            guard pos >= lo else { return nil }
            let endPos = min(hi, pos)
            if let re = try qrRegex(s) {
                let t = RegexText(b.chars)
                guard let m = Editor.findRegex(re, in: t, from: endPos, forward: false, limit: lo..<endPos) else { return nil }
                var r = t.range(m.range)
                if r.isEmpty {
                    guard r.lowerBound > lo else { return nil }
                    guard let m2 = Editor.findRegex(re, in: t, from: r.lowerBound - 1, forward: false, limit: lo..<r.lowerBound) else { return nil }
                    r = t.range(m2.range)
                    if r.isEmpty { return nil }
                }
                return r
            }
            guard let r = Editor.find(Array(s.from), in: b.chars, from: endPos, forward: false), r.lowerBound >= lo else { return nil }
            return r
        }
    }

    /// いまの一致を置換文字列へ展開する（バッファはまだ書き換えない）
    private func qrReplacementText(_ s: QueryReplaceState, for r: Range<Int>, in chars: [Character]) throws -> String {
        guard s.regexp else { return s.to }
        let re = try Editor.compileRegex(s.from)
        let t = RegexText(chars)
        if let m = re.firstMatch(in: t.string, options: [.anchored, .withTransparentBounds], range: t.nsRange(r)) {
            return re.replacementString(for: m, in: t.string, offset: 0, template: s.to)
        }
        return s.to
    }

    /// いまの一致を置き換える。次の検索開始位置を返す（前向き: 置換後末尾、後ろ向き: 置換後先頭）
    @discardableResult
    func qrReplace(_ s: QueryReplaceState) throws -> Int {
        guard let r = s.match else { return point }
        let b = s.buffer
        try checkSupersessionForModify(b)
        let oldText = b.text(r)
        let new = try qrReplacementText(s, for: r, in: b.chars)
        // undo 粒度は一致ごとに 1 つ（ad1-commands §11・replace.el:3375）
        b.undoBoundary()
        b.delete(r)
        b.insert(new, at: r.lowerBound)
        let newRange = r.lowerBound..<(r.lowerBound + new.count)
        let rec = QueryReplaceRecord(
            start: b.makeMarker(newRange.lowerBound, advancesOnInsert: false),
            end: b.makeMarker(newRange.upperBound, advancesOnInsert: true),
            oldText: oldText,
            oldCount: oldText.count
        )
        s.undoStack.append(rec)
        s.replaced += 1
        s.match = newRange
        let nextPos = s.backward ? newRange.lowerBound : newRange.upperBound
        point = nextPos
        return nextPos
    }

    // MARK: - 対話の状態管理

    private func qrPromptPrefix(_ s: QueryReplaceState) -> String {
        let desc = (s.backward ? "backward " : "") + (s.delimited ? "word " : "") + (s.regexp ? "regexp " : "")
        return "Query replacing \(desc)\(s.from) with \(s.to)"
    }

    func qrEcho() {
        guard let s = queryReplace else { return }
        message("\(qrPromptPrefix(s)): (? for help)")
    }

    private func pushQueryReplaceKeyState(_ s: QueryReplaceState) {
        let km = findKeymap("query-replace") ?? Keymap()
        let st = KeyState(
            name: "query-replace",
            keymap: km,
            unbound: .exitAndProcess,
            wantsASCIIInput: true,
            onExit: { e in e.qrFinish() },
            payload: s
        )
        pushKeyState(st)
    }

    private func pushRecursiveEditKeyState(_ s: QueryReplaceState) {
        let km = findKeymap("recursive-edit") ?? Keymap()
        let st = KeyState(
            name: "recursive-edit",
            keymap: km,
            unbound: .passThrough,
            payload: s
        )
        pushKeyState(st)
    }

    func queryReplaceStart(from: String, to: String, regexp: Bool,
                           delimited: Bool = false, backward: Bool = false,
                           interactive: Bool = true) throws {
        let b = currentBuffer
        if b.readOnly { throw EditorError("Buffer is read-only: \(b.name)") }
        // 領域が有効（強調されている）ときだけ、その中に限る
        let range: Range<Int>
        if b.markActive, let r = regionRange() {
            range = r
        } else if backward {
            range = 0..<point
        } else {
            range = point..<b.count
        }
        b.markActive = false
        let s = QueryReplaceState(
            from: from, to: to, regexp: regexp, delimited: delimited, backward: backward,
            begin: b.makeMarker(range.lowerBound, advancesOnInsert: false),
            end: b.makeMarker(range.upperBound, advancesOnInsert: true),
            buffer: b
        )
        s.emitOnFinish = interactive
        lastQueryReplaceCount = 0
        _ = try qrRegex(s)
        let startPos = backward ? range.upperBound : range.lowerBound
        s.match = try qrFind(s, from: startPos)
        guard let m = s.match else {
            message("Replaced 0 occurrences")
            return
        }
        point = backward ? m.lowerBound : m.upperBound
        queryReplace = s
        if interactive {
            pushQueryReplaceKeyState(s)
            qrEcho()
        }
    }

    /// isearch の M-% / C-M-% から呼ばれる対話開始口
    func startQueryReplaceInteractive(from: String, to: String?, regexp: Bool,
                                      delimited: Bool, backward: Bool) {
        let b = currentBuffer
        if b.readOnly { signal(EditorError("Buffer is read-only: \(b.name)")); return }
        let name = regexp ? "query-replace-regexp" : "query-replace"
        let desc = (backward ? "backward " : "") + (delimited ? "word " : "") + (regexp ? "regexp " : "")
        let label = "Query replace \(desc)"
        let runStart: (String) -> Void = { [weak self] replacement in
            guard let self, let c = self.commands[name] else { return }
            var argDict: [String: Value] = ["from": .string(from), "to": .string(replacement)]
            if delimited { argDict["delimited"] = .bool(true) }
            if backward { argDict["backward"] = .bool(true) }
            let startNow: () -> Void = { [weak self] in
                guard let self else { return }
                do {
                    _ = try self.perform(c, Args(argDict), interactive: true, record: false) {
                        try self.queryReplaceStart(from: from, to: replacement, regexp: regexp,
                                                   delimited: delimited, backward: backward, interactive: true)
                        return .null
                    }
                } catch {
                    self.signal(error as? EditorError ?? EditorError("\(error)"))
                }
            }
            if self.askSupersessionIfNeeded(for: self.currentBuffer, retry: startNow) { return }
            startNow()
        }
        if let to {
            runStart(to)
        } else {
            readString("\(label)\(from) with: ", history: regexp ? "replace-regexp" : "replace", runStart)
        }
    }

    /// 記録用の Invocation を組み立てて emit する
    private func qrEmitRecord(_ s: QueryReplaceState) {
        guard s.emitOnFinish else { return }
        if s.isContinued {
            var dict: [String: Value] = ["answers": .string(s.answers)]
            if !s.edits.isEmpty { dict["edits"] = .list(s.edits.map { .string($0) }) }
            emit(Invocation("query-replace-continue", dict))
        } else {
            var dict: [String: Value] = [
                "from": .string(s.from),
                "to": .string(s.initialTo),
                "answers": .string(s.answers)
            ]
            if !s.edits.isEmpty { dict["edits"] = .list(s.edits.map { .string($0) }) }
            if s.delimited { dict["delimited"] = .bool(true) }
            if s.backward { dict["backward"] = .bool(true) }
            emit(Invocation(s.regexp ? "query-replace-regexp" : "query-replace", dict))
        }
    }

    /// 次の一致へ。無ければ終える
    func qrAdvance(_ s: QueryReplaceState, from pos: Int) throws {
        if let m = s.match { s.history.append(s.backward ? m.upperBound : m.lowerBound) }
        s.replacedHere = false
        s.match = try qrFind(s, from: pos)
        if let m = s.match {
            point = s.backward ? m.lowerBound : m.upperBound
            if topKeyState(named: "query-replace") != nil { qrEcho() }
        } else {
            qrFinish()
        }
    }

    func qrFinish() {
        guard let s = queryReplace else { return }
        _ = popKeyState(named: "query-replace")
        queryReplace = nil
        lastQueryReplaceCount = s.replaced
        qrEmitRecord(s)
        message("Replaced \(s.replaced) occurrence\(s.replaced == 1 ? "" : "s")")
    }

    /// アクティブな query-replace 状態を取り出す（最上位に query-replace KeyState があるときだけ）
    private func activeQueryReplace() throws -> QueryReplaceState {
        guard let st = topKeyState(named: "query-replace"),
              let s = st.payload as? QueryReplaceState,
              queryReplace === s else {
            throw EditorError("query-replace is not active")
        }
        return s
    }

    // MARK: - 各答えの実装

    private func qrAct(_ s: QueryReplaceState) throws {
        s.answers += "y"
        let nextPos: Int
        if s.replacedHere {
            nextPos = s.backward ? (s.match?.lowerBound ?? point) : (s.match?.upperBound ?? point)
        } else {
            nextPos = try qrReplace(s)
        }
        try qrAdvance(s, from: nextPos)
    }

    private func qrSkip(_ s: QueryReplaceState) throws {
        s.answers += "n"
        let nextPos = s.backward ? (s.match?.lowerBound ?? point) : (s.match?.upperBound ?? point)
        try qrAdvance(s, from: nextPos)
    }

    private func qrActAndShow(_ s: QueryReplaceState) throws {
        s.answers += ","
        if !s.replacedHere {
            _ = try qrReplace(s)
            s.replacedHere = true
        }
        if topKeyState(named: "query-replace") != nil {
            message("\(qrPromptPrefix(s)): (replaced — SPC for next)")
        }
    }

    private func qrActAndExit(_ s: QueryReplaceState) throws {
        s.answers += "."
        if !s.replacedHere {
            _ = try qrReplace(s)
        }
        qrFinish()
    }

    private func qrAutomatic(_ s: QueryReplaceState) throws {
        s.answers += "!"
        var p: Int
        if s.replacedHere {
            p = s.backward ? (s.match?.lowerBound ?? point) : (s.match?.upperBound ?? point)
            s.replacedHere = false
        } else {
            p = try qrReplace(s)
        }
        while let m = try qrFind(s, from: p) {
            s.match = m
            p = try qrReplace(s)
        }
        point = p
        qrFinish()
    }

    private func qrBackup(_ s: QueryReplaceState) throws {
        guard let prev = s.history.popLast() else {
            beepHandler?()
            return
        }
        s.answers += "^"
        s.match = try qrFind(s, from: prev)
        s.replacedHere = false
        if let m = s.match { point = s.backward ? m.lowerBound : m.upperBound }
        if topKeyState(named: "query-replace") != nil { qrEcho() }
    }

    private func qrExit(_ s: QueryReplaceState) {
        s.answers += "q"
        qrFinish()
    }

    private func qrQuit(_ s: QueryReplaceState) {
        _ = popKeyState(named: "query-replace")
        queryReplace = nil
        lastQueryReplaceCount = s.replaced
        message("Quit")
    }

    private func qrUndo(_ s: QueryReplaceState) {
        guard let rec = s.undoStack.popLast() else {
            message("Nothing to undo")
            beepHandler?()
            return
        }
        let b = s.buffer
        let start = b.clamp(rec.start.position)
        let end = b.clamp(rec.end.position)
        b.undoBoundary()
        if start <= end { b.delete(start..<end) }
        b.insert(rec.oldText, at: start)
        s.replaced = max(0, s.replaced - 1)
        s.replacedHere = false
        let restoredRange = start..<(start + rec.oldCount)
        s.match = restoredRange
        point = s.backward ? restoredRange.lowerBound : restoredRange.upperBound
        // history のうち復元した一致より後（前向きは >= start、後ろ向きは <= end）の記録を整理
        while let last = s.history.last, (s.backward ? last <= restoredRange.upperBound : last >= restoredRange.lowerBound) {
            s.history.removeLast()
        }
        s.answers += "u"
        if topKeyState(named: "query-replace") != nil { qrEcho() }
    }

    private func qrUndoAll(_ s: QueryReplaceState) {
        let count = s.undoStack.count
        guard count > 0 else {
            message("Nothing to undo")
            beepHandler?()
            return
        }
        let b = s.buffer
        var firstRestored: Range<Int>?
        while let rec = s.undoStack.popLast() {
            let start = b.clamp(rec.start.position)
            let end = b.clamp(rec.end.position)
            b.undoBoundary()
            if start <= end { b.delete(start..<end) }
            b.insert(rec.oldText, at: start)
            firstRestored = start..<(start + rec.oldCount)
        }
        s.replaced = 0
        s.replacedHere = false
        s.history.removeAll()
        if let r = firstRestored {
            s.match = r
            point = s.backward ? r.lowerBound : r.upperBound
        }
        s.answers += "U"
        message("Undid \(count) replacement\(count == 1 ? "" : "s")")
    }

    private func qrEditReplacementInteractive(_ s: QueryReplaceState) {
        _ = popKeyState(named: "query-replace")
        readString("Edit replacement string: ", initial: s.to, history: s.regexp ? "replace-regexp" : "replace",
                   onCancel: { [weak self] in
                       guard let self else { return }
                       self.queryReplace = nil
                       self.message("Quit")
                   }) { [weak self] newTo in
            guard let self, self.queryReplace === s else { return }
            s.to = newTo
            s.edits.append(newTo)
            s.answers += "e"
            self.pushQueryReplaceKeyState(s)
            do {
                let nextPos: Int
                if s.replacedHere {
                    nextPos = s.backward ? (s.match?.lowerBound ?? self.point) : (s.match?.upperBound ?? self.point)
                } else {
                    nextPos = try self.qrReplace(s)
                }
                try self.qrAdvance(s, from: nextPos)
            } catch {
                self.qrQuit(s)
                self.signal(error as? EditorError ?? EditorError("\(error)"))
            }
        }
    }

    private func qrEnterRecursiveEdit(_ s: QueryReplaceState, deleteMatch: Bool, interactive: Bool) {
        let b = s.buffer
        s.answers += deleteMatch ? "w" : "r"
        if interactive {
            qrEmitRecord(s)
            s.isContinued = true
            s.answers = ""
            s.edits = []
        }
        if deleteMatch {
            if !s.replacedHere, let r = s.match {
                b.undoBoundary()
                b.delete(r)
                point = r.lowerBound
                s.match = r.lowerBound..<r.lowerBound
            }
            s.savedMatchStart = b.makeMarker(point, advancesOnInsert: false)
            s.savedMatchEnd = nil
        } else {
            s.savedMatchStart = b.makeMarker(s.match?.lowerBound ?? point, advancesOnInsert: false)
            s.savedMatchEnd = b.makeMarker(s.match?.upperBound ?? point, advancesOnInsert: true)
        }
        s.deleteEdit = deleteMatch
        s.pausedForEdit = true
        if interactive {
            _ = popKeyState(named: "query-replace")
            pushRecursiveEditKeyState(s)
            message("Editing: Type C-M-c to resume query-replace")
        }
    }

    private func qrResumeFromEdit(_ s: QueryReplaceState, interactive: Bool) throws {
        s.pausedForEdit = false
        if s.deleteEdit {
            s.replaced += 1
            s.replacedHere = true
            let start = s.savedMatchStart?.position ?? point
            let p = point
            s.match = min(start, p)..<max(start, p)
            if interactive {
                pushQueryReplaceKeyState(s)
                qrEcho()
            }
        } else {
            s.replacedHere = false
            let searchPos: Int
            if s.backward {
                searchPos = s.savedMatchEnd?.position ?? point
            } else {
                searchPos = s.savedMatchStart?.position ?? point
            }
            s.match = try qrFind(s, from: searchPos)
            if let m = s.match {
                point = s.backward ? m.lowerBound : m.upperBound
                if interactive {
                    pushQueryReplaceKeyState(s)
                    qrEcho()
                }
            } else if interactive {
                qrFinish()
            }
        }
    }

    private func qrShowDiff(_ s: QueryReplaceState) throws {
        let b = s.buffer
        let origChars = b.chars
        // 元のテキスト上で、現在の一致から範囲末尾（または先頭）までの一致をすべて集めて置換後のテキストを作る
        var matches: [Range<Int>] = []
        if let cur = s.match {
            if !s.replacedHere { matches.append(cur) }
            var pos = s.backward ? cur.lowerBound : cur.upperBound
            while let m = try qrFind(s, from: pos) {
                matches.append(m)
                pos = s.backward ? m.lowerBound : m.upperBound
            }
        }
        // 位置順に並べ替えて置換後文字列を構築
        matches.sort { $0.lowerBound < $1.lowerBound }
        var newStr = ""
        var cursor = 0
        for r in matches {
            if r.lowerBound < cursor { continue }
            newStr += String(origChars[cursor..<r.lowerBound])
            newStr += try qrReplacementText(s, for: r, in: origChars)
            cursor = r.upperBound
        }
        newStr += String(origChars[cursor..<origChars.count])

        let origText = String(origChars)
        let oldLines = origText.components(separatedBy: "\n")
        let newLines = newStr.components(separatedBy: "\n")
        let count = max(oldLines.count, newLines.count)
        var out: [String] = ["--- \(b.name)", "+++ \(b.name)"]
        for i in 0..<count {
            let ol = i < oldLines.count ? oldLines[i] : ""
            let nl = i < newLines.count ? newLines[i] : ""
            if ol != nl {
                out.append("@@ -\(i + 1) +\(i + 1) @@")
                out.append("-\(ol)")
                out.append("+\(nl)")
            }
        }
        let diffBuf = buffer(named: "*Diff*") ?? createBuffer("*Diff*")
        diffBuf.readOnly = false
        diffBuf.setText(out.joined(separator: "\n") + "\n")
        diffBuf.modified = false
        try? setMajorMode(diffBuf, "special-mode")
        diffBuf.readOnly = true
        showInOtherWindow(diffBuf)
        for w in allWindows where w.buffer === diffBuf { w.goto(0) }
        diffBuf.point.position = 0
    }

    /// 構造化呼び出し（answers + edits）を 1 文字ずつ再生する。r / w に当たったら pausedForEdit = true で止まる
    private func qrReplayAnswers(_ s: QueryReplaceState, answers: String, edits: [String]) throws {
        var editIdx = 0
        for ch in answers {
            guard queryReplace === s, !s.pausedForEdit else { break }
            switch ch {
            case "y", " ", "Y":
                try qrAct(s)
            case "n", "N":
                try qrSkip(s)
            case ",":
                try qrActAndShow(s)
            case ".":
                try qrActAndExit(s)
            case "!":
                try qrAutomatic(s)
            case "^":
                try qrBackup(s)
            case "u":
                qrUndo(s)
            case "U":
                qrUndoAll(s)
            case "e", "E":
                guard editIdx < edits.count else {
                    throw EditorError("query-replace: 応答 e の置換文字列（edits）が足りません")
                }
                s.to = edits[editIdx]
                editIdx += 1
                s.answers += "e"
                let nextPos: Int
                if s.replacedHere {
                    nextPos = s.backward ? (s.match?.lowerBound ?? point) : (s.match?.upperBound ?? point)
                } else {
                    nextPos = try qrReplace(s)
                }
                try qrAdvance(s, from: nextPos)
            case "r":
                qrEnterRecursiveEdit(s, deleteMatch: false, interactive: false)
                return
            case "w":
                qrEnterRecursiveEdit(s, deleteMatch: true, interactive: false)
                return
            case "q":
                qrExit(s)
                return
            default:
                break
            }
        }
        if queryReplace === s && !s.pausedForEdit {
            qrFinish()
        }
    }

    // MARK: - コマンド登録

    func registerQueryReplace() {
        let params = [
            Param("from", .string, "探す文字列（regexp では ICU の正規表現）"),
            Param("to", .string, "置き換える文字列（regexp では $1・$0 が使える）"),
            Param("answers", .string,
                  "応答の列（y 置換・n 飛ばす・! 残りすべて・. 置換して終わる・, 置換して留まる・^ 戻る・u 直前の置換を取り消す・U 全部取り消す・e 置換する文字列を edits の次の 1 つに替えてその一致を置換・r 再帰編集に入る・w 一致を消して再帰編集に入る・q 終わる）。r・w で止まった続きは query-replace-continue。省略で !（すべて）",
                  default: .null),
            Param("edits", .list, "応答 e が使う置換する文字列（入れた順に 1 つずつ）", default: .null),
            Param("delimited", .bool, "語の境目に挟まれた一致だけ置換する（C-u M-%。検索語を \\b…\\b にする）", default: .bool(false)),
            Param("backward", .bool, "後ろ向きに置換する（M-- M-%。ポイントから先頭へ尋ねる）", default: .bool(false))
        ]

        func interactive(_ regexp: Bool) -> Interactive {
            { e, prefix, _ in
                let backward = (prefix ?? 0) < 0
                let delimited = (prefix ?? 0) > 0
                let desc = (backward ? "backward " : "") + (delimited ? "word " : "") + (regexp ? "regexp " : "")
                let label = "Query replace" + (desc.isEmpty ? "" : " " + desc.trimmingCharacters(in: .whitespaces))
                if e.currentBuffer.readOnly {
                    e.signal(EditorError("Buffer is read-only: \(e.currentBuffer.name)"))
                    return
                }
                e.readString("\(label): ", history: regexp ? "replace-regexp" : "replace") { from in
                    guard !from.isEmpty else { return }
                    e.startQueryReplaceInteractive(from: from, to: nil, regexp: regexp,
                                                   delimited: delimited, backward: backward)
                }
            }
        }

        for regexp in [false, true] {
            let name = regexp ? "query-replace-regexp" : "query-replace"
            define(name,
                   doc: regexp
                       ? "正規表現の一致を一つずつ確かめながら置き換える（C-M-%。C-u は語の境目に挟まれた一致だけ、M-- は後ろ向き）"
                       : "一致を一つずつ確かめながら置き換える（M-%。領域があれば領域の中だけ。C-u は語の境目に挟まれた一致だけ、M-- は後ろ向き）",
                   params: params, returns: "置き換えた数", returnType: "integer",
                   recordable: false, interactive: interactive(regexp)) { e, a in
                let delimited = a["delimited"]?.boolValue ?? false
                let backward = a["backward"]?.boolValue ?? false
                try e.queryReplaceStart(from: a.string("from"), to: a.string("to"),
                                        regexp: regexp, delimited: delimited, backward: backward,
                                        interactive: false)
                guard let s = e.queryReplace else { return .int(0) }
                let answers = a["answers"]?.stringValue ?? "!"
                let edits: [String] = {
                    if case .list(let arr) = a["edits"] { return arr.compactMap { $0.stringValue } }
                    return []
                }()
                try e.qrReplayAnswers(s, answers: answers, edits: edits)
                return .int(s.pausedForEdit ? s.replaced : e.lastQueryReplaceCount)
            }
        }

        define("query-replace-continue",
               doc: "再帰編集（C-r・C-w）の途中で止まった query-replace の続き（マクロの記録・再生用。answers の r・w で止まった置換を、再帰編集の中のコマンドの後に続ける）",
               params: [
                   Param("answers", .string, "続きの応答の列（query-replace の answers と同じ）"),
                   Param("edits", .list, "応答 e が使う置換する文字列（入れた順に 1 つずつ）", default: .null)
               ],
               returns: "置き換えた数", returnType: "integer", recordable: false) { e, a in
            guard let s = e.queryReplace, s.pausedForEdit else {
                throw EditorError("No query-replace is in progress")
            }
            try e.qrResumeFromEdit(s, interactive: false)
            if s.match == nil {
                e.qrFinish()
                return .int(e.lastQueryReplaceCount)
            }
            let answers = a.string("answers")
            let edits: [String] = {
                if case .list(let arr) = a["edits"] { return arr.compactMap { $0.stringValue } }
                return []
            }()
            try e.qrReplayAnswers(s, answers: answers, edits: edits)
            return .int(s.pausedForEdit ? s.replaced : e.lastQueryReplaceCount)
        }

        // MARK: query-replace の答えのコマンド（21 個）
        define("query-replace-act",
               doc: "query-replace の質問の途中だけ。この一致を置換して次へ（SPC・y・Y。query-replace-map の act）",
               recordable: false) { e, _ in
            try e.qrAct(try e.activeQueryReplace()); return .null
        }
        define("query-replace-skip",
               doc: "query-replace の質問の途中だけ。置換せず次へ（DEL・n・N。query-replace-map の skip）",
               recordable: false) { e, _ in
            try e.qrSkip(try e.activeQueryReplace()); return .null
        }
        define("query-replace-act-and-show",
               doc: "query-replace の質問の途中だけ。置換して、その一致に留まる（,。query-replace-map の act-and-show）",
               recordable: false) { e, _ in
            try e.qrActAndShow(try e.activeQueryReplace()); return .null
        }
        define("query-replace-act-and-exit",
               doc: "query-replace の質問の途中だけ。置換して終わる（.。query-replace-map の act-and-exit）",
               recordable: false) { e, _ in
            try e.qrActAndExit(try e.activeQueryReplace()); return .null
        }
        define("query-replace-automatic",
               doc: "query-replace の質問の途中だけ。残りを全部置換する（!。query-replace-map の automatic）",
               recordable: false) { e, _ in
            try e.qrAutomatic(try e.activeQueryReplace()); return .null
        }
        define("query-replace-backup",
               doc: "query-replace の質問の途中だけ。1 つ前の一致へ戻る（^。query-replace-map の backup）",
               recordable: false) { e, _ in
            try e.qrBackup(try e.activeQueryReplace()); return .null
        }
        define("query-replace-exit",
               doc: "query-replace の質問の途中だけ。置換を終える（RET・C-m・q。query-replace-map の exit）",
               recordable: false) { e, _ in
            e.qrExit(try e.activeQueryReplace()); return .null
        }
        define("query-replace-quit",
               doc: "query-replace の質問の途中だけ。やめる（Quit。C-g・C-]。query-replace-map の quit）",
               recordable: false) { e, _ in
            e.qrQuit(try e.activeQueryReplace()); return .null
        }
        define("query-replace-help",
               doc: "query-replace の質問の途中だけ。答えの一覧をエコー領域に出す（?・C-h・<f1>。query-replace-map の help）",
               recordable: false) { e, _ in
            _ = try e.activeQueryReplace()
            e.message("SPC/y 置換して次・, 置換して留まる・DEL/n 飛ばす・! 残りすべて・. 置換して終わる・^ 戻る・u/U 戻す・e 置換語編集・C-r/C-w 再帰編集・d diff・RET/q 終わる")
            return .null
        }
        define("query-replace-undo",
               doc: "query-replace の質問の途中だけ。直前の置換を取り消して、その一致をもう一度尋ねる（u。query-replace-map の undo）",
               recordable: false) { e, _ in
            e.qrUndo(try e.activeQueryReplace()); return .null
        }
        define("query-replace-undo-all",
               doc: "query-replace の質問の途中だけ。これまでの置換を全部取り消す（U。query-replace-map の undo-all）",
               recordable: false) { e, _ in
            e.qrUndoAll(try e.activeQueryReplace()); return .null
        }
        define("query-replace-edit-replacement",
               doc: "query-replace の質問の途中だけ。置換する文字列をミニバッファで編集し、この一致以降をそれで置換する（e。query-replace-map の edit-replacement）",
               recordable: false) { e, _ in
            e.qrEditReplacementInteractive(try e.activeQueryReplace()); return .null
        }
        define("query-replace-edit-replacement-exact-case",
               doc: "query-replace の質問の途中だけ。置換する文字列をミニバッファで編集し、大文字小文字そのまま置換する（E。query-replace-map の edit-replacement-exact-case）",
               recordable: false) { e, _ in
            e.qrEditReplacementInteractive(try e.activeQueryReplace()); return .null
        }
        define("query-replace-edit",
               doc: "query-replace の質問の途中だけ。再帰編集に入る（C-M-c で質問に戻る）（C-r。query-replace-map の edit）",
               recordable: false) { e, _ in
            e.qrEnterRecursiveEdit(try e.activeQueryReplace(), deleteMatch: false, interactive: true); return .null
        }
        define("query-replace-delete-and-edit",
               doc: "query-replace の質問の途中だけ。この一致を消して再帰編集に入る（C-M-c で質問に戻る。書いた物が置換になる）（C-w。query-replace-map の delete-and-edit）",
               recordable: false) { e, _ in
            e.qrEnterRecursiveEdit(try e.activeQueryReplace(), deleteMatch: true, interactive: true); return .null
        }
        define("query-replace-recenter",
               doc: "query-replace の質問の途中だけ。いまの行を窓の中央・上・下へ（recenter-top-bottom。C-l。query-replace-map の recenter）",
               recordable: false) { e, _ in
            _ = try e.activeQueryReplace()
            e.selectedWindow.recenterRequested = true
            return .null
        }
        define("query-replace-diff",
               doc: "query-replace の質問の途中だけ。これからの置換を diff の形で *Diff* に出す（置換はしない）（d。query-replace-map の diff）",
               recordable: false) { e, _ in
            try e.qrShowDiff(try e.activeQueryReplace()); return .null
        }
        define("query-replace-scroll-up",
               doc: "query-replace の質問の途中だけ。窓を 1 画面分進める（C-v・<next>。query-replace-map の scroll-up）",
               recordable: false) { e, _ in
            _ = try e.activeQueryReplace()
            let w = e.selectedWindow
            e.scrollWindow(w, byRows: max(1, w.visibleLines - 2))
            return .null
        }
        define("query-replace-scroll-down",
               doc: "query-replace の質問の途中だけ。窓を 1 画面分戻す（M-v・<prior>。query-replace-map の scroll-down）",
               recordable: false) { e, _ in
            _ = try e.activeQueryReplace()
            let w = e.selectedWindow
            e.scrollWindow(w, byRows: -max(1, w.visibleLines - 2))
            return .null
        }
        define("query-replace-scroll-other-window",
               doc: "query-replace の質問の途中だけ。ほかの窓を 1 画面分進める（C-M-v・M-<next>。query-replace-map の scroll-other-window）",
               recordable: false) { e, _ in
            _ = try e.activeQueryReplace()
            let ws = e.layout.windows
            guard ws.count >= 2, let i = ws.firstIndex(where: { $0 === e.selectedWindow }) else {
                throw EditorError("No other window to scroll")
            }
            let other = ws[(i + 1) % ws.count]
            e.scrollWindow(other, byRows: max(1, other.visibleLines - 2))
            return .null
        }
        define("query-replace-scroll-other-window-down",
               doc: "query-replace の質問の途中だけ。ほかの窓を 1 画面分戻す（C-M-S-v・M-<prior>。query-replace-map の scroll-other-window-down）",
               recordable: false) { e, _ in
            _ = try e.activeQueryReplace()
            let ws = e.layout.windows
            guard ws.count >= 2, let i = ws.firstIndex(where: { $0 === e.selectedWindow }) else {
                throw EditorError("No other window to scroll")
            }
            let other = ws[(i + 1) % ws.count]
            e.scrollWindow(other, byRows: -max(1, other.visibleLines - 2))
            return .null
        }

        // MARK: 再帰編集（recursive-edit）
        define("exit-recursive-edit",
               doc: "再帰編集の間だけ。再帰編集を終えて、元の操作（query-replace の質問）に戻る（C-M-c）",
               recordable: false) { e, _ in
            guard let st = e.popKeyState(named: "recursive-edit") else {
                throw EditorError("No recursive edit is in progress")
            }
            if let s = st.payload as? QueryReplaceState, e.queryReplace === s {
                try e.qrResumeFromEdit(s, interactive: true)
            }
            return .null
        }
        define("abort-recursive-edit",
               doc: "再帰編集の間だけ。再帰編集を取りやめて、元の操作ごとやめる（C-]）",
               recordable: false) { e, _ in
            guard let st = e.popKeyState(named: "recursive-edit") else {
                throw EditorError("No recursive edit is in progress")
            }
            if let s = st.payload as? QueryReplaceState, e.queryReplace === s {
                e.queryReplace = nil
                e.lastQueryReplaceCount = s.replaced
                if s.emitOnFinish && s.isContinued {
                    e.emit(Invocation("query-replace-continue", ["answers": .string("q")]))
                }
            }
            e.message("Quit")
            return .null
        }
    }
}
