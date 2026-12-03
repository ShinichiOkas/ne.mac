import Foundation
import NemCore
import NemScript
import NemAssist

// docs/spec を書く中で見つかった不具合の直し（2026-11-30）の検査。main.swift から呼ぶ
func fixes1130Tests() {
    // 1. replace-text の all: 行番号は置き換えた後のバッファでの、各置き換えの頭の行
    do {
        let e = fresh()
        let b = e.currentBuffer
        b.setText("a\nX\nb\nX\nc\nX\n")
        let r = try? e.call("replace-text", ["old": "X", "new": "Y\nZ", "all": true])
        check(r == .string("ok: 3 か所（2 行目・5 行目・8 行目）") && b.lineText(4) == "Y" && b.lineText(7) == "Y",
              "replace-text all reports lines in the new buffer when lines grow (\(r?.description ?? "nil"))")
        b.setText("X\nX\nm\nX\nX\n")
        let r2 = try? e.call("replace-text", ["old": "X\nX", "new": "X", "all": true])
        check(r2 == .string("ok: 2 か所（1 行目・3 行目）") && b.string == "X\nm\nX\n",
              "replace-text all reports lines in the new buffer when lines shrink (\(r2?.description ?? "nil"))")
    }

    // 2・7. M-x ai: never のコマンドは call-command の中でも呼べない。一番外の真偽は true/false
    do {
        check(AIAgent.resultText(.bool(true)) == "true" && AIAgent.resultText(.bool(false)) == "false"
              && AIAgent.resultText(.null) == "ok" && AIAgent.resultText(.int(3)) == "3"
              && AIAgent.resultText(.string("s")) == "s" && AIAgent.resultText(.list([.bool(true)])) == "[true]",
              "AI tool result text is the same as nem-mcp (true/false, null is ok)")
        let e = makeEditor()
        Assistant.install(on: e)
        var quitAsked = false
        e.define("test-bool-true", doc: "test", returns: "真") { _, _ in .bool(true) }
        e.define("test-bool-false", doc: "test", returns: "偽") { _, _ in .bool(false) }
        func call(_ name: String, _ args: [String: Any]) -> [String: Any] { ["function": ["name": name, "arguments": args]] }
        var script: [[String: Any]] = [
            ["message": ["role": "assistant", "content": "", "tool_calls": [
                call("call-command", ["name": "save-buffers-kill-terminal"]),
                call("call-command", ["name": "llm-set-api-key", "args": ["provider": "openai", "key": "sk-x"]]),
                call("save-buffers-kill-terminal", [:]),
                call("call-command", ["name": "test-bool-true"]),
                call("call-command", ["name": "test-bool-false"]),
            ]]],
            ["message": ["role": "assistant", "content": "done"]],
        ]
        var requests: [[String: Any]] = []
        let fake: (URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void = { req, done in
            requests.append((try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any] ?? [:])
            let r = script.isEmpty ? ["message": ["role": "assistant", "content": "?"]] : script.removeFirst()
            DispatchQueue.main.async { done(.success(r)) }
        }
        e.quitHandler = { quitAsked = true }
        let ag = try? Assistant.startAgent(e, task: "t", provider: "ollama", model: "fake", transport: fake)
        wait({ ag?.finished ?? true }, 10)
        let msgs = (requests.last?["messages"] as? [[String: Any]] ?? []).filter { $0["role"] as? String == "tool" }.map { $0["content"] as? String ?? "" }
        check(msgs.count == 5, "5 tool results (\(msgs))")
        if msgs.count == 5 {
            check(msgs[0] == "ERROR: save-buffers-kill-terminal は AI のツールからは呼べません"
                  && msgs[1] == "ERROR: llm-set-api-key は AI のツールからは呼べません"
                  && msgs[2] == "ERROR: save-buffers-kill-terminal は AI のツールからは呼べません",
                  "never commands refused for the AI, also inside call-command (\(msgs.prefix(3)))")
            check(msgs[3] == "true" && msgs[4] == "false", "top-level booleans are true/false for the AI (\(msgs[3]) \(msgs[4]))")
        }
        check(!quitAsked, "AI could not quit nem")
        let tools = (requests.first?["tools"] as? [[String: Any]])?.compactMap { ($0["function"] as? [String: Any])?["name"] as? String } ?? []
        check(!tools.contains { RemoteServer.neverCommands.contains($0) }, "never commands are not offered as AI tools")
    }

    // 3. search-* は前置引数を count に、scroll-* は lines に
    do {
        let e = fresh()
        e.currentBuffer.setText("foo foo foo bar")
        e.point = 0
        e.feedKeys("C-x (")
        e.run("search-forward", prefix: 2); e.insertText("foo"); e.feedKeys("RET")
        check(e.point == 7, "C-u 2 M-x search-forward goes to the 2nd match (\(e.point))")
        e.run("re-search-backward", prefix: 2); e.insertText("fo+"); e.feedKeys("RET")
        check(e.point == 0, "C-u 2 M-x re-search-backward goes back 2 matches (\(e.point))")
        e.run("search-backward", prefix: -1); e.insertText("foo"); e.feedKeys("RET")
        check(e.point == 3, "negative prefix searches the other way (\(e.point))")
        e.run("scroll-up-command", prefix: 3)
        e.run("scroll-down-command", prefix: 2)
        e.feedKeys("C-x )")
        check(e.lastMacro == [Invocation("search-forward", ["string": "foo", "count": 2]),
                              Invocation("re-search-backward", ["regexp": "fo+", "count": 2]),
                              Invocation("search-backward", ["string": "foo", "count": -1]),
                              Invocation("scroll-up-command", ["lines": 3]),
                              Invocation("scroll-down-command", ["lines": 2])],
              "prefix arguments are recorded as count / lines (\(e.lastMacro.map(\.description)))")
        e.feedKeys("C-x (")
        e.run("scroll-up-command", prefix: nil)
        e.feedKeys("C-x )")
        check(e.lastMacro == [Invocation("scroll-up-command")], "no prefix: lines is left out (\(e.lastMacro.map(\.description)))")
    }

    // 4. revert-buffer は set-buffer-file-coding-system の指定を保つ
    do {
        let e = fresh()
        let path = NSTemporaryDirectory() + "nem-revert-coding-\(getpid()).txt"
        try? "abc\n".write(toFile: path, atomically: true, encoding: .utf8)
        _ = try? e.call("find-file", ["path": .string(path)])
        func name() -> String {
            if case .object(let o)? = try? e.call("describe-coding-system") { return o["name"]?.stringValue ?? "?" }
            return "?"
        }
        check(name() == "utf-8-unix", "detected utf-8-unix")
        _ = try? e.call("set-buffer-file-coding-system", ["coding": "cp932-dos"])
        _ = try? e.call("revert-buffer")
        check(name() == "cp932-dos" && e.currentBuffer.string == "abc\n", "revert-buffer keeps the explicit saving coding (\(name()))")
        e.point = 0
        _ = try? e.call("insert", ["text": "d"])
        _ = try? e.call("save-buffer")
        let saved = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
        check(saved == Data("dabc\r\n".utf8), "saved with the explicit coding after revert (\(String(decoding: saved, as: UTF8.self).debugDescription))")
        try? "xyz\n".write(toFile: path, atomically: true, encoding: .utf8)
        _ = try? e.call("revert-buffer-with-coding-system", ["coding": "utf-8"])
        check(name() == "utf-8-unix", "revert-buffer-with-coding-system drops the explicit saving coding (\(name()))")
        _ = try? e.call("revert-buffer")
        check(name() == "utf-8-unix", "and revert-buffer keeps detecting (\(name()))")
        try? FileManager.default.removeItem(atPath: path)
    }

    // 5. isearch で向きを替えた記録は、再生して同じ位置に着く
    do {
        let e = fresh()
        e.currentBuffer.setText("x foo y foo z foo")
        func record(_ keys: String, from: Int = 0) -> (Int, [Invocation], Int) {
            e.point = from
            e.feedKeys("C-x (")
            e.feedKeys(keys)
            e.feedKeys("C-x )")
            let at = e.point
            e.point = from
            _ = try? e.call("call-last-kbd-macro")
            return (at, e.lastMacro, e.point)
        }
        let (a1, m1, r1) = record("C-s f o o C-s C-r RET")
        // 2 つの呼び出しで再生すると、マークは 2 つ目の検索の前の位置（11）になる（対話の isearch は始めた位置 0。commands.md §9.3 に書いた違い）
        check(e.currentBuffer.mark?.position == 11, "two-call replay leaves the mark before the 2nd search (\(e.currentBuffer.mark?.position ?? -1))")
        check(a1 == 8 && r1 == a1 && m1 == [Invocation("search-forward", ["string": "foo", "count": 2]), Invocation("search-backward", ["string": "foo"])],
              "C-s foo C-s C-r replays to the same place (\(a1) \(r1) \(m1.map(\.description)))")
        let (a2, m2, r2) = record("C-s f o o C-s RET")
        check(a2 == 11 && r2 == a2 && m2 == [Invocation("search-forward", ["string": "foo", "count": 2])],
              "C-s foo C-s records count 2 (\(m2.map(\.description)))")
        let (a3, m3, r3) = record("C-r f o o C-r C-s RET", from: 17)
        check(a3 == 11 && r3 == a3 && m3 == [Invocation("search-backward", ["string": "foo", "count": 2]), Invocation("search-forward", ["string": "foo"])],
              "C-r foo C-r C-s replays to the same place (\(a3) \(r3) \(m3.map(\.description)))")
        let (a4, m4, r4) = record("C-s f o o C-s C-s C-r C-r RET")
        check(r4 == a4 && a4 == 8 && m4 == [Invocation("search-forward", ["string": "foo", "count": 2]), Invocation("search-backward", ["string": "foo"])],
              "back and forth replays to the same place (\(a4) \(r4) \(m4.map(\.description)))")
        let (a5, m5, r5) = record("C-M-s f o + C-s C-r RET")
        check(r5 == a5 && a5 == 8 && m5.map(\.name) == ["re-search-forward", "re-search-backward"],
              "regexp isearch direction change replays (\(a5) \(r5) \(m5.map(\.description)))")
    }

    // 6. query-replace の最後の一致を y で置き換えるとポイントはその後ろ
    do {
        let e = fresh()
        e.currentBuffer.setText("a b a c")
        e.point = 0
        _ = try? e.call("query-replace", ["from": "a", "to": "XY", "answers": "yy"])
        check(e.currentBuffer.string == "XY b XY c" && e.point == 7, "y on the last match leaves point after it (\(e.point))")
        e.currentBuffer.setText("a b a c")
        e.point = 0
        _ = try? e.call("query-replace", ["from": "a", "to": "XY", "answers": "yn"])
        check(e.currentBuffer.string == "XY b a c" && e.point == 6, "n on the last match leaves point after it (\(e.point))")
    }

    // 8. where-is は、いまのバッファで実際に効くキーだけ
    do {
        let e = fresh()
        check((try? e.call("where-is", ["name": "isearch-forward"])) == .string("C-s"), "where-is isearch-forward")
        let m = MinorMode(name: "test-shadow-mode", lighter: " TS")
        m.keymap.bind("C-s", "save-buffer")
        m.keymap.bind("C-c t", "test-only-in-minor")
        e.define("test-only-in-minor", doc: "test") { _, _ in .null }
        e.defineMinorMode(m)
        check((try? e.call("where-is", ["name": "test-only-in-minor"])) == .null, "minor mode key not active is not shown")
        try? e.setMinorMode(e.currentBuffer, "test-shadow-mode", true)
        check((try? e.call("where-is", ["name": "test-only-in-minor"])) == .string("C-c t"), "active minor mode key is shown")
        check((try? e.call("where-is", ["name": "isearch-forward"])) == .null, "shadowed global key is not shown")
        check((try? e.call("where-is", ["name": "save-buffer"])) == .string("C-s"), "minor mode key comes first")
        // 対話（<f1> w）でも、問いを閉じた後のいまのバッファで引く
        e.feedKeys("<f1> w"); e.insertText("isearch-forward"); e.feedKeys("RET")
        check(e.echo == "isearch-forward is not on any key", "<f1> w sees the minor mode (\(e.echo))")
        e.feedKeys("<f1> w"); e.insertText("test-only-in-minor"); e.feedKeys("RET")
        check(e.echo == "test-only-in-minor is on C-c t", "<f1> w shows the minor mode key (\(e.echo))")
        // 前置きを上位がコマンドに取ると、その下の列は効かない（C-x を取れば C-x C-f も隠れる）
        let p = MinorMode(name: "test-prefix-shadow-mode", lighter: " TP")
        p.keymap.bind("C-x", "test-only-in-minor")
        e.defineMinorMode(p)
        check((try? e.call("where-is", ["name": "find-file"])) == .string("C-x C-f"), "find-file on C-x C-f")
        try? e.setMinorMode(e.currentBuffer, "test-prefix-shadow-mode", true)
        check((try? e.call("where-is", ["name": "find-file"])) == .null, "prefix taken as a command hides C-x C-f")
        try? e.setMinorMode(e.currentBuffer, "test-prefix-shadow-mode", false)
        let doc = (try? e.call("describe-command", ["name": "isearch-forward"]))?.stringValue ?? ""
        check(!doc.contains("キー:"), "describe-command does not show the shadowed key")
        try? e.setMinorMode(e.currentBuffer, "test-shadow-mode", false)
        check((try? e.call("where-is", ["name": "exit-minibuffer"])) == .null, "minibuffer keys are not shown outside the minibuffer")
        e.feedKeys("M-x")
        let inMini = try? e.call("where-is", ["name": "exit-minibuffer"])
        check(inMini == .string("C-j"), "minibuffer keys are shown in the minibuffer (\(inMini?.description ?? "nil"))")
        e.feedKeys("C-g")
    }

    // 9. 外の口・call から call-last-kbd-macro を呼んでも「e で繰り返す」待ちを立てない
    do {
        let e = fresh()
        e.feedKeys("C-x (")
        e.insertText("ab")
        e.feedKeys("C-x )")
        _ = try? e.call("call-last-kbd-macro")
        e.insertText("e")
        check(e.currentBuffer.string == "ababe", "called (not interactive) macro does not arm e (\(e.currentBuffer.string))")
        e.feedKeys("C-x e")
        e.insertText("e")
        check(e.currentBuffer.string == "ababeabab", "interactive C-x e still arms e (\(e.currentBuffer.string))")
    }
}
