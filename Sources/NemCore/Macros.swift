import Foundation

// キーボードマクロ（Survival Card・AD-2）: キー列ではなく {コマンド名, 解決済みの引数} の列で記録する。
// AI のツールコールと同じ形なので、マクロは JSON で見られ、名前を付ければそのままコマンド（ツール）になる。

extension Editor {
    /// 記録の口（対話で実行されたコマンド・isearch や query-replace の結果）
    func record(_ inv: Invocation) {
        if definingMacro != nil && !executingMacro { appendToMacro(inv) }
        invocationObserver?(inv)
    }

    /// 続けて打った文字は 1 つの self-insert-command にまとめる（見やすく、再生も速い）
    func appendToMacro(_ inv: Invocation) {
        guard var m = definingMacro else { return }
        if inv.name == "self-insert-command", let last = m.last, last.name == "self-insert-command",
           (inv.args["count"]?.intValue ?? 1) == 1, (last.args["count"]?.intValue ?? 1) == 1,
           let a = last.args["text"]?.stringValue, let b = inv.args["text"]?.stringValue {
            m[m.count - 1] = Invocation("self-insert-command", ["text": .string(a + b)])
        } else {
            m.append(inv)
        }
        definingMacro = m
    }

    public var isDefiningMacro: Bool { definingMacro != nil }

    /// マクロを n 回流す（0 なら誤りが出るまで）。誤りで止める
    func executeMacro(_ m: [Invocation], times n: Int) throws {
        guard !m.isEmpty else { throw EditorError("No kbd macro has been defined") }
        let saved = executingMacro
        executingMacro = true
        defer { executingMacro = saved }
        var i = 0
        while n <= 0 ? i < 100_000 : i < n {
            do {
                // 再生は対話で打ったのと同じに扱う（検索のマークなど。Emacs のマクロはキーを打ち直す）
                for inv in m { try callReplaying(inv) }
            } catch {
                if n <= 0 { break }
                throw error
            }
            i += 1
        }
    }

