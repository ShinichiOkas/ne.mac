import Foundation

/// 置換の対話（M-% / C-M-%）の状態
public struct QueryReplaceState {
    public var from: String
    public var to: String
    public var regexp: Bool
    /// いまの一致（文字の番号）
    public var match: Range<Int>?
    /// 置換する範囲の終わり（領域があれば領域の終わり）
    var end: Marker
    /// 「,」で置き換えたが、まだ次へ動いていない
    var replacedHere = false
    /// 応答の記録（y n ! . , ^ q）。マクロ・ツールではこの列で再生する（AD-2）
    var answers = ""
    var replaced = 0
    /// 「^」で戻るための、通った一致の頭
    var history: [Int] = []
    /// 終えたときに記録の口へ流す（対話のときだけ。構造化の呼び出しは呼び出し自体が記録される）
    var emitOnFinish = true
}

extension Editor {
    // MARK: - 探す・置き換える

    /// from 以降の次の一致（範囲の終わりまで）
    func qrFind(_ s: QueryReplaceState, from: Int) throws -> Range<Int>? {
        let b = currentBuffer
        guard from <= s.end.position else { return nil }
        if s.regexp {
            let re = try Editor.compileRegex(s.from)
            let t = RegexText(b.chars)
            guard let m = Editor.findRegex(re, in: t, from: from, forward: true, limit: 0..<s.end.position) else { return nil }
            var r = t.range(m.range)
            if r.isEmpty {
                // 空の一致は置き換えない（次の文字から探し直す）
                guard r.lowerBound < s.end.position else { return nil }
                guard let m2 = Editor.findRegex(re, in: t, from: r.lowerBound + 1, forward: true, limit: 0..<s.end.position)
                else { return nil }
                r = t.range(m2.range)
                if r.isEmpty { return nil }
            }
            return r
        }
        guard let r = Editor.find(Array(s.from), in: b.chars, from: from, forward: true), r.upperBound <= s.end.position
        else { return nil }
        return r
    }

    /// いまの一致を置き換える。置き換えた後の位置を返す
    func qrReplace(_ s: inout QueryReplaceState) throws -> Int {
        guard let r = s.match else { return point }
        let b = currentBuffer
        var new = s.to
        if s.regexp {
            // 置換の書き方も ICU（$1・$0）
            let re = try Editor.compileRegex(s.from)
            let t = RegexText(b.chars)
            if let m = re.firstMatch(in: t.string, options: [.anchored, .withTransparentBounds], range: t.nsRange(r)) {
                new = re.replacementString(for: m, in: t.string, offset: 0, template: s.to)
            }
        }
        b.delete(r)
        b.insert(new, at: r.lowerBound)
        s.replaced += 1
        s.match = r.lowerBound..<(r.lowerBound + new.count)
        return r.lowerBound + new.count
    }

    // MARK: - 対話

    func queryReplaceStart(from: String, to: String, regexp: Bool, interactive: Bool = true) throws {
        let b = currentBuffer
        // 領域が有効（強調されている）ときだけ、その中に限る
        let range = (b.markActive ? regionRange() : nil) ?? point..<b.count
        b.markActive = false
        var s = QueryReplaceState(from: from, to: to, regexp: regexp, end: b.makeMarker(range.upperBound, advancesOnInsert: true))
        s.emitOnFinish = interactive
        lastQueryReplaceCount = 0
        if regexp { _ = try Editor.compileRegex(from) }
        s.match = try qrFind(s, from: range.lowerBound)
        guard let m = s.match else { message("Replaced 0 occurrences"); return }
        point = m.upperBound
        queryReplace = s
        qrEcho()
    }

    func qrEcho() {
        guard let s = queryReplace else { return }
        message("Query replacing \(s.regexp ? "regexp " : "")\(s.from) with \(s.to): (? for help)")
    }

    /// 次の一致へ。無ければ終える
    func qrAdvance(from: Int) throws {
        guard var s = queryReplace else { return }
        if let m = s.match { s.history.append(m.lowerBound) }
        s.replacedHere = false
        s.match = try qrFind(s, from: from)
        queryReplace = s
        if let m = s.match { point = m.upperBound; qrEcho() } else { qrFinish() }
    }

    func qrFinish() {
        guard let s = queryReplace else { return }
        queryReplace = nil
        lastQueryReplaceCount = s.replaced
        // 記録の口へは、応答の列ごと 1 つの呼び出しとして流す（再生できる形・AD-2）
        if s.emitOnFinish { emit(Invocation(s.regexp ? "query-replace-regexp" : "query-replace",
                        ["from": .string(s.from), "to": .string(s.to), "answers": .string(s.answers)])) }
        message("Replaced \(s.replaced) occurrence\(s.replaced == 1 ? "" : "s")")
    }

