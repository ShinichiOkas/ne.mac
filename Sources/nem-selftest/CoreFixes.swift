import Foundation
import NemCore
import NemScript

// 中核の不具合の直し（2026-11-29。docs/spec の concepts・commands・keys・options-modes の「気になる点」）の検査。main.swift から呼ぶ
func coreFixTests() {
    // 1. 読み取り専用の検査を一か所に（execute の見張り）: 名前の一覧に無いコマンドも書き換えを戻して拒む
    do {
        let e = fresh()
        let js = Scripting(editor: e)
        let b = e.currentBuffer
        b.setText("alpha beta\n// gamma\n")
        e.point = 0
        _ = try? e.call("kill-ring-save") // 何も無い（誤り）でもよい
        b.mark = b.makeMarker(5); _ = try? e.call("kill-ring-save"); e.point = 0
        b.readOnly = true
        let tick = b.changeTick
        for (name, args) in [("yank-pop", [:]), ("insert-register", ["register": Value.string("a")]), ("fill-paragraph", [:]),
                             ("comment-line", [:]), ("comment-dwim", [:]), ("dabbrev-expand", [:]),
                             ("query-replace", ["from": Value.string("alpha"), "to": Value.string("X")])] as [(String, [String: Value])] {
            var msg = ""
            do { _ = try e.call(name, args) } catch let err as EditorError { msg = err.message } catch {}
            check(b.string == "alpha beta\n// gamma\n" && msg.hasPrefix("Buffer is read-only"), "\(name) refused in a read-only buffer (\(msg))")
        }
        // JS で定義したコマンド（一覧に無い）: 直接書き換えても、書き換えを戻して誤りにする
        _ = js.evaluate("nem.defineCommand('js-writer', function(){ nem.insert('JS'); })")
        e.run("js-writer")
        check(b.string == "alpha beta\n// gamma\n" && e.echo.hasPrefix("Buffer is read-only"), "JS command refused in a read-only buffer (\(e.echo))")
        // 書き換えた途中で戻しても、目印（ポイント）は元の位置
        check(e.point == 0, "point restored after refused write (\(e.point))")
        // 一覧に無い Swift のコマンドで、直接書き換えるもの
        e.define("test-raw-write", doc: "test") { e, _ in e.currentBuffer.insert("Z", at: 0); return .null }
        check((try? e.call("test-raw-write")) == nil && b.string == "alpha beta\n// gamma\n", "raw write refused and rolled back")
        // 内側で拒まれた誤りを外側が飲み込んでも、外側は誤りにならない（内側が戻した）
        e.define("test-swallow", doc: "test") { e, _ in _ = try? e.call("test-raw-write"); return .string("ok") }
        check((try? e.call("test-swallow")) == .string("ok"), "inner refusal swallowed by outer is not re-raised")
        // 正当な経路: nem.setBufferText（readOnly を一時的に外す）・withInhibitReadOnly
        _ = js.evaluate("nem.defineCommand('js-draw', function(){ nem.setBufferText('\(b.name)', 'drawn'); })")
        e.message("")
        e.run("js-draw")
        check(b.string == "drawn" && !e.echo.hasPrefix("Buffer is read-only"), "nem.setBufferText may redraw a read-only buffer (\(e.echo))")
        e.define("test-inhibit", doc: "test") { e, _ in e.currentBuffer.withInhibitReadOnly { e.currentBuffer.insert("!", at: 0) }; return .null }
        check((try? e.call("test-inhibit")) != nil && b.string == "!drawn", "withInhibitReadOnly may write")
        check(b.changeTick != tick, "changeTick moved")
        b.readOnly = false
        check((try? e.call("test-raw-write")) != nil && b.string == "Z!drawn", "writable buffer is not guarded")
    }
    // special-mode の表示の書き換え（Dired の印・*Help* の生成）は壊さない
    do {
        let e = fresh()
        let dir = NSTemporaryDirectory() + "nem-corefix-\(getpid())"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: dir + "/a.txt", contents: Data("a".utf8))
        _ = try? e.call("dired", ["directory": .string(dir)])
        let d = e.currentBuffer
        let row = (0..<d.lineCount).first { d.lineText($0).hasSuffix("a.txt") } ?? 0
        e.point = d.lineStart(row)
        e.feedKeys("d")
        check(d.readOnly && d.lineText(row).hasPrefix("D"), "dired d still flags in a read-only buffer (\(d.lineText(row)) / \(e.echo))")
        e.feedKeys("u")
        _ = try? e.call("switch-to-buffer", ["name": .string(d.name)])
        e.feedKeys("<f1> x"); e.insertText("forward-char"); e.feedKeys("RET")
        check(e.buffer(named: "*Help*")?.string.contains("forward-char") == true && !e.echo.hasPrefix("Buffer is read-only"), "*Help* is generated from a read-only buffer")
        try? FileManager.default.removeItem(atPath: dir)
    }
    // 2. 対話の query-replace: 取り消しの区切り・読み取り専用
    do {
        let e = fresh()
        let b = e.currentBuffer
        b.setText("foo foo\n"); e.point = 8
        e.insertText("x")
        e.point = 0
        e.feedKeys("M-%"); e.insertText("foo"); e.feedKeys("RET"); e.insertText("bar"); e.feedKeys("RET")
        e.feedKeys("y y")
        check(b.string == "bar bar\nx", "interactive query-replace replaced (\(b.string.debugDescription))")
        // query-replace の undo 粒度は一致ごとに 1 つ（ad1-commands §11）
        e.feedKeys("C-/")
        check(b.string == "bar foo\nx", "first undo reverts last replacement (\(b.string.debugDescription))")
        e.feedKeys("C-/")
        check(b.string == "foo foo\nx", "second undo reverts first replacement (\(b.string.debugDescription))")
        b.readOnly = true
        e.feedKeys("M-%")
        check(!e.minibufferActive && e.echo.hasPrefix("Buffer is read-only"), "M-% in a read-only buffer is refused before asking (\(e.echo))")
    }
    // 3. count: 負は逆向き（kill-word・検索）、意味の無いものは誤り（self-insert・newline・open-line）
    do {
        let e = fresh()
        let b = e.currentBuffer
        b.setText("one two three"); e.point = 7
        _ = try? e.call("kill-word", ["count": -1])
        check(b.string == "one  three" && e.killRing.last == "two", "kill-word -1 kills backward (\(b.string.debugDescription))")
        b.setText("one two three"); e.point = 4
        _ = try? e.call("backward-kill-word", ["count": -1])
        check(b.string == "one  three", "backward-kill-word -1 kills forward (\(b.string.debugDescription))")
        b.setText("ab ab ab"); e.point = 8
        check((try? e.call("search-forward", ["string": "ab", "count": -2])) == .int(3), "search-forward -2 searches backward")
        e.point = 0
        check((try? e.call("re-search-backward", ["regexp": "a.", "count": -3])) == .int(8), "re-search-backward -3 searches forward")
        e.point = 2
        check((try? e.call("search-forward", ["string": "ab", "count": 0])) == .int(2), "search count 0 does not move")
        b.setText("")
        check((try? e.call("self-insert-command", ["text": "a", "count": -1])) == nil && b.string.isEmpty, "self-insert negative is an error")
        check((try? e.call("newline", ["count": -1])) == nil, "newline negative is an error")
        check((try? e.call("open-line", ["count": -2])) == nil, "open-line negative is an error")
        check((try? e.call("newline", ["count": 0])) != nil && b.string.isEmpty, "newline 0 inserts nothing")
    }
    // 4. 検索のマーク: 対話で呼んだときだけ置く（search-* も re-search-* も同じ規則）
    do {
        let e = fresh()
        let b = e.currentBuffer
        b.setText("xx find me"); e.point = 0
        b.mark = nil
        _ = try? e.call("search-forward", ["string": "find"])
        check(b.mark == nil, "structured search-forward does not set the mark")
        _ = try? e.call("re-search-backward", ["regexp": "x+"])
        check(b.mark == nil, "structured re-search-backward does not set the mark")
        e.point = 0
        e.run("re-search-forward", args: ["regexp": "me"])
        check(b.mark?.position == 0 && e.point == 10, "interactive re-search-forward sets the mark")
        // マクロの再生は対話と同じ（isearch を記録した search-forward が、再生でもマークを置く）
        b.mark = nil; e.point = 0
        e.feedKeys("C-x ("); e.feedKeys("C-s"); e.insertText("find"); e.feedKeys("RET"); e.feedKeys("C-x )")
        b.mark = nil; e.point = 0
        e.feedKeys("C-x e")
        check(e.point == 7 && b.mark?.position == 0, "macro replay of a search sets the mark (\(e.point), \(String(describing: b.mark?.position)))")
    }
    // 5. 外から: buffer-string は読むだけ。describe-command は窓を変えずに説明の文を返す
    do {
        check(RemoteServer.readCommands.contains("buffer-string"), "buffer-string is a read command")
        let e = fresh()
        let windows = e.layout.windows.count
        let r = try? e.call("describe-command", ["name": "forward-char"])
        check(r?.stringValue?.contains("count") == true && e.layout.windows.count == windows && e.buffer(named: "*Help*") == nil,
              "structured describe-command returns text without touching windows")
        e.feedKeys("<f1> k C-f")
        check(e.buffer(named: "*Help*")?.string.contains("forward-char") == true, "describe-key still shows *Help*")
    }
    // 6〜9. キー
    do {
        let e = fresh()
        var beeps = 0
        e.beepHandler = { beeps += 1 }
        e.feedKeys("C-x C-g")
        check(e.echo == "Quit" && !e.keySequencePending, "C-g in a prefix quits (\(e.echo))")
        e.feedKeys("ESC C-g")
        check(e.echo == "Quit" && !e.keySequencePending, "ESC C-g quits (\(e.echo))")
        // ESC ESC は前置き（M-ESC）、ESC ESC ESC は keyboard-escape-quit
        e.feedKeys("ESC ESC")
        check(e.keySequencePending && !e.echo.contains("undefined"), "ESC ESC is a prefix (\(e.echo))")
        e.feedKeys("ESC")
        check(!e.keySequencePending && !e.echo.contains("undefined"), "ESC ESC ESC is keyboard-escape-quit (\(e.echo))")
        e.feedKeys("M-x")
        check(e.minibufferActive, "M-x opens the minibuffer")
        e.feedKeys("ESC ESC ESC")
        check(!e.minibufferActive, "ESC ESC ESC leaves the minibuffer")
        // ESC の後の C-M-x は C-M-x のまま（M-C-M-x にならない）
        e.globalMap.bind("C-M-x", "end-of-buffer")
        e.currentBuffer.setText("abc"); e.point = 0
        e.feedKeys("ESC C-M-x")
        check(e.point == 3, "ESC C-M-x is C-M-x (\(e.echo))")
        e.point = 0
        e.feedKeys("ESC C-x")
        check(e.point == 3 || !e.echo.contains("M-C-"), "ESC C-x is C-M-x")
        // 8. 割り当ての側の M-C- も C-M- にそろえる
        e.globalMap.bind("M-C-y", "beginning-of-buffer")
        e.point = 3
        e.handleKey("C-M-y")
        check(e.point == 0, "bind M-C-y works for C-M-y")
        check(Keymap.normalize("M-C-S-<up>") == "C-M-S-<up>" && Keymap.normalize("M--") == "M--" && Keymap.normalize("x") == "x", "Keymap.normalize")
        // 9. describe-key: ESC を Meta に畳む・ミニバッファのキーマップも引く
        e.feedKeys("<f1> c ESC x")
        check(e.echo == "M-x runs the command execute-extended-command", "describe-key folds ESC to Meta (\(e.echo))")
        e.feedKeys("M-x")
        e.feedKeys("<f1> c TAB")
        check(e.echo == "TAB runs the command minibuffer-complete", "describe-key sees the minibuffer map (\(e.echo))")
        e.feedKeys("C-g")
        // 10. 前置きの途中のメニューに無い ⌘ の組（s-）は前置きに続けず、取り消す
        e.feedKeys("C-x s-k")
        check(e.echo == "C-x s-k is undefined" && !e.keySequencePending, "C-x s-k cancels the prefix (\(e.echo))")
        e.feedKeys("C-u s-k")
        check(!e.prefixPending, "C-u s-k drops the prefix argument")
        _ = beeps
    }
    // 11. find-file: 開いたバッファを窓に出してからフックを走らせる
    do {
        let e = fresh()
        let js = Scripting(editor: e)
        let f = NSTemporaryDirectory() + "nem-corefix-\(getpid()).txt"
        try? "line0\n".write(toFile: f, atomically: true, encoding: .utf8)
        _ = js.evaluate("var seen = ''; nem.addHook('find-file-hook', 'cf', function(n){ seen = n + ':' + nem.lineText(0); nem.setOption('fill-column', 33, true); });" +
                        "nem.addHook('text-mode-hook', 'cf2', function(n){ seen += '|' + nem.lineText(0); });")
        _ = try? e.call("find-file", ["path": .string(f)])
        let name = (f as NSString).lastPathComponent
        check(js.evaluate("seen") == "\(name):line0|line0" || js.evaluate("seen") == "line0|\(name):line0" || js.evaluate("seen").contains("\(name):line0"),
              "find-file-hook sees the new buffer as current (\(js.evaluate("seen")))")
        check(e.currentBuffer.name == name && e.currentBuffer.localOptions["fill-column"] == .int(33), "hook's buffer-local value lands on the new buffer")
        try? FileManager.default.removeItem(atPath: f)
    }
    // 12. マイナーモードのエコーは toggled の誤り・文言を上書きしない
    do {
        let e = fresh()
        e.feedKeys("C-x C-q")
        check(e.echo == "Buffer is read-only", "C-x C-q keeps its own message (\(e.echo))")
        e.feedKeys("C-x C-q")
        let m = MinorMode(name: "test-fail-mode", lighter: "F")
        m.toggled = { _, _, _ in throw EditorError("cannot here") }
        e.defineMinorMode(m)
        e.run("test-fail-mode")
        check(e.echo == "cannot here" && !e.currentBuffer.minorModes.contains("test-fail-mode"), "toggled error is shown and the mode stays off (\(e.echo))")
        let q = MinorMode(name: "test-quiet-mode", lighter: "")
        e.defineMinorMode(q)
        e.run("test-quiet-mode")
        check(e.echo == "test-quiet-mode enabled", "plain minor mode says enabled")
    }
    // 13. モードの optionDefaults は型を検める
    do {
        let e = fresh()
        let bad = MajorMode(name: "test-bad-mode", lighter: "B")
        bad.optionDefaults = ["tab-width": .string("four")]
        check((try? e.defineMajorMode(bad)) == nil && e.majorModes["test-bad-mode"] == nil, "mode with a wrongly typed option default is refused")
        let ok = MajorMode(name: "test-ok-mode", lighter: "O")
        ok.optionDefaults = ["tab-width": .int(4)]
        check((try? e.defineMajorMode(ok)) != nil, "well typed option default accepted")
    }
    // 14. mode-info の minor は有効なものを全部
    do {
        let e = fresh()
        e.feedKeys("C-x C-q")
        let info = try? e.call("mode-info")
        check(info?.description.contains("read-only-mode") == true, "mode-info lists read-only-mode (\(String(describing: info)))")
    }
    // 15. 読み取り専用のモードから外れたら、モードが付けた読み取り専用を外す（利用者のものは残す）
    do {
        let e = fresh()
        let b = e.currentBuffer
        _ = try? e.call("special-mode")
        check(b.readOnly, "special-mode makes read-only")
        _ = try? e.call("text-mode")
        check(!b.readOnly, "leaving special-mode drops its read-only")
        e.feedKeys("C-x C-q")
        _ = try? e.call("special-mode")
        _ = try? e.call("text-mode")
        check(b.readOnly, "user's read-only-mode survives mode changes")
        let c = e.createBuffer("plain-ro")
        c.readOnly = true
        try? e.setMajorMode(c, "text-mode")
        check(c.readOnly, "read-only set outside a mode (e.g. *AI*) survives re-applying a non read-only mode")
    }
    // 16. customize-option の補完は英字入力（M-x と同じ）
    do {
        let e = fresh()
        e.feedKeys("M-x"); e.insertText("customize-option"); e.feedKeys("RET")
        check(e.wantsASCIIInput, "customize-option completion asks for ASCII input")
        e.feedKeys("C-g")
    }
}