    func registerMacroCommands() {
        define("start-kbd-macro", doc: "キーボードマクロの記録を始める（C-x (。append が真なら直前のマクロに足す・C-u C-x (）",
               params: [Param("append", .bool, "直前のマクロの後ろに足す", default: .bool(false))], recordable: false,
               interactive: { _, prefix, proceed in proceed(prefix != nil ? ["append": .bool(true)] : [:]) }) { e, a in
            if e.definingMacro != nil { throw EditorError("Already defining keyboard macro") }
            let append = a["append"]?.boolValue ?? false
            e.definingMacro = append ? e.lastMacro : []
            e.message(append ? "Appending to kbd macro..." : "Defining kbd macro...")
            return .null
        }
        define("end-kbd-macro", doc: "キーボードマクロの記録を終える（C-x )）", returns: "記録したコマンドの数",
               recordable: false) { e, _ in
            guard let m = e.definingMacro else { throw EditorError("Not defining kbd macro") }
            e.definingMacro = nil
            e.lastMacro = m
            e.message("Keyboard macro defined")
            return .int(m.count)
        }
        define("call-last-kbd-macro", doc: "最後に記録したマクロを count 回流す（C-x e。続けて e で繰り返す。C-u 0 で誤りが出るまで）",
               params: [Param.count], recordable: false) { e, a in
            if e.definingMacro != nil { throw EditorError("Can't execute anonymous macro while defining one") }
            _ = e.popKeyState(named: "kmacro-repeat")
            let callKeys = e.lastCommandKeys
            let prevEcho = e.echo
            e.echo = ""
            try e.executeMacro(e.lastMacro, times: a.count)
            // 繰り返しのキー状態（ad1-commands §5.1・#78・#104）:
            // 対話（キー列 2 打以上、または kmacro-repeat からの繰り返し）かつ引数なし／正の数のときだけ積む
            if e.calledInteractively && a.count > 0 && callKeys.count >= 2, let rk = callKeys.last {
                e.pushKmacroRepeatState(repeatKey: rk)
                if e.echo.isEmpty {
                    e.message("(Type \(rk) to repeat macro)")
                }
            } else if e.echo.isEmpty && !prevEcho.isEmpty && a.count <= 0 {
                // 何もしない
            }
            return .null
        }
        define("kmacro-start-or-end", doc: "記録していなければ始め、記録中なら終える（F3・F4 の口）", recordable: false) { e, _ in
            _ = try e.call(e.definingMacro == nil ? "start-kbd-macro" : "end-kbd-macro")
            return .null
        }
        define("kmacro-end-or-call-macro", doc: "記録中なら終え、そうでなければ最後のマクロを流す（F4）",
               params: [Param.count], recordable: false) { e, a in
            let callKeys = e.lastCommandKeys
            if e.definingMacro != nil {
                _ = try e.call("end-kbd-macro")
                if e.calledInteractively && callKeys.count >= 2, let rk = callKeys.last, !e.lastMacro.isEmpty {
                    e.pushKmacroRepeatState(repeatKey: rk)
                }
                return .null
            }
            _ = e.popKeyState(named: "kmacro-repeat")
            e.echo = ""
            try e.executeMacro(e.lastMacro, times: a.count)
            if e.calledInteractively && a.count > 0 && callKeys.count >= 2, let rk = callKeys.last {
                e.pushKmacroRepeatState(repeatKey: rk)
                if e.echo.isEmpty {
                    e.message("(Type \(rk) to repeat macro)")
                }
            }
            return .null
        }
        define("name-last-kbd-macro", doc: "最後のマクロに名前を付けてコマンドにする（M-x で呼べ、AI のツールにもなる）",
               params: [Param("name", .string, "コマンド名")], recordable: false,
               interactive: ask("name", { _ in "Name for last kbd macro: " })) { e, a in
            let name = a.string("name").trimmingCharacters(in: .whitespaces)
            guard !e.lastMacro.isEmpty else { throw EditorError("No kbd macro has been defined") }
            guard !name.isEmpty, !name.contains(" ") else { throw EditorError("名前に空白は使えません: \(name)") }
            if let c = e.commands[name], !e.namedMacros.keys.contains(name), c.implemented {
                throw EditorError("\(name) は既にあるコマンドです")
            }
            e.defineNamedMacro(name, e.lastMacro)
            e.saveNamedMacros()
            e.message("Macro named \(name)\(e.macrosFile == nil ? "" : "（保存しました）")")
            return .null
        }
        define("kbd-macro-contents", doc: "最後のマクロ（または name のマクロ）の中身を返す。AI のツールコールと同じ形",
               params: [Param("name", .string, "名前を付けたマクロ（省略で最後のマクロ）", default: .null)],
               returns: "[{name, args}]", recordable: false) { e, a in
            let m = try a["name"]?.stringValue.map { n -> [Invocation] in
                guard let x = e.namedMacros[n] else { throw EditorError("そのマクロはありません: \(n)") }
                return x
            } ?? e.lastMacro
            return .list(m.map { .object(["name": .string($0.name), "args": .object($0.args)]) })
        }
        define("describe-kbd-macro", doc: "最後のマクロの中身を *Help* に出す（コマンドと引数の列）", recordable: false) { e, _ in
            guard !e.lastMacro.isEmpty else { throw EditorError("No kbd macro has been defined") }
            var t = "最後のキーボードマクロ（\(e.lastMacro.count) 個のコマンド。AI のツールコールと同じ形・AD-2）\n\n"
            for (i, inv) in e.lastMacro.enumerated() { t += "\(i + 1). \(inv.description)\n" }
            t += "\nM-x name-last-kbd-macro で名前を付けるとコマンドになる。\n"
            e.showHelp(t); return .null
        }
    }
}