    /// 対話中の応答。処理したら true（知らないキーは置換を抜けて通常の処理へ）
    func queryReplaceHandle(_ key: String) -> Bool {
        guard var s = queryReplace else { return false }
        do {
            switch key {
            case "SPC", " ", "y":
                s.answers += "y"
                let p = s.replacedHere ? (s.match?.upperBound ?? point) : try qrReplace(&s)
                // 置き換えた文字列の後ろへ（次の一致が無くて終えたときもそこに残る。Emacs と同じ。2026-11-30 に直した）
                point = p
                queryReplace = s
                try qrAdvance(from: p)
            case ",":
                s.answers += ","
                if !s.replacedHere { point = try qrReplace(&s); s.replacedHere = true }
                queryReplace = s
                message("Query replacing \(s.from) with \(s.to): (replaced — SPC for next)")
            case "DEL", "n":
                s.answers += "n"
                queryReplace = s
                try qrAdvance(from: s.match?.upperBound ?? point)
            case "!":
                s.answers += "!"
                if !s.replacedHere { _ = try qrReplace(&s) }
                var p = s.match?.upperBound ?? point
                s.replacedHere = false
                while let m = try qrFind(s, from: p) {
                    s.match = m
                    p = try qrReplace(&s)
                }
                point = p
                queryReplace = s
                qrFinish()
            case ".":
                s.answers += "."
                if !s.replacedHere { point = try qrReplace(&s) }
                queryReplace = s
                qrFinish()
            case "^":
                guard let prev = s.history.popLast() else { beepHandler?(); return true }
                s.answers += "^"
                s.match = try qrFind(s, from: prev)
                s.replacedHere = false
                if let m = s.match { point = m.upperBound }
                queryReplace = s
                qrEcho()
            case "RET", "q":
                s.answers += "q"
                queryReplace = s
                qrFinish()
            case "C-g":
                queryReplace = nil
                message("Quit")
            case "?":
                message("SPC/y 置換して次・, 置換して留まる・DEL/n 飛ばす・! 残りすべて・. 置換して終わる・^ 戻る・RET/q 終わる")
            default:
                if key.count == 1 { beepHandler?(); return true }
                qrFinish()
                return false
            }
        } catch {
            queryReplace = nil
            signal(error as? EditorError ?? EditorError("\(error)"))
        }
        return true
    }

    // MARK: - コマンド

    func registerQueryReplace() {
        let params = [Param("from", .string, "探す文字列（regexp では ICU の正規表現）"),
                      Param("to", .string, "置き換える文字列（regexp では $1・$0 が使える）"),
                      Param("answers", .string, "応答の列（y 置換・n 飛ばす・! 残りすべて・. 置換して終わる・, 置換して留まる・^ 戻る・q 終わる）。省略で !（すべて）", default: .null)]
        func interactive(_ regexp: Bool) -> Interactive {
            { e, _, proceed in
                let label = regexp ? "Query replace regexp" : "Query replace"
                let name = regexp ? "query-replace-regexp" : "query-replace"
                // Emacs と同じく、読み取り専用なら尋ねる前に拒む（2026-11-29）
                if e.currentBuffer.readOnly { e.signal(EditorError("Buffer is read-only: \(e.currentBuffer.name)")); return }
                e.readString("\(label): ", history: regexp ? "replace-regexp" : "replace") { from in
                    guard !from.isEmpty else { return }
                    e.readString("\(label) \(from) with: ", history: regexp ? "replace-regexp" : "replace") { to in
                        // 始まりはコマンドの実行（execute と同じ前後の処理）を通す: 読み取り専用の検査・取り消しの区切り・直前のコマンド。
                        // 応答のキー（y・n・!）はこの後で受けるが、取り消しは対話の全体で 1 回（Emacs と同じ）。
                        // 記録の口へは終えたときに応答の列ごと流す（qrFinish）ので、ここでは記録しない（2026-11-29 に直した）
                        guard let c = e.commands[name] else { return }
                        do {
                            _ = try e.perform(c, Args(["from": .string(from), "to": .string(to)]), interactive: true, record: false) {
                                try e.queryReplaceStart(from: from, to: to, regexp: regexp); return .null
                            }
                        } catch { e.signal(error as? EditorError ?? EditorError("\(error)")) }
                    }
                }
            }
        }
        for regexp in [false, true] {
            let name = regexp ? "query-replace-regexp" : "query-replace"
            define(name, doc: regexp ? "正規表現の一致を一つずつ確かめながら置き換える（C-M-%）"
                                     : "一致を一つずつ確かめながら置き換える（M-%。領域があれば領域の中だけ）",
                   params: params, returns: "置き換えた数", recordable: false, interactive: interactive(regexp)) { e, a in
                // 構造化の呼び出し・マクロの再生: 応答の列を流す
                try e.queryReplaceStart(from: a.string("from"), to: a.string("to"), regexp: regexp, interactive: false)
                for ch in a["answers"]?.stringValue ?? "!" {
                    guard e.queryReplace != nil else { break }
                    _ = e.queryReplaceHandle(String(ch))
                }
                if e.queryReplace != nil { e.qrFinish() }
                return .int(e.lastQueryReplaceCount)
            }
        }
        globalMap.bind("M-%", "query-replace")
        globalMap.bind("C-M-%", "query-replace-regexp")
    }
}
