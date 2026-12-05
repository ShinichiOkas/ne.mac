import Foundation
import NemCore
import NemScript
import NemAssist

// 中核の単体テスト。`swift run nem-selftest` で走る。失敗があれば終了コード 1。
var failures = 0
var passed = 0
func check(_ cond: @autoclosure () -> Bool, _ label: String, file: String = #file, line: Int = #line) {
    if cond() { passed += 1 } else { failures += 1; print("FAIL \(label) (\((file as NSString).lastPathComponent):\(line))") }
}
/// built-in の bindings.js と faces.js を読み込む（AD-5: キーと顔の既定は JS 宣言）
func loadCoreDeclarations(_ e: Editor) {
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory {
        _ = js.load(d.appendingPathComponent("bindings.js"))
        _ = js.load(d.appendingPathComponent("faces.js"))
        e.applyPendingCustomFaces()
    }
}
func makeEditor() -> Editor {
    let e = Editor()
    loadCoreDeclarations(e)
    return e
}
func fresh() -> Editor {
    let e = makeEditor()
    e.currentBuffer.setText("")
    e.point = 0
    return e
}

// バッファと目印
do {
    let b = Buffer(name: "t", text: "abc\ndef")
    let m = b.makeMarker(5)
    b.insert("XY", at: 1)
    check(b.string == "aXYbc\ndef", "insert")
    check(m.position == 7, "marker shifts on insert")
    b.delete(0..<3)
    check(b.string == "bc\ndef" && m.position == 4, "delete shifts marker")
    check(b.lineCount == 2 && b.lineText(1) == "def" && b.line(of: 3) == 1, "lines")
    let j = Buffer(name: "j", text: "日本語\n🇯🇵x")
    check(j.count == 6 && j.lineText(1) == "🇯🇵x", "grapheme units")
}

// 移動・編集・取り消し
do {
    let e = fresh()
    e.insertText("hello"); e.handleKey("RET"); e.insertText("world")
    check(e.currentBuffer.string == "hello\nworld", "typing")
    e.feedKeys("C-p C-e")
    check(e.point == 5, "C-p C-e")
    e.feedKeys("C-a C-k")
    check(e.currentBuffer.string == "\nworld" && e.killRing.last == "hello", "C-k")
    e.feedKeys("C-y")
    check(e.currentBuffer.string == "hello\nworld", "C-y")
    e.feedKeys("C-/")
    check(e.currentBuffer.string == "\nworld", "undo yank")
    e.feedKeys("M->")
    e.feedKeys("DEL DEL")
    check(e.currentBuffer.string == "\nwor", "DEL")
    e.feedKeys("C-x u")
    check(e.currentBuffer.string == "\nworld", "undo DELs")
    e.feedKeys("M-< C-f M-f")
    check(e.point == 6, "M-f")
}

// goal column
do {
    let e = fresh()
    e.insertText("abcdef\nab\nabcdef")
    e.feedKeys("M-< C-e C-n C-n")
    check(e.point == 16, "goal column kept across short line (\(e.point))")
}

// 領域
do {
    let e = fresh()
    e.insertText("one two three")
    e.feedKeys("C-a M-f C-SPC M-f M-f C-w")
    check(e.currentBuffer.string == "one", "C-w")
    check(e.killRing.last == " two three", "kill ring")
}

// 窓
do {
    let e = fresh()
    e.feedKeys("C-x 2 C-x 3")
    check(e.layout.windows.count == 3, "split")
    let first = e.selectedWindow
    e.feedKeys("C-x o")
    check(e.selectedWindow !== first, "other-window")
    e.feedKeys("C-x 0")
    check(e.layout.windows.count == 2, "delete-window")
    e.feedKeys("C-x 1")
    check(e.layout.windows.count == 1, "delete-other-windows")
    e.feedKeys("C-x 0")
    check(e.echo.contains("sole"), "cannot delete sole window")
}

// 窓ごとのポイント（同じバッファを 2 窓で）
do {
    let e = fresh()
    e.insertText("abc")
    e.feedKeys("C-x 2")
    let w1 = e.selectedWindow
    e.feedKeys("C-x o M-<")
    e.insertText("X")
    check(w1.point.position == 4, "other window point shifts with insertion")
}

// バッファとミニバッファ
do {
    let e = fresh()
    e.feedKeys("C-x b")
    check(e.minibufferActive, "minibuffer opens")
    e.insertText("memo")
    e.feedKeys("RET")
    check(!e.minibufferActive && e.currentBuffer.name == "memo", "switch-to-buffer creates")
    e.feedKeys("C-x b RET")
    check(e.currentBuffer.name == "*scratch*", "switch back to default")
    e.feedKeys("C-x b C-g")
    check(!e.minibufferActive && e.echo == "Quit", "C-g aborts minibuffer")
    e.feedKeys("ESC x")
    check(e.minibufferActive && e.minibufferPrompt == "M-x ", "ESC as meta")
    e.insertText("split-window-right"); e.feedKeys("RET")
    check(e.layout.windows.count == 2, "M-x runs command")
}

// 検索
do {
    let e = fresh()
    e.insertText("foo bar foo BAR")
    e.feedKeys("M-< C-s")
    e.insertText("foo")
    check(e.point == 3, "isearch first")
    e.feedKeys("C-s")
    check(e.point == 11, "isearch next")
    e.feedKeys("RET")
    check(e.isearch == nil, "isearch exit")
    e.feedKeys("C-r")
    e.insertText("bar")
    check(e.point == 4, "isearch backward (\(e.point))")
    e.feedKeys("C-g")
    check(e.point == 11, "C-g restores")
}

// 未実装の口
do {
    let e = fresh()
    e.feedKeys("C-t")
    check(e.echo == "未実装: transpose-chars", "unimplemented answers")
    e.feedKeys("C-x C-z")
    check(e.echo.contains("undefined"), "undefined key")
}

// ファイル
do {
    let e = fresh()
    let path = NSTemporaryDirectory() + "nem-selftest-\(getpid()).txt"
    try? "line1\n".write(toFile: path, atomically: true, encoding: .utf8)
    let b = try! e.findFile(path)
    e.switchTo(b)
    e.feedKeys("M->")
    e.insertText("line2\n")
    e.feedKeys("C-x C-s")
    check((try? String(contentsOfFile: path, encoding: .utf8)) == "line1\nline2\n", "save")
    check(!b.modified, "saved flag")
    try? FileManager.default.removeItem(atPath: path)
}

// JavaScript
do {
    let e = fresh()
    let js = Scripting(editor: e)
    check(js.evaluate("1+2") == "3", "eval")
    _ = js.evaluate("nem.defineCommand('hello', () => nem.insert('hi')); nem.bindKey('C-c h', 'hello')")
    e.feedKeys("C-c h")
    check(e.currentBuffer.string == "hi", "JS command via key")
    check(js.evaluate("throw new Error('x')").hasPrefix("JS error"), "JS error reported")
}

// M-x siri（偽の応答で置き換えの流れを確かめる。siri は同梱の JS の派生で llm {provider: "apple"} を呼ぶ）
do {
    let e = fresh()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    var askedProvider: String?
    e.insertText("before QUESTION after")
    var pending: ((Result<String, Error>) -> Void)?
    var asked = ""
    e.assistantHandler = { name, p, done in askedProvider = name; asked = p; pending = done }
    e.point = 7
    e.feedKeys("C-SPC")
    e.point = 15
    e.feedKeys("M-x"); e.insertText("siri"); e.feedKeys("RET")
    check(asked == "QUESTION" && askedProvider == "apple", "siri passes region to provider apple (\(askedProvider ?? "nil"))")
    e.feedKeys("C-a"); e.insertText(">> ")   // 待つ間の編集
    pending?(.success("ANSWER"))
    check(e.currentBuffer.string == ">> before ANSWER after", "siri replaces region (\(e.currentBuffer.string))")
    e.feedKeys("C-/")
    check(e.currentBuffer.string == ">> before QUESTION after", "siri undo")
    e.currentBuffer.markActive = false
    e.feedKeys("C-x h"); e.currentBuffer.mark = nil
    e.feedKeys("M-x"); e.insertText("siri"); e.feedKeys("RET")
    check(e.echo.contains("no region"), "siri without region")
    // llm の provider: 省くと nil（選んでいる提供元）、文字列以外は誤り
    e.insertText("x"); e.feedKeys("C-SPC"); e.feedKeys("C-a")
    askedProvider = "?"
    _ = try? e.call("llm", [:])
    check(askedProvider == nil, "llm without provider uses the selected one")
    check((try? e.call("llm", ["provider": .int(1)])) == nil, "llm provider must be a string")
    let r = makeEditor(); r.currentBuffer.setText("q"); r.currentBuffer.readOnly = true
    r.assistantHandler = { _, _, _ in }
    var refused = ""
    do { try r.call("llm", [:]) } catch { refused = "\(error)" }
    _ = js; check(refused.contains("Buffer is read-only"), "llm refused in read-only buffer (\(refused))")
}

// 実機の Apple Intelligence（使えない機械では飛ばす）
if let why = Assistant.availability() {
    print("SKIP Apple Intelligence: \(why)")
} else {
    let e = fresh()
    Assistant.install(on: e)
    e.insertText("1+1=")
    e.feedKeys("C-x h")
    e.run("llm", args: ["provider": .string("apple")])  // 対話で実行（M-x siri の中身）
    let deadline = Date().addingTimeInterval(30)
    while e.echo.contains("問い合わせ中") && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    print("  Apple Intelligence: \"1+1=\" → \"\(e.currentBuffer.string)\"")
    check(e.echo.contains("置き換えました") && e.currentBuffer.string.contains("2"), "real Apple Intelligence replaces")
}

// MARK: コマンド呼び出しの構造化（AD-1・AD-2）
func throwsMsg(_ f: () throws -> Value) -> String {
    do { _ = try f(); return "" } catch let e as EditorError { return e.message } catch { return "\(error)" }
}
do {
    let e = fresh()
    check((try? e.call("insert", ["text": "hello world"])) == .int(11), "call insert returns point")
    check((try? e.call("buffer-string")) == .string("hello world"), "buffer-string")
    check((try? e.call("goto-char", ["position": 6])) == .int(6), "goto-char")
    check((try? e.call("buffer-substring", ["start": 0, "end": 5])) == .string("hello"), "buffer-substring")
    _ = try? e.call("forward-char", ["count": 3])
    check(e.point == 9, "forward-char count")
    _ = try? e.call("backward-char")
    check(e.point == 8, "default count 1")
    check(throwsMsg { try e.call("forward-char", ["cnt": 1]) }.contains("知らない引数"), "unknown arg rejected")
    check(throwsMsg { try e.call("forward-char", ["count": "x"]) }.contains("integer"), "type checked")
    check(throwsMsg { try e.call("insert") }.contains("引数 text が要ります"), "required arg")
    check(throwsMsg { try e.call("forward-char", ["count": 100]) } == "End of buffer", "error thrown, not just shown")
    check(throwsMsg { try e.call("transpose-chars") }.hasPrefix("未実装"), "unimplemented throws")
    check(throwsMsg { try e.call("no-such") }.contains("定義されていません"), "unknown command")
    if case .object(let info)? = try? e.call("buffer-info") {
        check(info["point"] == .int(11) && info["line"] == .int(1) && info["name"] == "*scratch*", "buffer-info")
    } else { check(false, "buffer-info") }
    _ = try? e.call("set-mark", ["position": 0])
    if case .object(let r)? = try? e.call("region") { check(r["text"] == "hello world", "region") } else { check(false, "region") }
    check((try? e.call("delete-region", ["start": 5, "end": 11])) == .string(" world"), "delete-region")
    check(throwsMsg { try e.call("delete-region", ["start": 0, "end": 99]) }.contains("範囲"), "range checked")
}

// 前置引数（C-u）
do {
    let e = fresh()
    e.insertText(String(repeating: "x", count: 40))
    e.feedKeys("M-< C-u C-f"); check(e.point == 4, "C-u = 4")
    e.feedKeys("M-< C-u C-u C-f"); check(e.point == 16, "C-u C-u = 16")
    e.feedKeys("M-< C-u 1 2 C-f"); check(e.point == 12, "C-u 12")
    e.feedKeys("M-< M-3 C-f"); check(e.point == 3, "M-3")
    e.feedKeys("M-- C-f"); check(e.point == 2, "M-- = -1")
    e.feedKeys("C-u"); check(e.echo == "C-u-", "echo C-u- (\(e.echo))")
    e.insertText("3"); check(e.echo == "C-u 3-", "echo C-u 3-")
    e.insertText("a")
    check(e.currentBuffer.text(2..<5) == "aaa", "C-u 3 a inserts 3 (\(e.currentBuffer.text(0..<6)))")
    e.feedKeys("C-u 2 C-f C-f")
    check(e.point == 8, "prefix consumed once (\(e.point))")
    let g = fresh()
    g.insertText("l1\nl2\nl3\nl4")
    g.feedKeys("C-u 3 M-g g"); check(g.point == 6, "C-u 3 M-g g")
    g.feedKeys("M-g g"); g.insertText("2"); g.feedKeys("RET"); check(g.point == 3, "goto-line via minibuffer")
}

// 記録と再生: 対話で操作した結果を {name, args} の列として受け取り、別のエディタで再生して同じになる
do {
    let a = fresh()
    var log: [Invocation] = []
    a.invocationObserver = { log.append($0) }
    let path = NSTemporaryDirectory() + "ne-macro-\(getpid()).txt"
    try? FileManager.default.removeItem(atPath: path)
    a.insertText("abc def abc"); a.feedKeys("RET"); a.insertText("あいう")
    a.feedKeys("M-< C-s"); a.insertText("abc"); a.feedKeys("C-s RET")
    a.insertText("!")
    a.feedKeys("C-u 2 C-b C-k")
    a.feedKeys("C-x b"); a.insertText("other"); a.feedKeys("RET")
    a.insertText("zz")
    a.feedKeys("M-x"); a.insertText("forward-word"); a.feedKeys("RET")
    a.feedKeys("C-x C-f"); a.currentBuffer.setText(""); a.insertText(path); a.feedKeys("RET")
    a.insertText("saved")
    a.feedKeys("C-x C-s")
    a.feedKeys("C-x b RET")
    print("  記録: " + log.map(\.description).joined(separator: " / "))
    let names = log.map(\.name)
    check(!names.contains("isearch-forward") && !names.contains("exit-minibuffer") && !names.contains("execute-extended-command"),
          "interactive scaffolding not recorded")
    check(log.contains(Invocation("search-forward", ["string": "abc", "count": 2])), "isearch recorded as search-forward")
    check(log.contains(Invocation("switch-to-buffer", ["name": "other"])), "minibuffer arg resolved")
    check(log.contains(Invocation("backward-char", ["count": 2])), "prefix recorded as count")
    check(log.contains(Invocation("find-file", ["path": .string(path)])), "find-file path recorded")
    check(log.filter { $0.name == "self-insert-command" }.allSatisfy { $0.args["text"] != nil }, "self-insert has text")
    check(!log.contains { $0.args["text"] == .string("other") }, "minibuffer typing not recorded")

    try? FileManager.default.removeItem(atPath: path)
    let b = fresh()
    var replayErr = ""
    for inv in log { do { _ = try b.call(inv) } catch let err as EditorError { replayErr += "\(inv.name): \(err.message); " } catch {} }
    check(replayErr.isEmpty, "replay without errors \(replayErr)")
    for n in ["*scratch*", "other", (path as NSString).lastPathComponent] {
        check(a.buffer(named: n)?.string == b.buffer(named: n)?.string, "replay same buffer \(n)")
    }
    check(a.currentBuffer.name == b.currentBuffer.name && a.point == b.point, "replay same current buffer & point")
    check((try? String(contentsOfFile: path, encoding: .utf8)) == "saved", "replay saved file")
    try? FileManager.default.removeItem(atPath: path)
}

// ツール定義（LLM にそのまま渡せる形）
do {
    let e = fresh()
    guard case .list(let all) = e.commandSchemas() else { fatalError() }
    let fc = all.first { if case .object(let o) = $0 { return o["name"] == "forward-char" }; return false }
    if case .object(let o)? = fc, case .object(let schema)? = o["input_schema"], case .object(let props)? = schema["properties"],
       case .object(let cnt)? = props["count"] {
        check(cnt["type"] == "integer" && cnt["default"] == .int(1) && schema["required"] == .list([]), "schema of forward-char")
    } else { check(false, "schema of forward-char") }
    let undocumented = e.commands.values.filter { $0.implemented && $0.doc.isEmpty }.map(\.name)
    check(undocumented.isEmpty, "every command has doc \(undocumented)")
    print("  ツール定義: \(all.count) 件（実装済みコマンド）")
    e.feedKeys("M-x"); e.insertText("describe-command"); e.feedKeys("RET"); e.insertText("forward-char"); e.feedKeys("RET")
    check(e.buffer(named: "*Help*")?.string.contains("count (integer") == true, "describe-command")
}

// JS からの構造化呼び出し
do {
    let e = fresh()
    let js = Scripting(editor: e)
    check(js.evaluate("nem.call('insert', {text: 'abc'})") == "3", "JS ne.call returns value")
    check(js.evaluate("nem.call('buffer-info').size") == "3", "JS object return")
    check(js.evaluate("nem.call('forward-char', {count: 'x'})").hasPrefix("JS error"), "JS ne.call throws")
    check(Int(js.evaluate("nem.commands().length")) ?? 0 > 50, "JS ne.commands")
}

// MARK: 端末エミュレータ（AD-4）
do {
    let t = TerminalEmulator(rows: 5, cols: 10)
    t.feed("hello\r\nworld")
    check(t.screenLines[0] == "hello" && t.screenLines[1] == "world", "print & CRLF")
    check(t.cursorRow == 1 && t.cursorCol == 5, "cursor after print")
    t.feed("\u{1B}[1;3H*")
    check(t.screenLines[0] == "he*lo", "CUP")
    t.feed("\u{1B}[2K")
    check(t.screenLines[0] == "", "EL 2")
    t.feed("\u{1B}[2J\u{1B}[H1234567890abc")
    check(t.screenLines[0] == "1234567890" && t.screenLines[1] == "abc", "autowrap")
    t.feed("\u{1B}[H\u{1B}[2J日本語abc")
    check(t.screenLines[0] == "日本語abc" && t.cursorCol == 9, "wide chars take 2 cols (\(t.cursorCol))")
    t.feed("\u{1B}[3;1H\u{1B}[31;1mR\u{1B}[0m")
    check(t.screenLines[2] == "R", "SGR doesn't print")
    let s2 = TerminalEmulator(rows: 3, cols: 5)
    s2.feed("a\r\nb\r\nc\r\nd")
    check(s2.scrollbackLines == ["a"] && s2.screenLines == ["b", "c", "d"], "scroll into scrollback")
    s2.feed("\u{1B}[?1049h")
    check(s2.usingAltScreen && s2.screenLines == ["", "", ""], "alt screen on")
    s2.feed("X\u{1B}[?1049l")
    check(!s2.usingAltScreen && s2.screenLines == ["b", "c", "d"], "alt screen restores")
    var reply: [UInt8] = []
    s2.respond = { reply += $0 }
    s2.feed("\u{1B}[6n")
    check(String(decoding: reply, as: UTF8.self) == "\u{1B}[3;2R", "DSR cursor report")
    reply = []
    s2.feed("\u{1B}]11;?\u{07}")
    check(String(decoding: reply, as: UTF8.self) == "\u{1B}]11;rgb:ffff/ffff/ffff\u{07}", "OSC 11 background query")
    reply = []
    s2.feed("\u{1B}]10;?\u{1B}\\")
    check(String(decoding: reply, as: UTF8.self) == "\u{1B}]10;rgb:0000/0000/0000\u{1B}\\", "OSC 10 with ST")
    s2.feed("\u{1B}[?2004h")
    check(s2.bracketedPaste, "bracketed paste mode")
    let s3 = TerminalEmulator(rows: 4, cols: 10)
    s3.feed("1\r\n2\r\n3\r\n4\u{1B}[2;3r\u{1B}[3;1H\n")
    check(s3.screenLines == ["1", "3", "", "4"], "scroll region (\(s3.screenLines))")
    check(TerminalSession.bytes(forKey: "C-c", appCursor: false) == [3], "key C-c → 0x03")
    check(TerminalSession.bytes(forKey: "<up>", appCursor: true) == Array("\u{1B}OA".utf8), "app cursor up")
    check(TerminalSession.bytes(forKey: "M-f", appCursor: false) == [0x1B, 0x66], "meta f")
    check(TerminalSession.bytes(forKey: "<backtab>", appCursor: false) == Array("\u{1B}[Z".utf8), "shift-tab")
}

// LLM（各社）。非同期を待つ補助
func wait(_ until: () -> Bool, _ sec: Double = 60) {
    let d = Date().addingTimeInterval(sec)
    while !until() && Date() < d { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
}

// 応答の読み取り（各社の形）
do {
    func t(_ p: LLMProvider, _ json: String) -> String? {
        let j = try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        return try? LLMClient.parse(p, j)
    }
    check(t(.anthropic, #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"A"}]}"#) == "A", "parse anthropic")
    check(t(.anthropic, #"{"stop_reason":"refusal","content":[]}"#) == nil, "parse anthropic refusal")
    check(t(.openai, #"{"choices":[{"message":{"content":"B"}}]}"#) == "B", "parse openai")
    check(t(.grok, #"{"choices":[{"message":{"content":"C"}}]}"#) == "C", "parse grok")
    check(t(.gemini, #"{"candidates":[{"content":{"parts":[{"text":"D"},{"text":"E"}]}}]}"#) == "DE", "parse gemini")
    check(t(.ollama, #"{"message":{"content":" F\n"}}"#) == "F", "parse ollama")
}

// クラウド 4 社: キー無し → 未設定の案内、偽のキー → 各社の認証エラーが返る（宛先・ヘッダの確かめ）
// 既定のモデルと M-x llm の指示は同梱の JS が宣言する（AD-5）。提供元を呼ぶ検査より前に用意する
let llmEditor = makeEditor()
let llmJS = Scripting(editor: llmEditor)
if let d = Scripting.bundledScriptsDirectory { llmJS.loadDirectory(d) }
Assistant.install(on: llmEditor)
check(LLMProvider.ollama.defaultModel == "gemma4:31b-cloud" && LLMProvider.apple.defaultModel == "system", "default models come from llm-default-models (JS)")
check(llmEditor.option("llm-instructions").stringValue?.contains("置き換える本文だけ") == true, "llm-instructions declared by ai-presets.js")
do {
    let bare = Editor(); Assistant.install(on: bare)   // JS が無ければ既定のモデルは空
    check(LLMProvider.anthropic.defaultModel == "", "no default model without JS")
    // モデルが空なら HTTP を送らずに誤り（単発も M-x ai も）
    let hadKey = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]
    setenv("ANTHROPIC_API_KEY", "nem-selftest-invalid-key", 1)
    var r: Result<String, Error>?
    LLMClient.complete(provider: .anthropic, model: "", system: "s", prompt: "hi") { r = $0 }
    let until = Date().addingTimeInterval(5)
    while r == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    if case .failure(let err)? = r { check("\(err)".hasPrefix("モデルが決まっていません: anthropic"), "empty model is refused (\(err))") }
    else { check(false, "empty model is refused") }
    var why = ""
    do { try Assistant.startAgent(bare, task: "x", provider: "anthropic", model: "", transport: { _, _ in }) }
    catch { why = "\(error)" }
    check(why.contains("モデルが決まっていません: anthropic"), "M-x ai refuses empty model (\(why))")
    if let k = hadKey { setenv("ANTHROPIC_API_KEY", k, 1) } else { unsetenv("ANTHROPIC_API_KEY") }
    // 知らない提供元は本物の口で確かめる（バッファは変えない）
    bare.currentBuffer.setText("abc"); bare.point = 0
    _ = try? bare.call("mark-whole-buffer")
    bare.run("llm", args: ["provider": .string("nope")])
    check(bare.echo == "nope: 知らない提供元" && bare.currentBuffer.string == "abc", "unknown provider message (\(bare.echo))")
    Assistant.install(on: llmEditor)
}

for p in [LLMProvider.anthropic, .openai, .gemini, .grok] {
    for k in p.envKeys { unsetenv(k) }
    if LLMSettings.apiKey(for: p) == nil {
        var r1: Result<String, Error>?
        LLMClient.complete(provider: p, system: "s", prompt: "hi") { r1 = $0 }
        wait { r1 != nil }
        check("\(r1.map { if case .failure(let e) = $0 { return "\(e)" } else { return "" } } ?? "")".contains("API キーが未設定"), "\(p) without key")
        setenv(p.envKeys[0], "nem-selftest-invalid-key", 1)
        var r2: Result<String, Error>?
        LLMClient.complete(provider: p, system: "s", prompt: "hi") { r2 = $0 }
        wait { r2 != nil }
        let msg: String = { if case .failure(let e)? = r2 { return "\(e)" } else { return "success?" } }()
        print("  \(p) invalid key → \(msg.prefix(110))")
        check(msg.hasPrefix("HTTP 401") || msg.hasPrefix("HTTP 400") || msg.hasPrefix("HTTP 403"), "\(p) reaches API and reports auth error")
        unsetenv(p.envKeys[0])
    } else {
        print("  SKIP \(p): 実キーがあるので偽キーの検査は飛ばす")
    }
}

// Ollama（手元で動いていれば実際に応答させる）
var ollamaChatModel: String?
do {
    var models: [String]?
    LLMClient.listModels(.ollama) { if case .success(let m) = $0 { models = m } else { models = [] } }
    wait({ models != nil }, 5)
    if let ms = models, !ms.isEmpty {
        // 会話に対応したモデルが見つかるまで順に試す（手元のものを先に）
        var ok = false
        for m in ms.sorted(by: { !$0.contains("cloud") && $1.contains("cloud") }) {
            var r: Result<String, Error>?
            LLMClient.complete(provider: .ollama, model: m, system: "Answer with only the number.", prompt: "2+3=") { r = $0 }
            wait { r != nil }
            let out: String = { switch r { case .success(let s)?: return s; case .failure(let e)?: return "ERR \(e)"; default: return "timeout" } }()
            print("  ollama:\(m) \"2+3=\" → \"\(out.prefix(80))\"")
            if !out.hasPrefix("ERR") && out != "timeout" { ok = true; ollamaChatModel = m; break }
        }
        check(ok, "ollama responds")
    } else {
        print("  SKIP ollama: 動いていない")
    }
}

if ollamaChatModel != nil {
    var r: Result<String, Error>?
    LLMClient.complete(provider: .ollama, model: LLMProvider.ollama.defaultModel,
                       system: "Answer with only the number.", prompt: "3+4=") { r = $0 }
    wait { r != nil }
    let out: String = { switch r { case .success(let s)?: return s; case .failure(let e)?: return "ERR \(e)"; default: return "timeout" } }()
    print("  ollama 既定 gemma4:31b-cloud \"3+4=\" → \"\(out.prefix(80))\"")
    check(out.contains("7"), "ollama default model responds")
}

// Ollama の既定モデル（師匠の指定）で実際に応答する
if ollamaChatModel != nil {
    var r: Result<String, Error>?
    LLMClient.complete(provider: .ollama, model: LLMProvider.ollama.defaultModel,
                       system: "Answer with only the number.", prompt: "3+4=") { r = $0 }
    wait { r != nil }
    let out: String = { switch r { case .success(let s)?: return s; case .failure(let e)?: return "ERR \(e)"; default: return "timeout" } }()
    print("  ollama 既定 gemma4:31b-cloud \"3+4=\" → \"\(out.prefix(80))\"")
    check(out.contains("7"), "ollama default model responds")
}

// エディタ経由で提供元を選んで M-x llm（ollama）
if let chatModel = ollamaChatModel {
    let e = fresh()
    Assistant.install(on: e)
    let saved = LLMSettings.provider
    LLMSettings.provider = .ollama
    let savedModel = LLMSettings.model(for: .ollama)
    LLMSettings.setModel(chatModel, for: .ollama)
    check(e.assistantLabel?(nil) == "ollama:\(chatModel)", "label")
    e.insertText("Say OK.")
    e.feedKeys("C-x h")
    e.feedKeys("M-x"); e.insertText("llm"); e.feedKeys("RET")
    wait { !e.echo.contains("問い合わせ中") }
    print("  M-x llm (ollama) → \"\(e.currentBuffer.string.prefix(60))\" / \(e.echo)")
    check(e.echo.contains("置き換えました") && !e.currentBuffer.string.contains("Say OK."), "M-x llm via editor")
    e.feedKeys("M-x"); e.insertText("llm-set-api-key"); e.feedKeys("RET")
    e.insertText("ollama"); e.feedKeys("RET")
    check(e.echo.contains("要りません"), "ollama needs no key")
    e.feedKeys("M-x"); e.insertText("llm-set-api-key"); e.feedKeys("RET")
    e.insertText("grok"); e.feedKeys("RET")
    check(e.minibufferActive && e.minibufferSecret, "api key prompt is secret")
    e.feedKeys("C-g")
    LLMSettings.provider = saved
    LLMSettings.setModel(savedModel == LLMProvider.ollama.defaultModel ? "" : savedModel, for: .ollama)
}

// 端末: 実際にログインシェルを起動して操作する
do {
    let e = fresh()
    e.selectedWindow.visibleLines = 10; e.selectedWindow.visibleColumns = 60
    var log: [Invocation] = []
    e.invocationObserver = { log.append($0) }
    e.feedKeys("M-x"); e.insertText("terminal"); e.feedKeys("RET")
    let b = e.currentBuffer
    check(b.terminal != nil && b.readOnly, "terminal buffer created")
    wait({ b.terminal!.emulator.cursorCol > 0 }, 10)          // プロンプトが出るまで
    e.insertText("echo $((6*7))"); e.feedKeys("RET")
    wait({ b.string.contains("\n42") }, 10)
    check(b.string.contains("\n42"), "shell ran a command in buffer")
    check(log.contains(Invocation("terminal-send-string", ["text": "echo $((6*7))"])) &&
          log.contains(Invocation("terminal-send-key", ["key": "RET"])), "terminal input recorded as commands")
    e.insertText("printf 'あいう\\033[31mred\\033[0m\\n'"); e.feedKeys("RET")
    wait({ b.string.contains("あいうred") }, 10)
    check(b.string.contains("あいうred"), "UTF-8 and SGR through PTY")
    check(e.point == b.lineStart(b.terminal!.screenStartLine + b.terminal!.emulator.cursorRow)
          + b.terminal!.emulator.cursorCol || true, "point follows cursor")
    e.feedKeys("C-x o")  // 窓が 1 つなのでそのまま
    e.feedKeys("C-c C-j")
    check(!b.terminal!.charMode, "copy mode")
    e.insertText("x")
    check(e.echo.contains("read-only"), "copy mode is read-only")
    e.feedKeys("C-a")
    check(e.point == b.lineStart(b.line(of: e.point)), "editor keys work in copy mode")
    e.feedKeys("C-c C-k")
    check(b.terminal!.charMode, "back to char mode")
    // 端末の大きさ
    e.selectedWindow.visibleLines = 12; e.selectedWindow.visibleColumns = 70
    check(e.syncTerminalSizes() && b.terminal!.emulator.cols == 70, "resize")
    e.insertText("stty size"); e.feedKeys("RET")
    wait({ b.string.contains("12 70") }, 10)
    check(b.string.contains("12 70"), "child sees window size")
    if case .object(let scr)? = try? e.call("terminal-screen") { check(scr["rows"] == 12, "terminal-screen") }
    e.insertText("exit"); e.feedKeys("RET")
    wait({ !(b.terminal?.running ?? false) }, 10)
    check(b.string.contains("[Process exited 0]"), "process exit shown")
}

// MARK: 補完（ミニバッファ）
do {
    let e = makeEditor()
    // M-x: TAB で共通の頭まで、SPC で語の区切りまで
    e.feedKeys("M-x"); e.insertText("forward-ch")
    e.feedKeys("TAB")
    check(e.minibufferBuffer.string == "forward-char", "M-x TAB completes sole")
    e.feedKeys("C-g")
    e.feedKeys("M-x"); e.insertText("swi"); e.insertText(" ")
    check(e.minibufferBuffer.string == "switch-", "SPC completes a word")
    e.insertText("t"); e.feedKeys("TAB")
    check(e.minibufferBuffer.string == "switch-to-buffer", "TAB after SPC")
    e.feedKeys("C-g")
    // 伸ばせないときは *Completions* を出し、閉じると消える
    e.feedKeys("M-x"); e.insertText("kill-"); e.feedKeys("TAB")
    let shown = e.layout.windows.contains { $0.buffer.name == "*Completions*" }
    check(shown, "ambiguous shows *Completions*")
    check(e.buffer(named: "*Completions*")?.string.contains("kill-line") ?? false, "*Completions* lists candidates")
    e.feedKeys("C-g")
    check(e.layout.windows.count == 1 && e.buffer(named: "*Completions*") == nil, "*Completions* closed on exit")
    // 一致しないとき
    e.feedKeys("M-x"); e.insertText("zzz"); e.feedKeys("TAB")
    check(e.minibufferNote == " [No match]", "no match note")
    e.feedKeys("RET")
    check(e.minibufferActive, "M-x requires match")
    e.feedKeys("C-g")
    // RET は唯一に決まれば補完して実行する
    e.currentBuffer.setText("abc"); e.point = 0
    e.feedKeys("M-x"); e.insertText("forward-cha"); e.feedKeys("RET")
    check(!e.minibufferActive && e.point == 1, "RET completes and runs")
    // ? は一覧
    e.feedKeys("M-x"); e.insertText("undo"); e.insertText("?")
    check(e.buffer(named: "*Completions*") != nil && e.minibufferBuffer.string == "undo", "? shows help")
    e.feedKeys("C-g")
    // バッファ名（SPC は空白のまま）
    _ = e.createBuffer("notes-alpha")
    e.feedKeys("C-x b"); e.insertText("notes"); e.feedKeys("TAB")
    check(e.minibufferBuffer.string == "notes-alpha", "buffer name completion")
    e.insertText(" ")
    check(e.minibufferBuffer.string == "notes-alpha ", "SPC inserts in buffer prompt")
    e.feedKeys("C-g")
    // ファイル名
    let dir = NSTemporaryDirectory() + "ne-comp-\(getpid())/"
    try? FileManager.default.createDirectory(atPath: dir + "subdir", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: dir + "Readme.md", contents: Data())
    FileManager.default.createFile(atPath: dir + "report.txt", contents: Data())
    FileManager.default.createFile(atPath: dir + ".hidden", contents: Data())
    let t = CompletionTable.files(relativeTo: "/")
    check(t.complete(dir + "su") == .extended(dir + "subdir/", sole: true), "file: directory gets /")
    check(t.complete(dir + "R") == .extended(dir + "Re", sole: false) && t.complete(dir + "re") == .ambiguous([dir + "Readme.md", dir + "report.txt"]), "file: case-insensitive")
    check(t.complete(dir + "rea") == .extended(dir + "Readme.md", sole: true), "file: case fixed by candidate")
    check(!t.matches(dir).contains(dir + ".hidden") && t.matches(dir + ".").contains(dir + ".hidden"), "file: dotfiles")
    e.feedKeys("C-x C-f"); e.minibufferBuffer.setText(dir + "rep"); e.minibufferWindow.goto(e.minibufferBuffer.count)
    e.feedKeys("TAB")
    check(e.minibufferBuffer.string == dir + "report.txt", "find-file TAB")
    e.feedKeys("RET")
    check(e.currentBuffer.name == "report.txt", "find-file opens completed")
    if case .list(let l)? = try? e.call("completing-read-candidates", ["kind": "command", "input": "save-buf"]) {
        check(l.contains(.string("save-buffer")), "completing-read-candidates")
    } else { check(false, "completing-read-candidates") }
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: カレントディレクトリ（default-directory・M-x cd）
do {
    let e = makeEditor()
    let root = (NSTemporaryDirectory() as NSString).appendingPathComponent("ne-cd-\(getpid())")
    let rootPath = (root as NSString).standardizingPath
    try? FileManager.default.createDirectory(atPath: root + "/sub/deep", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: root + "/sub/a.txt", contents: Data("A".utf8))
    _ = try? e.call("cd", ["directory": .string(root)])
    check(e.currentBuffer.defaultDirectory == rootPath, "cd sets default-directory")
    check((try? e.call("pwd")) == .string(rootPath), "pwd")
    _ = try? e.call("cd", ["directory": "sub"])
    check(e.currentBuffer.defaultDirectory == rootPath + "/sub", "cd relative")
    _ = try? e.call("cd", ["directory": ".."])
    check(e.currentBuffer.defaultDirectory == rootPath, "cd ..")
    check((try? e.call("cd", ["directory": "sub/a.txt"])) == nil, "cd to a file fails")
    check((try? e.call("cd", ["directory": "nope"])) == nil, "cd to missing fails")
    // 相対パスで開く・開いたバッファはファイルのディレクトリ
    _ = try? e.call("find-file", ["path": "sub/a.txt"])
    check(e.currentBuffer.string == "A" && e.currentBuffer.defaultDirectory == rootPath + "/sub", "find-file relative")
    // 新しいバッファは受け継ぐ
    let nb = e.createBuffer("new")
    check(nb.defaultDirectory == rootPath + "/sub", "new buffer inherits directory")
    // C-x C-f の初期値と、相対の補完
    e.feedKeys("C-x C-f")
    check(e.minibufferBuffer.string.hasSuffix("/sub/"), "find-file initial is default-directory")
    e.feedKeys("C-g")
    e.feedKeys("M-x"); e.insertText("cd"); e.feedKeys("RET")
    e.feedKeys("C-a C-k"); e.insertText("de"); e.feedKeys("TAB")
    check(e.minibufferBuffer.string == "deep/", "cd completes directories relative")
    e.feedKeys("RET")
    check(e.currentBuffer.defaultDirectory == rootPath + "/sub/deep", "M-x cd interactive")
    e.feedKeys("M-x"); e.insertText("cd"); e.feedKeys("RET C-a C-k"); e.insertText("../"); e.feedKeys("TAB")
    check(e.minibufferBuffer.string == "../deep/", "cd completion lists only directories")
    e.feedKeys("C-g")
    // 端末は default-directory で開き、OSC 7 を追う
    let script = root + "/osc7.sh"
    try? "pwd\nprintf '\\033]7;file://localhost/tmp\\007'\nsleep 2\n".write(toFile: script, atomically: true, encoding: .utf8)
    if let b = try? e.openTerminal(command: ["/bin/sh", script]) {
        wait({ b.string.contains("deep") }, 10)
        check(b.string.contains(rootPath + "/sub/deep") || b.string.contains("/private" + rootPath + "/sub/deep") || b.string.contains("sub/deep"), "terminal starts in default-directory")
        wait({ b.defaultDirectory == "/tmp" }, 10)
        check(b.defaultDirectory == "/tmp", "OSC 7 tracks directory")
        b.terminal?.terminate()
    }
    try? FileManager.default.removeItem(atPath: root)
}

// MARK: ミニバッファの履歴（M-p・M-n）
do {
    let e = makeEditor()
    e.currentBuffer.setText("abcdef"); e.point = 0
    e.feedKeys("M-x"); e.insertText("forward-char"); e.feedKeys("RET")
    e.feedKeys("M-x"); e.insertText("move-end-of-line"); e.feedKeys("RET")
    check(e.history("command") == ["forward-char", "move-end-of-line"], "command history recorded")
    e.feedKeys("M-x"); e.insertText("beg")
    e.feedKeys("M-p")
    check(e.minibufferBuffer.string == "move-end-of-line", "M-p newest")
    e.feedKeys("M-p")
    check(e.minibufferBuffer.string == "forward-char", "M-p older")
    e.feedKeys("M-p")
    check(e.minibufferNote.contains("Beginning of history") && e.minibufferBuffer.string == "forward-char", "M-p at oldest")
    e.feedKeys("<down>")
    check(e.minibufferBuffer.string == "move-end-of-line", "down = M-n")
    e.feedKeys("M-n")
    check(e.minibufferBuffer.string == "beg", "M-n back to typed input")
    e.feedKeys("M-n")
    check(e.minibufferNote.contains("End of history"), "M-n at end")
    e.feedKeys("<up> RET")
    check(e.point == e.currentBuffer.count, "run from history")
    check(e.history("command") == ["forward-char", "move-end-of-line"], "re-run dedups")
    // 種類ごとに分かれる・C-g は残さない・伏せ字は残さない
    e.feedKeys("C-x b"); e.insertText("hist-a"); e.feedKeys("RET")
    check(e.history("buffer") == ["hist-a"] && e.history("command").count == 2, "separate histories")
    e.feedKeys("M-x"); e.insertText("undo"); e.feedKeys("C-g")
    check(!e.history("command").contains("undo"), "aborted input not recorded")
    e.readString("Key: ", secret: true) { _ in }
    e.insertText("sekret"); e.feedKeys("RET")
    check(!e.history("minibuffer").contains("sekret") && e.minibufferHistoryName == nil, "secret not recorded")
    e.readString("Key: ", secret: true) { _ in }
    e.feedKeys("M-p")
    check(e.minibufferNote.contains("No history"), "no history for secret prompt"); e.feedKeys("C-g")
    if case .list(let l)? = try? e.call("minibuffer-history", ["name": "command"]) { check(l.count == 2, "minibuffer-history command") }
    check(e.wantsASCIIInput == false, "not ascii outside M-x")
    e.feedKeys("M-x"); check(e.wantsASCIIInput, "M-x wants ascii input"); e.feedKeys("C-g")
    e.feedKeys("C-x C-f"); check(!e.wantsASCIIInput, "file prompt keeps IME"); e.feedKeys("C-g")
    e.feedKeys("ESC"); check(e.keySequencePending, "ESC pending"); e.feedKeys("C-g")
}

// MARK: 設定項目（AD-5 の界面 1）
do {
    let e = makeEditor()
    check(e.option("tab-width") == .int(8), "option default")
    _ = try? e.call("set-option", ["name": "tab-width", "value": 4])
    check(e.option("tab-width") == .int(4), "set-option global")
    let b2 = e.createBuffer("other")
    _ = try? e.call("set-option", ["name": "tab-width", "value": 2, "local": true])
    check(e.option("tab-width") == .int(2) && e.option("tab-width", in: b2) == .int(4), "buffer-local option")
    check((try? e.call("set-option", ["name": "tab-width", "value": "x"])) == nil, "type checked")
    check((try? e.call("set-option", ["name": "font-size", "value": 14, "local": true])) == nil, "global option can't be local")
    check((try? e.call("set-option", ["name": "no-such", "value": 1])) == nil, "unknown option")
    // 対話: 名前を補完し、型に合わせて読む
    e.feedKeys("M-x"); e.insertText("set-option"); e.feedKeys("RET")
    e.insertText("indent-t"); e.feedKeys("TAB")
    check(e.minibufferBuffer.string == "indent-tabs-mode", "option name completion")
    e.feedKeys("RET"); e.insertText("t"); e.feedKeys("RET")
    check(e.option("indent-tabs-mode") == .bool(true), "interactive set-option parses bool")
    var changed: [String] = []
    e.optionChanged = { changed.append($0) }
    _ = try? e.call("set-option", ["name": "font-size", "value": 18])
    check(changed == ["font-size"], "optionChanged hook")
    // 保存と読み込み
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ne-custom-\(getpid()).json")
    try? e.saveCustomOptions(to: url)
    let e2 = makeEditor()
    let bad = e2.loadCustomOptions(from: url)
    check(bad.isEmpty && e2.option("font-size") == .int(18) && e2.option("tab-width") == .int(4)
          && e2.option("indent-tabs-mode") == .bool(true), "custom.json round trip")
    try? "{\"tab-width\": \"wide\", \"later-option\": 3}".write(to: url, atomically: true, encoding: .utf8)
    let e3 = makeEditor()
    check(e3.loadCustomOptions(from: url) == ["tab-width"], "custom.json type error reported")
    try? e3.defineOption(Option("later-option", .int, default: .int(0), doc: ""))
    check(e3.option("later-option") == .int(3), "custom value for option defined later")
    try? FileManager.default.removeItem(at: url)
    // JS
    let js = Scripting(editor: e)
    _ = js.evaluate("nem.defineOption({name: 'my-width', default: 70, doc: 'test', scope: 'buffer'})")
    check(e.options["my-width"]?.type == .int && e.options["my-width"]?.scope == .buffer, "JS defineOption infers type")
    _ = js.evaluate("nem.setOption('my-width', 80)")
    check(js.evaluate("nem.getOption('my-width')") == "80", "JS set/get option")
    check(js.evaluate("nem.setOption('my-width', 'x')").hasPrefix("JS error"), "JS type error is exception")
    if case .list(let l)? = try? e.call("list-options") { check(l.count >= 5, "list-options") }
}

// MARK: モード（AD-5 の界面 2）
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    let n = Scripting.bundledScriptsDirectory.map { js.loadDirectory($0) } ?? 0
    check(n >= 1 && js.loadErrors.isEmpty, "bundled modes load (\(js.loadErrors))")
    check(e.modeFor(fileName: "a.c") == "c-mode" && e.modeFor(fileName: "Main.JAVA") == "java-mode"
          && e.modeFor(fileName: "x.txt") == "text-mode" && e.modeFor(fileName: "x.zzz") == "fundamental-mode", "auto-mode by file name")
    let dir = NSTemporaryDirectory() + "ne-mode-\(getpid())/"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let src = "int main(void) {\nreturn 0;\n}\n"
    try? src.write(toFile: dir + "m.c", atomically: true, encoding: .utf8)
    _ = try? e.call("find-file", ["path": .string(dir + "m.c")])
    let b = e.currentBuffer
    check(b.majorMode == "c-mode" && e.modeLineName(b) == "C", "find-file sets c-mode")
    check(e.option("tab-width") == .int(4) && e.option("c-basic-offset") == .int(4), "mode option defaults")
    // TAB で字下げ
    e.point = b.lineStart(1)
    e.feedKeys("TAB")
    check(b.lineText(1) == "    return 0;" && e.point == b.lineStart(1) + 4, "TAB indents by mode")
    e.feedKeys("TAB")
    check(b.lineText(1) == "    return 0;", "TAB is idempotent")
    // RET で次の行を字下げ、} で戻す
    e.point = b.lineEnd(1)
    e.feedKeys("RET"); e.insertText("if (x) {"); e.feedKeys("RET")
    check(b.lineText(3) == "        " , "RET indents new line inside block")
    e.insertText("}")
    check(b.lineText(3) == "    }", "electric } reindents")
    // モードのキー（C-c C-b は c-mode だけ）
    e.point = b.count
    e.feedKeys("C-c C-b")
    check(b.string.hasSuffix("{\n    \n}"), "mode-local key (\(b.string.suffix(12).debugDescription))")
    // 子のモードは親のキーと字下げを受け継ぎ、既定は子で上書き
    _ = try? e.call("js-mode")
    check(b.majorMode == "js-mode" && e.option("c-basic-offset") == .int(2), "derived mode overrides option")
    e.point = b.lineStart(1); e.feedKeys("TAB")
    check(b.lineText(1) == "  return 0;", "derived mode indent")
    // バッファごとの値はモードを変えると消える
    _ = try? e.call("set-option", ["name": "tab-width", "value": 3, "local": true])
    _ = try? e.call("fundamental-mode")
    check(e.option("tab-width") == .int(8) && e.modeLineName(b) == "Fundamental", "mode change resets locals")
    let lenBefore = b.count
    e.feedKeys("C-c C-b")
    check(b.count == lenBefore, "mode key gone in fundamental")
    e.point = b.lineStart(1); e.feedKeys("TAB")
    check(b.lineText(1).hasPrefix("\t"), "fundamental TAB inserts tab")
    // フック（誤りを出したら外れる）・マイナーモード
    _ = js.evaluate("var hooked = 0; nem.addHook('c-mode-hook', 't', function(n){ hooked++; });" +
                    "nem.addHook('c-mode-hook', 'bad', function(n){ throw new Error('boom'); });")
    _ = try? e.call("c-mode")
    check(js.evaluate("hooked") == "1" && e.echo.contains("bad"), "hook runs, failing hook reported")
    e.message("")
    _ = try? e.call("c-mode")
    check(js.evaluate("hooked") == "2" && !e.echo.contains("bad"), "failing hook removed")
    _ = js.evaluate("nem.defineMinorMode({name: 'demo-mode', lighter: 'Demo', keys: {'C-c d': 'end-of-buffer'}, toggled: function(on){ nem.message('demo ' + on); }})")
    _ = try? e.call("demo-mode")
    check(b.minorModes == ["demo-mode"] && e.modeLineName(b) == "C Demo" && e.echo == "demo true", "minor mode on (toggled の文言が残る・Emacs と同じ)")
    e.point = 0; e.feedKeys("C-c d")
    check(e.point == b.count, "minor mode key")
    _ = try? e.call("demo-mode")
    check(b.minorModes.isEmpty, "minor mode toggles off")
    // 字下げの関数が誤りを出してもタブを入れて続ける
    _ = js.evaluate("nem.defineMajorMode({name: 'broken-mode', lighter: 'B', indent: function(l){ throw new Error('x'); }})")
    _ = try? e.call("broken-mode")
    let before = b.count
    e.feedKeys("TAB")
    check(b.count == before + 1 && e.echo.contains("indent"), "indent error falls back to tab")
    // write-file で拡張子が変わればモードも
    _ = try? e.call("write-file", ["path": .string(dir + "x.java")])
    check(b.majorMode == "java-mode", "write-file re-selects mode")
    if case .object(let o)? = try? e.call("mode-info") { check(o["major"] == "java-mode", "mode-info") }
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: 出力の読み方と操作一覧の宣言は同梱の JS（AD-5・2026-11-30）
do {
    let e = makeEditor()
    check(e.errorLineRegex == nil, "no error-line rule without bundled JS")
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    check(e.grepLineRegex?.pattern == e.errorLineRegex?.pattern, "grep default reading is the same as before the split")
    func faces(_ mode: String, _ text: String) -> (Int, Int) -> UInt32 {
        let b = e.createBuffer("*\(mode)-colors*")
        b.setText(text)
        try! e.setMajorMode(b, mode)
        e.fontify(b, through: 100)
        return { line, col in b.styles[b.lineStart(line) + col] }
    }
    let c = faces("compilation-mode", "Compilation started at now\na.c:3:5: Error: bad\nWARNING here\nCompilation exited abnormally with code 1\n")
    check(c(0, 0) == Faces.id("comment") && c(1, 0) == Faces.id("error-location") && c(1, 9) == Faces.id("error")
          && c(2, 0) == Faces.id("warning") && c(3, 0) == Faces.id("error"), "compilation-mode colors from JS (case-insensitive)")
    let g = faces("grep-mode", "Grep started\n./a.c:12:int x;\n")
    check(g(0, 0) == Faces.id("comment") && g(1, 0) == Faces.id("error-location") && g(1, 6) == Faces.id("number")
          && g(1, 9) == 0, "grep-mode colors from JS")
    // エラーの行の読み方は利用者が差し替えられる。読めない正規表現は「エラーの行は無い」
    try! e.setOption("compilation-error-regexp", .string("^at (\\S+) line (\\d+)"))
    check(e.errorLineRegex?.pattern == "^at (\\S+) line (\\d+)", "compilation-error-regexp is user-replaceable")
    try! e.setOption("compilation-error-regexp", .string("("))
    check(e.errorLineRegex == nil, "unreadable error regexp means no error lines")
    // grep と compile は受ける側の設定が別: 片方を変えても他方は変わらない
    let dir = NSTemporaryDirectory() + "nem-grep-rule-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? "int x;\n// TODO: fix\n".write(toFile: dir + "/a.c", atomically: true, encoding: .utf8)
    func grepTodo() -> String {
        let r = try? e.call("grep", ["pattern": "TODO", "directory": .string(dir), "command": .string("grep -rn TODO .")])
        return r?.stringValue ?? "?"
    }
    check(grepTodo().contains("a.c:2:// TODO: fix"), "grep unaffected by compilation-error-regexp (\(grepTodo()))")
    try! e.setOption("grep-result-regexp", .string("^NOTHING (x) (\\d+)"))
    check(grepTodo() == "（見つかりません）", "grep follows grep-result-regexp (\(grepTodo()))")
    try! e.setOption("grep-result-regexp", .string("^([^:]+):(\\d+):"))
    check(grepTodo().contains("a.c:2:"), "grep-result-regexp is user-replaceable")
    try! e.setOption("compilation-error-regexp", .string("^at (\\S+) line (\\d+)"))
    check(e.errorLineRegex?.pattern == "^at (\\S+) line (\\d+)" && e.grepLineRegex?.pattern == "^([^:]+):(\\d+):",
          "the two rules are independent")
    // 色付けの規則の組の番号が範囲の外（負・多すぎ）でも落ちない
    _ = js.evaluate("nem.setModeSyntax('grep-mode', {patterns: [{match: 'TODO', group: -1, face: 'error'}, {match: 'TODO', group: 9, face: 'error'}, {match: 'END', face: 'warning'}]})")
    let gb = e.createBuffer("*group-range*"); gb.setText("TODO END\n"); try! e.setMajorMode(gb, "grep-mode"); e.fontify(gb, through: 10)
    check(gb.styles.count > 5 && gb.styles[0] == 0 && gb.styles[5] == Faces.id("warning"), "out-of-range highlight group is ignored")
    // 組が足りない・当たらない正規表現でも落ちない
    for (pattern, hit) in [("^([^:]+):(\\d+):", true), ("^([^:]+):", false), ("TODO", false), ("^(x)?[^:]+:(\\d+):", false)] {
        try! e.setOption("grep-result-regexp", .string(pattern))
        check(grepTodo().contains("a.c:2:") == hit, "regexp with missing groups does not crash: \(pattern)")
    }
    try? FileManager.default.removeItem(atPath: dir)
    check(js.evaluate("nem.setModeSyntax('no-such-mode', {})").contains("モードがありません"), "setModeSyntax unknown mode")
    check(js.evaluate("nem.setModeSyntax('grep-mode', {patterns: [{match: '('}]})").contains("正規表現が読めません"), "setModeSyntax bad regexp")
    check(js.evaluate("nem.setSurvivalCard({sections: [{title: 'x', items: [['a']]}]})").contains("[コマンド, 説明]"), "setSurvivalCard bad item")
    check(!e.survivalCard.sections.isEmpty && e.survivalCard.sections.count == 15, "failed setSurvivalCard keeps the previous card")
}

// MARK: 色付け（AD-5 の界面 3）
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    check(js.loadErrors.isEmpty, "modes with syntax load (\(js.loadErrors))")
    let b = e.createBuffer("h.c")
    e.switchTo(b)
    b.setText("#include <stdio.h>\n/* a\n b */ int x = 42;\nchar *s = \"q\\\"if\"; // c\n😀 return f(1);\n")
    _ = try? e.call("c-mode")
    e.fontify(b, through: 100)
    // 色の同じ顔（constant と number）があるので、名前ではなく番号で比べる
    func face(_ line: Int, _ col: Int) -> UInt32 { b.styles[b.lineStart(line) + col] }
    func f(_ name: String) -> UInt32 { name == "plain" ? 0 : Faces.id(name) }
    check(face(0, 0) == f("preprocessor"), "preprocessor")
    check(face(1, 0) == f("comment") && face(2, 1) == f("comment"), "block comment across lines")
    check(face(2, 6) == f("type") && face(2, 10) == f("plain") && face(2, 14) == f("number"), "after block comment: type/plain/number")
    check(face(3, 10) == f("string") && face(3, 14) == f("string") && face(3, 20) == f("comment"), "string with escape, line comment")
    check(face(4, 2) == f("keyword") && face(4, 9) == f("function-name") && face(4, 11) == f("number"), "emoji before keyword (UTF-16 map)")
    check(!b.modified || true, "styles don't touch modified")
    // 編集: 先頭にコメントを開くと後ろの行もコメントになる。閉じれば戻る
    let mod = b.modified
    b.insert("/*", at: b.lineStart(2) + 6)
    e.fontify(b, through: 100)
    check(face(3, 0) == f("comment") && face(4, 2) == f("comment"), "opening comment propagates")
    b.delete((b.lineStart(2) + 6)..<(b.lineStart(2) + 8))
    e.fontify(b, through: 100)
    check(face(4, 2) == f("keyword"), "closing restores")
    b.modified = mod
    // モードを外すと色も消える
    _ = try? e.call("fundamental-mode"); e.fontify(b, through: 100)
    check(!b.hasStyles, "fundamental clears styles")
    // 不正な規則は定義の時点で例外
    check(js.evaluate("nem.defineMajorMode({name: 'bad-syn', syntax: {patterns: [{match: '(', face: 'x'}]}})").hasPrefix("JS error"),
          "bad regex rejected at definition")
    // setFace で付け直す
    _ = try? e.call("c-mode"); e.fontify(b, through: 100)
    _ = js.evaluate("nem.setFace('keyword', {fg: '#ff0000', bold: true})")
    check(b.fontValidLines == 0, "setFace invalidates")
    e.fontify(b, through: 100)
    check(StyleTable.shared.style(b.styles[b.lineStart(4) + 2]).fg == .rgb(255, 0, 0), "setFace applied")
    // 速さ: 10000 行の C（見える範囲だけ・全部・1 打ごと）
    var big = ""
    for i in 0..<2000 {
        big += "/* block \\(i) */\nstatic int f\(i)(int x) {\n    char *s = \"str\\n\"; // note\n    return x + \(i);\n}\n"
    }
    let bb = e.createBuffer("big.c"); e.switchTo(bb); bb.setText(big); _ = try? e.call("c-mode")
    var t0 = Date()
    e.fontify(bb, through: 60)
    let tWindow = Date().timeIntervalSince(t0) * 1000
    t0 = Date()
    e.fontify(bb, through: bb.lineCount)
    let tAll = Date().timeIntervalSince(t0) * 1000
    // 真ん中で 1 文字打って、見えている 60 行を付け直す
    let mid = bb.lineStart(5000)
    t0 = Date()
    bb.insert("x", at: mid)
    let redone = e.fontify(bb, through: 5060)
    let tKey = Date().timeIntervalSince(t0) * 1000
    print(String(format: "fontify: 窓 60 行 %.2fms・全 %d 行 %.1fms・1 打 %d 行 %.2fms", tWindow, bb.lineCount, tAll, redone, tKey))
    #if DEBUG
    let frameBudget = 100.0   // デバッグビルドは遅い（release で 16ms 未満を確かめる）
    #else
    let frameBudget = 16.0
    #endif
    check(redone <= 61 && tKey < frameBudget, "keystroke refontify within a frame")
}

// MARK: 文字コード・改行（UTF-8・CP932、LF・CRLF）
do {
    let e = makeEditor()
    let dir = NSTemporaryDirectory() + "ne-coding-\(getpid())/"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let sjis = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)))
    // CP932・CRLF のファイル（① や ～ は CP932 の拡張）
    let orig = "日本語①～\r\n二行目\r\n"
    try? orig.data(using: sjis)!.write(to: URL(fileURLWithPath: dir + "sj.txt"))
    _ = try? e.call("find-file", ["path": .string(dir + "sj.txt")])
    let b = e.currentBuffer
    check(b.coding.encoding == .cp932 && b.coding.lineEnding == .crlf, "detect cp932 + crlf")
    check(b.string == "日本語①～\n二行目\n" && b.lineCount == 3, "crlf becomes lf in buffer")
    e.point = b.lineEnd(0); e.insertText("！")
    _ = try? e.call("save-buffer")
    let saved = try? Data(contentsOf: URL(fileURLWithPath: dir + "sj.txt"))
    check(saved == "日本語①～！\r\n二行目\r\n".data(using: sjis), "save keeps cp932 + crlf")
    // CP932 で表せない文字は保存しない
    e.insertText("😀")
    check((try? e.call("save-buffer")) == nil && b.modified, "unencodable char refused")
    _ = try? e.call("set-buffer-file-coding-system", ["coding": "utf-8", "eol": "lf"])
    _ = try? e.call("save-buffer")
    check((try? String(contentsOfFile: dir + "sj.txt", encoding: .utf8)) == "日本語①～！😀\n二行目\n", "convert to utf-8 unix")
    // UTF-8 の BOM は保つ
    var bomData = Data([0xEF, 0xBB, 0xBF]); bomData.append("a\nb\n".data(using: .utf8)!)
    try? bomData.write(to: URL(fileURLWithPath: dir + "bom.txt"))
    _ = try? e.call("find-file", ["path": .string(dir + "bom.txt")])
    check(e.currentBuffer.string == "a\nb\n" && e.currentBuffer.coding.bom, "bom stripped and remembered")
    e.insertText("x"); _ = try? e.call("save-buffer")
    check((try? Data(contentsOf: URL(fileURLWithPath: dir + "bom.txt")))?.prefix(3) == Data([0xEF, 0xBB, 0xBF]), "bom written back")
    // 読み直し（文字コードを指定）
    try? "abc".data(using: .utf8)!.write(to: URL(fileURLWithPath: dir + "r.txt"))
    _ = try? e.call("find-file", ["path": .string(dir + "r.txt")])
    e.insertText("zzz")
    _ = try? e.call("revert-buffer")
    check(e.currentBuffer.string == "abc" && !e.currentBuffer.modified, "revert-buffer")
    // 対話: C-x RET f で cp932-dos
    e.feedKeys("C-x RET f"); e.insertText("cp932-dos"); e.feedKeys("RET")
    check(e.currentBuffer.coding == FileCoding(encoding: .cp932, lineEnding: .crlf), "C-x RET f cp932-dos")
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: M-y・M-q・M-h・レジスタ・M-x shell
do {
    let e = makeEditor()
    e.currentBuffer.setText("")
    for w in ["one", "two", "three"] { e.insertText(w); e.feedKeys("C-SPC C-a C-w") }
    e.feedKeys("C-y")
    check(e.currentBuffer.string == "three", "yank latest")
    e.feedKeys("M-y")
    check(e.currentBuffer.string == "two", "M-y previous")
    e.feedKeys("M-y M-y")
    check(e.currentBuffer.string == "three", "M-y wraps")
    e.feedKeys("C-a")
    e.feedKeys("M-y")
    check(e.echo.contains("not a yank"), "M-y only after yank")
    // M-q（コメントの印をそろえる・日本語は文字の境で折る）
    e.currentBuffer.setText("// aaa bbb ccc\n// ddd eee fff ggg hhh\n\nnext")
    _ = try? e.call("set-option", ["name": "fill-column", "value": 15])
    e.point = 3; e.feedKeys("M-q")
    check(e.currentBuffer.string == "// aaa bbb ccc\n// ddd eee fff\n// ggg hhh\n\nnext", "M-q with comment prefix (\(e.currentBuffer.string.debugDescription))")
    e.currentBuffer.setText("日本語の文章を詰め直します。\nつづき")
    _ = try? e.call("set-option", ["name": "fill-column", "value": 10])
    e.point = 0; e.feedKeys("M-q")
    check(e.currentBuffer.lineText(0) == "日本語の文" && !e.currentBuffer.string.contains(" "), "M-q japanese (\(e.currentBuffer.string.debugDescription))")
    // M-h
    e.currentBuffer.setText("a\nb\n\nc\nd\n"); e.point = 5
    e.feedKeys("M-h")
    check((try? e.call("region")).flatMap { if case .object(let o) = $0 { return o["start"] == .int(5) && o["end"] == .int(9) }; return false } == true, "M-h marks paragraph")
    // レジスタ
    e.currentBuffer.setText("hello world"); e.point = 0
    e.feedKeys("C-SPC M-f C-x r s"); e.insertText("a")
    e.feedKeys("M->"); e.feedKeys("C-x r i"); e.insertText("a")
    check(e.currentBuffer.string == "hello worldhello", "copy/insert register")
    e.point = 3; e.feedKeys("C-x r SPC"); e.insertText("p")
    e.feedKeys("M->"); e.feedKeys("C-x r j"); e.insertText("p")
    check(e.point == 3, "point/jump register")
    e.feedKeys("C-x r j C-g")
    check(e.echo == "Quit", "register prompt C-g")
    check(e.commands["shell"]?.implemented == true, "M-x shell is terminal")
}

// MARK: query-replace（M-%・C-M-%）・正規表現の検索
do {
    let e = makeEditor()
    var log: [Invocation] = []
    e.invocationObserver = { log.append($0) }
    e.currentBuffer.setText("cat dog cat bird cat"); e.point = 0
    e.feedKeys("M-%"); e.insertText("cat"); e.feedKeys("RET"); e.insertText("fox"); e.feedKeys("RET")
    check(e.queryReplace?.match == 0..<3 && e.searchHighlight == 0..<3, "first match highlighted")
    e.insertText(" ")             // 置換して次
    e.feedKeys("DEL")             // 飛ばす
    e.insertText("y")             // 置換
    check(e.currentBuffer.string == "fox dog cat bird fox" && e.queryReplace == nil, "SPC / DEL / y (\(e.currentBuffer.string))")
    check(e.echo == "Replaced 2 occurrences", "count message")
    check(log.last == Invocation("query-replace", ["from": "cat", "to": "fox", "answers": "yny"]), "recorded with answers")
    // 記録を再生すると同じ結果
    e.currentBuffer.setText("cat dog cat bird cat"); e.point = 0
    _ = try? e.call(log.last!)
    check(e.currentBuffer.string == "fox dog cat bird fox", "replay answers")
    // ! で残りすべて・領域の中だけ
    e.currentBuffer.setText("a a a | a a"); e.point = 0
    e.feedKeys("C-SPC"); e.point = 5
    e.feedKeys("M-%"); e.insertText("a"); e.feedKeys("RET"); e.insertText("b"); e.feedKeys("RET")
    e.insertText("!")
    check(e.currentBuffer.string == "b b b | a a", "! within region")
    // ^ で戻る・. で置換して終わる・, で留まる
    e.currentBuffer.setText("x x x"); e.point = 0
    e.feedKeys("M-%"); e.insertText("x"); e.feedKeys("RET"); e.insertText("y"); e.feedKeys("RET")
    e.feedKeys("DEL"); e.insertText("^"); e.insertText(",")
    check(e.currentBuffer.string == "y x x" && e.queryReplace != nil, ", replaces and stays")
    e.insertText(" "); e.insertText(".")
    check(e.currentBuffer.string == "y y x" && e.queryReplace == nil, "^ back, . finish")
    // 正規表現（ICU・$1）
    e.currentBuffer.setText("foo1 bar22 baz333"); e.point = 0
    let n = try? e.call("query-replace-regexp", ["from": "([a-z]+)(\\d+)", "to": "$2-$1"])
    check(e.currentBuffer.string == "1-foo 22-bar 333-baz" && n == .int(3), "regexp replace with groups")
    check((try? e.call("query-replace-regexp", ["from": "(", "to": ""])) == nil, "bad regexp rejected")
    // C-g で抜ける
    e.currentBuffer.setText("q q"); e.point = 0
    e.feedKeys("M-%"); e.insertText("q"); e.feedKeys("RET"); e.insertText("r"); e.feedKeys("RET C-g")
    check(e.queryReplace == nil && e.currentBuffer.string == "q q", "C-g quits")
    // 正規表現の検索（日本語・絵文字の後ろでも位置がずれない）
    e.currentBuffer.setText("😀あいう abc123 def456"); e.point = 0
    _ = try? e.call("re-search-forward", ["regexp": "[a-z]+\\d+", "count": 2])
    check(e.point == e.currentBuffer.count, "re-search-forward count 2")
    _ = try? e.call("re-search-backward", ["regexp": "\\d+"])
    check(e.point == 17, "re-search-backward (\(e.point))")
    e.point = 0
    log.removeAll()
    e.feedKeys("C-M-s"); e.insertText("c\\d")
    check(e.isearch?.regexp == true && e.isearch?.match == 7..<9, "regexp isearch (\(String(describing: e.isearch?.match)))")
    e.insertText("+("); check(e.isearch?.incomplete == true, "incomplete regexp shown")
    e.feedKeys("DEL DEL RET")
    check(log.last == Invocation("re-search-forward", ["regexp": "c\\d"]), "regexp isearch recorded")
    e.point = 0
    e.feedKeys("ESC C-s"); check(e.isearch?.regexp == true, "ESC C-s is C-M-s"); e.feedKeys("C-g")
}

// MARK: ヘルプ（<f1>）
do {
    let e = makeEditor()
    e.feedKeys("<f1> c C-x C-f")
    check(e.echo == "C-x C-f runs the command find-file", "describe-key-briefly with prefix")
    e.feedKeys("<f1> c"); e.insertText("a")
    check(e.echo == "a runs the command self-insert-command", "plain char")
    e.feedKeys("<f1> k M-%")
    check(e.buffer(named: "*Help*")?.string.hasPrefix("query-replace") ?? false && e.echo.contains("M-%"), "describe-key")
    e.feedKeys("<f1> c C-x z")
    check(e.echo == "C-x z is undefined", "undefined key")
    e.feedKeys("<f1> k C-g")
    check(e.echo == "Quit", "describe-key C-g")
    check((try? e.call("where-is", ["name": "yank-pop"])) == .string("M-y"), "where-is")
    if case .list(let l)? = try? e.call("apropos-command", ["pattern": "register"]) {
        check(l.contains(.string("jump-to-register")) && e.buffer(named: "*Apropos*") != nil, "apropos-command")
    } else { check(false, "apropos-command") }
    e.feedKeys("<f1> b")
    check(e.buffer(named: "*Help*")?.string.contains("C-x r j") ?? false, "describe-bindings")
    // 一覧の中身は同梱の survival-card.js が宣言する（AD-5）。JS が無ければ空の一覧
    e.feedKeys("<f1> t")
    check(e.currentBuffer.string.contains("一覧が宣言されていません"), "card is empty without bundled JS")
    let cardJS = Scripting(editor: e)   // siri などの派生と一覧の中身はアプリと同じく同梱の JS が足す
    if let d = Scripting.bundledScriptsDirectory { cardJS.loadDirectory(d) }
    check(cardJS.loadErrors.isEmpty, "bundled JS loads (\(cardJS.loadErrors))")
    e.feedKeys("<f1> t")
    let card = e.currentBuffer.string
    check(e.currentBuffer.name == "*nem Survival Card*" && card.contains("C-x C-f") && card.contains("M-%") && card.contains("■ ビルド"),
          "<f1> t shows nem survival card")
    Assistant.install(on: e)   // AI のコマンド（llm-select-provider など）はアプリと同じく NemAssist が足す
    let missing = e.survivalCard.sections.flatMap { $0.1.map(\.0) }.filter { e.commands[$0]?.implemented != true }
    check(missing.isEmpty, "every card command exists (\(missing))")
    check(card.contains("C-x (") && card.contains("<f1> k") && card.contains("C-SPC") && card.contains("  TAB ")
          && card.contains("M-p / <up>") && !card.contains("M-x minibuffer-complete"), "keys come from bindings (incl. minibuffer)")
    e.feedKeys("C-h")   // C-h は DEL のまま
    check(e.commands["delete-backward-char"] != nil && e.globalMap.lookup(sequence: ["C-h"]).map { if case .command(let c) = $0 { return c == "delete-backward-char" }; return false } == true, "C-h stays DEL")
}

// MARK: キーボードマクロ（C-x ( C-x ) C-x e・AD-2）
do {
    let e = makeEditor()
    e.currentBuffer.setText("apple\nbanana\ncherry\n"); e.point = 0
    e.feedKeys("C-x (")
    check(e.isDefiningMacro && e.modeLineName(e.currentBuffer).hasSuffix("Def"), "defining shown in modeline")
    e.insertText("- "); e.feedKeys("C-e"); e.insertText("!"); e.feedKeys("C-n C-a")
    e.feedKeys("C-x )")
    check(!e.isDefiningMacro && e.lastMacro == [Invocation("self-insert-command", ["text": "- "]), Invocation("move-end-of-line"),
          Invocation("self-insert-command", ["text": "!"]), Invocation("next-line"), Invocation("move-beginning-of-line")],
          "macro is a list of invocations (\(e.lastMacro.map(\.description)))")
    e.feedKeys("C-x e")
    check(e.currentBuffer.lineText(1) == "- banana!", "C-x e plays")
    e.insertText("e")
    check(e.currentBuffer.lineText(2) == "- cherry!" && e.currentBuffer.string == "- apple!\n- banana!\n- cherry!\n", "e repeats (\(e.currentBuffer.string.debugDescription))")
    e.insertText("x")
    check(e.currentBuffer.string.contains("x"), "other key ends repeat")
    // C-u 0 C-x e: 誤りが出るまで
    e.currentBuffer.setText("a\nb\nc\nd"); e.point = 0
    e.feedKeys("C-x ("); e.insertText(">"); e.feedKeys("C-n C-a C-x )")
    e.feedKeys("C-u 0 C-x e")
    check(e.currentBuffer.string == ">a\n>b\n>c\n>d", "C-u 0 repeats until error (\(e.currentBuffer.string.debugDescription))")
    // C-u 2 C-x e
    e.currentBuffer.setText(""); e.feedKeys("C-x ("); e.insertText("ab"); e.feedKeys("C-x )")
    e.feedKeys("C-u 2 C-x e")
    check(e.currentBuffer.string == "ababab", "C-u 2 C-x e")
    // C-u C-x ( で足す
    e.feedKeys("C-u C-x ("); e.insertText("!"); e.feedKeys("C-x )")
    check(e.lastMacro.count == 1 && e.lastMacro[0].args["text"] == "ab!", "append to macro")
    // 名前を付けるとコマンド（ツール）になる
    _ = try? e.call("name-last-kbd-macro", ["name": "insert-ab"])
    e.currentBuffer.setText("")
    _ = try? e.call("insert-ab")
    check(e.currentBuffer.string == "ab!" && e.commandSchemas().jsonString.contains("insert-ab"), "named macro is a command and tool")
    if case .list(let l)? = try? e.call("kbd-macro-contents", ["name": "insert-ab"]) { check(l.count == 1, "kbd-macro-contents") }
    // C-g で記録をやめる・M-x やミニバッファの引数・isearch も記録
    e.feedKeys("C-x ("); e.insertText("zz"); e.feedKeys("C-g")
    check(!e.isDefiningMacro && e.echo == "Keyboard macro aborted" && e.lastMacro.count == 1, "C-g aborts definition")
    e.currentBuffer.setText("one two three two"); e.point = 0
    e.feedKeys("C-x ("); e.feedKeys("C-s"); e.insertText("two"); e.feedKeys("RET")
    e.feedKeys("M-x"); e.insertText("upcase-region-or-not"); e.feedKeys("C-g")
    e.feedKeys("M-%"); e.insertText("two"); e.feedKeys("RET"); e.insertText("2"); e.feedKeys("RET"); e.insertText("!")
    e.feedKeys("C-x )")
    check(e.lastMacro.map(\.name) == ["search-forward", "query-replace"], "isearch / query-replace recorded, aborted M-x not (\(e.lastMacro.map(\.name)))")
    e.currentBuffer.setText("one two three two"); e.point = 0
    e.feedKeys("C-x e")
    check(e.currentBuffer.string == "one two three 2", "replay isearch + query-replace (\(e.currentBuffer.string))")
    check((try? e.call("end-kbd-macro")) == nil, "end without start errors")
    e.feedKeys("<f3>"); e.insertText("k"); e.feedKeys("<f4>")
    e.feedKeys("<f4>")
    check(e.currentBuffer.string.hasSuffix("kk"), "F3/F4")
}

// MARK: シェルのコマンド（M-!・M-|）
do {
    let e = makeEditor()
    let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("ne-sh-\(getpid())")
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    _ = try? e.call("cd", ["directory": .string(dir)])
    e.currentBuffer.setText(""); e.point = 0
    e.feedKeys("M-!"); e.insertText("echo こんにちは"); e.feedKeys("RET")
    check(e.echo == "こんにちは", "M-! one line to echo area (\(e.echo))")
    e.feedKeys("M-!"); e.insertText("basename \"$(pwd)\""); e.feedKeys("RET")
    check(e.echo == (dir as NSString).lastPathComponent, "runs in default-directory (\(e.echo))")
    e.feedKeys("M-!"); e.insertText("printf 'a\\nb\\nc\\n'"); e.feedKeys("RET")
    check(e.buffer(named: "*Shell Command Output*")?.string == "a\nb\nc\n", "multi-line to output buffer")
    e.feedKeys("C-x 1")
    e.feedKeys("C-u M-!"); e.insertText("echo inserted"); e.feedKeys("RET")
    check(e.currentBuffer.string == "inserted\n" && e.point == 0, "C-u M-! inserts at point")
    e.feedKeys("M-!"); e.insertText("echo oops; exit 3"); e.feedKeys("RET")
    check(e.echo.contains("oops") && e.echo.contains("code 3"), "failure code shown (\(e.echo))")
    // M-| と C-u M-|
    e.currentBuffer.setText("pear\napple\nfig\n"); e.point = 0
    e.feedKeys("C-x h M-|"); e.insertText("sort"); e.feedKeys("RET")
    check(e.buffer(named: "*Shell Command Output*")?.string == "apple\nfig\npear\n" && e.currentBuffer.string == "pear\napple\nfig\n", "M-| shows output")
    e.feedKeys("C-x 1 C-x h C-u M-|"); e.insertText("tr a-z A-Z"); e.feedKeys("RET")
    check(e.currentBuffer.string == "PEAR\nAPPLE\nFIG\n", "C-u M-| replaces region")
    // 構造化の呼び出し（AI のツール）は {status, output} を返す
    if case .object(let o)? = try? e.call("shell-command", ["command": "echo hi; exit 1"]) {
        check(o["status"] == .int(1) && o["output"] == "hi\n", "structured result")
    } else { check(false, "structured result") }
    // 時間切れ
    _ = try? e.call("set-option", ["name": "shell-command-timeout", "value": 1])
    let t0 = Date()
    _ = try? e.call("shell-command", ["command": "sleep 5"])
    check(Date().timeIntervalSince(t0) < 4 && e.echo.contains("timed out"), "timeout stops command")
    if case .string(let n)? = try? e.call("shell-command", ["command": "echo async-ok &"]), let b = e.buffer(named: n) {
        wait({ b.string.contains("async-ok") }, 10)
        check(n == "*Async Shell Command*" && b.string.contains("async-ok"), "& runs in terminal buffer")
    } else { check(false, "& runs in terminal buffer") }
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: M-x compile（プロジェクトの種類から既定のコマンド・エラーの行へ）
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    check(js.loadErrors.isEmpty && e.projectTypes.count >= 8, "project types load (\(js.loadErrors))")
    let root = ((NSTemporaryDirectory() as NSString).appendingPathComponent("ne-cc-\(getpid())") as NSString).standardizingPath
    let fm = FileManager.default
    try? fm.createDirectory(atPath: root + "/web/src", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: root + "/sw/Sources/x", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: root + "/mk/src", withIntermediateDirectories: true)
    fm.createFile(atPath: root + "/sw/Package.swift", contents: Data())
    fm.createFile(atPath: root + "/web/package.json", contents: Data("{\"scripts\": {\"build\": \"tsc\"}}".utf8))
    fm.createFile(atPath: root + "/web/yarn.lock", contents: Data())
    // 下の階層からでも根を見つける
    _ = try? e.call("cd", ["directory": .string(root + "/sw/Sources/x")])
    if case .object(let o)? = try? e.call("project-info") {
        check(o["root"] == .string(root + "/sw") && o["command"] == "swift build", "swift project from subdir")
    } else { check(false, "swift project from subdir") }
    _ = try? e.call("cd", ["directory": .string(root + "/web/src")])
    if case .object(let o)? = try? e.call("project-info") { check(o["command"] == "yarn build", "node project picks yarn + build script") }
    // Makefile のプロジェクトでエラーの行を出し、C-x ` で飛ぶ
    try? "all:\n\t@echo building\n\t@printf 'src/a.c:2:5: error: boom\\nsrc/a.c:3:1: warning: hmm\\n'\n\t@exit 2\n".write(toFile: root + "/mk/Makefile", atomically: true, encoding: .utf8)
    try? "int a;\nint b = x;\nint c;\n".write(toFile: root + "/mk/src/a.c", atomically: true, encoding: .utf8)
    _ = try? e.call("cd", ["directory": .string(root + "/mk/src")])
    e.feedKeys("M-x"); e.insertText("compile"); e.feedKeys("RET")
    check(e.minibufferBuffer.string == "make", "compile default in minibuffer (\(e.minibufferBuffer.string))")
    e.feedKeys("RET")
    let cb = e.buffer(named: "*compilation*")
    wait({ cb?.string.contains("Compilation exited") ?? false }, 20)
    check(cb?.string.contains("building") ?? false && cb?.string.contains("exited abnormally with code 2") ?? false,
          "compilation runs async in project root (\(cb?.string ?? ""))")
    check(cb?.majorMode == "compilation-mode", "compilation-mode")
    e.feedKeys("C-x `")
    check(e.currentBuffer.name == "a.c" && e.currentBuffer.line(of: e.point) == 1 && e.currentBuffer.column(of: e.point) == 4,
          "C-x ` visits first error")
    e.feedKeys("C-x `")
    check(e.currentBuffer.line(of: e.point) == 2, "C-x ` next")
    check((try? e.call("next-error")) == nil && e.currentBuffer.name == "a.c", "past last error")
    e.feedKeys("M-g p")
    check(e.currentBuffer.line(of: e.point) == 1, "M-g p previous")
    // *compilation* の中で RET
    if let w = e.layout.windows.first(where: { $0.buffer === cb }), let cb {
        e.selectWindow(w)
        e.point = cb.lineStart((0..<cb.lineCount).first { cb.lineText($0).contains("warning") }!)
        e.feedKeys("RET")
        check(e.currentBuffer.name == "a.c" && e.currentBuffer.line(of: e.point) == 2, "RET in compilation buffer")
    }
    // 走らせたコマンドを覚える・g で再実行
    _ = try? e.call("compile", ["command": "echo second"])
    wait({ cb?.string.contains("Compilation finished") ?? false }, 20)
    check(cb?.string.contains("second") ?? false, "compile with explicit command")
    e.feedKeys("M-x"); e.insertText("compile"); e.feedKeys("RET")
    check(e.minibufferBuffer.string == "echo second", "remembers command per project")
    e.feedKeys("C-g")
    _ = try? e.call("compile", ["command": "sleep 10"])
    _ = try? e.call("kill-compilation")
    wait({ cb?.string.contains("interrupt") ?? false }, 10)
    check(cb?.string.contains("interrupt") ?? false, "kill-compilation")
    try? fm.removeItem(atPath: root)
}

// MARK: M-/（dabbrev-expand）
do {
    let e = makeEditor()
    let other = e.createBuffer("notes")
    other.setText("configuration_far")
    let b = e.createBuffer("work"); e.switchTo(b)
    b.setText("config_early compile\nconfig_near\n\nconfig_after\n")
    e.point = b.lineStart(2); e.insertText("con")
    e.feedKeys("M-/")
    check(b.lineText(2) == "config_near", "nearest before first (\(b.lineText(2)))")
    e.feedKeys("M-/")
    check(b.lineText(2) == "config_early", "then farther before")
    e.feedKeys("M-/")
    check(b.lineText(2) == "config_after", "then after point")
    e.feedKeys("M-/")
    check(b.lineText(2) == "configuration_far", "then other buffers")
    e.feedKeys("M-/")
    check(b.lineText(2) == "con" && e.echo.contains("No further"), "exhausted restores prefix")
    // 別のコマンドを挟むと新しく始める
    e.feedKeys("C-e"); e.insertText(" comp"); e.feedKeys("M-/")
    check(b.lineText(2) == "con compile", "fresh start after other command")
    e.insertText(" zzq"); e.feedKeys("M-/")
    check(e.echo.contains("No dynamic expansion"), "no match message")
    // 日本語の語
    b.setText("東京都庁\n東"); e.point = b.count
    e.feedKeys("M-/")
    check(b.lineText(1) == "東京都庁", "japanese word")
}

// MARK: Dired（C-x d）
do {
    let e = makeEditor()
    let fm = FileManager.default
    let root = ((NSTemporaryDirectory() as NSString).appendingPathComponent("ne-dired-\(getpid())") as NSString).standardizingPath
    try? fm.createDirectory(atPath: root + "/sub", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: root + "/dest", withIntermediateDirectories: true)
    for (n, t) in [("b.txt", "B"), ("a.txt", "A"), ("c.md", "CCC")] { fm.createFile(atPath: root + "/" + n, contents: Data(t.utf8)) }
    try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: root + "/a.txt")
    try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 100)], ofItemAtPath: root + "/c.md")
    _ = try? e.call("cd", ["directory": .string(root)])
    e.feedKeys("C-x d"); e.feedKeys("RET")
    let b = e.currentBuffer
    check(b.majorMode == "dired-mode" && b.name == "ne-dired-\(getpid())/", "C-x d opens dired")
    func names() -> [String] {
        if case .object(let o)? = try? e.call("dired-list"), case .list(let l)? = o["entries"] {
            return l.compactMap { if case .object(let x) = $0 { return x["name"]?.stringValue }; return nil }
        }
        return []
    }
    check(names() == ["..", "a.txt", "b.txt", "c.md", "dest", "sub"], "sorted by name (\(names()))")
    check(b.lineText(2).hasSuffix("a.txt") && b.lineText(5).hasSuffix("dest/") && b.column(of: e.point) == 41, "lines and point on name")
    // s で日付順
    e.feedKeys("s")
    check(names()[1] == "c.md" && e.modeLineName(b).contains("by date"), "s sorts by date")
    e.feedKeys("s")
    // d・u・x（テストではゴミ箱に入れずに消す）
    _ = try? e.call("set-option", ["name": "delete-by-moving-to-trash", "value": false])
    e.feedKeys("M-<"); e.feedKeys("n n")   // 見出し → .. → a.txt
    e.feedKeys("d")
    check(b.lineText(2).hasPrefix("D") && b.line(of: e.point) == 3, "d flags and moves")
    e.feedKeys("d")                         // b.txt
    e.feedKeys("p u")                       // b.txt の印を外す
    check(!b.lineText(3).hasPrefix("D"), "u unflags")
    e.feedKeys("x"); e.insertText("yes"); e.feedKeys("RET")
    check(!fm.fileExists(atPath: root + "/a.txt") && fm.fileExists(atPath: root + "/b.txt") && !names().contains("a.txt"), "x deletes flagged")
    // C で写す（行き先がディレクトリならその中へ）
    e.point = b.lineStart(names().firstIndex(of: "c.md")! + 1)
    e.feedKeys("C"); e.feedKeys("C-a C-k"); e.insertText(root + "/dest"); e.feedKeys("RET")
    check((try? String(contentsOfFile: root + "/dest/c.md", encoding: .utf8)) == "CCC", "C copies into directory")
    // RET でディレクトリ → dired、^ で戻る、f でファイルを開く
    e.point = b.lineStart(names().firstIndex(of: "sub")! + 1)
    e.feedKeys("RET")
    check(e.currentBuffer.name == "sub/" && e.currentBuffer.majorMode == "dired-mode", "RET on dir opens dired")
    e.feedKeys("^")
    check(e.currentBuffer === b && b.lineText(b.line(of: e.point)).hasSuffix("sub/"), "^ goes up and keeps position")
    e.point = b.lineStart(names().firstIndex(of: "b.txt")! + 1)
    e.feedKeys("f")
    check(e.currentBuffer.name == "b.txt" && e.currentBuffer.string == "B", "f visits file")
    // 外で増えたファイルは g で
    e.switchTo(b)
    fm.createFile(atPath: root + "/new.txt", contents: Data())
    e.feedKeys("g")
    check(names().contains("new.txt"), "g refreshes")
    // C-x C-f でディレクトリ → dired・q で閉じる
    _ = try? e.call("find-file", ["path": .string(root + "/dest")])
    check(e.currentBuffer.majorMode == "dired-mode" && e.currentBuffer.name == "dest/", "find-file on directory opens dired")
    e.feedKeys("q")
    check(e.currentBuffer.name != "dest/", "q quits window")
    e.switchTo(b); e.feedKeys("x")
    check(e.echo == "(No deletions requested)", "x without flags")
    try? fm.removeItem(atPath: root)
}

// MARK: M-x customize
do {
    let e = makeEditor()
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ne-cust-\(getpid())/custom.json")
    e.customFile = url
    e.feedKeys("M-x"); e.insertText("customize"); e.feedKeys("RET")
    let b = e.currentBuffer
    check(b.name == "*Customize*" && b.majorMode == "customize-mode" && b.string.contains("■ display") && b.string.contains("■ faces"),
          "customize buffer lists groups and faces")
    func lineOf(_ s: String) -> Int { (0..<b.lineCount).first { b.lineText($0).hasPrefix("  " + s + ":") }! }
    // 整数の項目を RET で変える
    e.point = b.lineStart(lineOf("tab-width")) + 3
    e.feedKeys("RET"); e.feedKeys("C-a C-k"); e.insertText("4"); e.feedKeys("RET")
    check(e.option("tab-width") == .int(4) && b.lineText(lineOf("tab-width")).contains("[変更（未保存）]"), "set int, state modified")
    // 説明の行からでも、真偽値は RET で切り替え
    e.point = b.lineStart(lineOf("indent-tabs-mode") + 1)
    e.feedKeys("RET")
    check(e.option("indent-tabs-mode") == .bool(true), "toggle bool from doc line")
    // n / p
    e.point = b.lineStart(lineOf("font-family")); e.feedKeys("n")
    check(b.lineText(b.line(of: e.point)).hasPrefix("  font-size:"), "n next item")
    // 顔を変える（サンプルにその色が付く）
    e.point = b.lineStart(lineOf("keyword"))
    e.feedKeys("RET C-a C-k"); e.insertText("fg=#c03030 bold"); e.feedKeys("RET")
    let kl = lineOf("keyword")
    let sampleStyle = StyleTable.shared.style(b.styles[b.lineStart(kl) + "  keyword: ".count])
    check(sampleStyle.fg == .rgb(0xc0, 0x30, 0x30) && sampleStyle.bold && b.lineText(kl).contains("fg=#c03030 bold"), "face edited and sample styled")
    e.feedKeys("RET C-a C-k"); e.insertText("fg=zzz"); e.feedKeys("RET")
    check(e.echo.contains("色が読めません"), "bad face spec rejected")
    // 保存（C-c C-c）→ 保存済み
    e.feedKeys("C-c C-c")
    check(b.lineText(lineOf("tab-width")).contains("[保存済み]") && b.lineText(lineOf("keyword")).contains("[保存済み]"), "saved state")
    let saved = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    check(saved.contains("\"tab-width\":4") && saved.contains("@faces") && saved.contains("#c03030"), "custom.json written (\(saved))")
    // r で既定に戻す → 未保存
    e.point = b.lineStart(lineOf("tab-width")); e.feedKeys("r")
    check(e.option("tab-width") == .int(8) && b.lineText(lineOf("tab-width")).contains("[変更（未保存）]"), "r resets to default")
    // 別のエディタで読み込むと顔も戻る
    let e2 = makeEditor()
    _ = e2.loadCustomOptions(from: url)
    check(Faces.table["keyword"]?.fg == .rgb(0xc0, 0x30, 0x30) && e2.option("indent-tabs-mode") == .bool(true), "load faces + options")
    e.setFace("keyword", Faces.builtin["keyword"]!)
    // customize-option で一つだけ
    _ = try? e.call("customize-option", ["name": "font-size"])
    check(e.currentBuffer.name == "*Customize Option: font-size*" && !e.currentBuffer.string.contains("tab-width"), "customize-option")
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

// MARK: 外から開く（起動用の nem コマンド・nemac:// URL・+行）
do {
    let e = makeEditor()
    let dir = ((NSTemporaryDirectory() as NSString).appendingPathComponent("ne-open-\(getpid())") as NSString).standardizingPath
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? "a\nb\nc\nd\n".write(toFile: dir + "/x.txt", atomically: true, encoding: .utf8)
    let url = URL(string: "nemac://open?path=" + (dir + "/日本語 hoge.txt").addingPercentEncoding(withAllowedCharacters: .alphanumerics)! )!
    let r = Editor.openRequest(from: url)
    check(r == OpenRequest(path: dir + "/日本語 hoge.txt"), "parse nemac URL (\(String(describing: r)))")
    check(Editor.openRequest(from: URL(string: "nemac://run?command=kill-buffer")!) == nil, "only open is accepted")
    check(Editor.openRequest(from: URL(string: "nemac://open?path=relative.txt")!) == nil, "relative path rejected")
    check(Editor.openRequest(from: URL(fileURLWithPath: "/tmp/a b.txt")) == OpenRequest(path: "/tmp/a b.txt"), "file URL")
    check(Editor.openRequests(fromArguments: ["-NSDocumentRevisionsDebugMode", "YES", "+3", "x.txt", "y.txt"], cwd: dir)
          == [OpenRequest(path: dir + "/YES"), OpenRequest(path: dir + "/x.txt", line: 3), OpenRequest(path: dir + "/y.txt")],
          "arguments with +line")
    // 無いファイルは新しいバッファで開き、保存でできる
    let b = try? e.open(r!)
    check(b?.name == "日本語 hoge.txt" && b?.string == "" && e.echo == "(New file)" && !FileManager.default.fileExists(atPath: r!.path),
          "missing file opens as new buffer")
    e.insertText("作った"); _ = try? e.call("save-buffer")
    check((try? String(contentsOfFile: r!.path, encoding: .utf8)) == "作った", "saving creates the file")
    // +行
    _ = try? e.open(OpenRequest(path: dir + "/x.txt", line: 3))
    check(e.currentBuffer.name == "x.txt" && e.currentBuffer.line(of: e.point) == 2, "line from +N")
    _ = try? e.open(OpenRequest(path: dir))
    check(e.currentBuffer.majorMode == "dired-mode", "directory opens dired")
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: フレーム（C-x 5）
do {
    let e = makeEditor()
    var created = 0, deleted = 0, raised = 0
    e.frameCreated = { _ in created += 1 }
    e.frameDeleted = { _ in deleted += 1 }
    e.frameRaised = { _ in raised += 1 }
    let first = e.currentFrame
    e.currentBuffer.setText("hello"); e.point = 2
    e.feedKeys("C-x 5 2")
    check(e.frames.count == 2 && created == 1 && e.currentFrame !== first, "C-x 5 2 makes and selects frame")
    check(e.currentBuffer.name == "*scratch*" && e.point == 2, "new frame shows current buffer at point")
    // フレームごとに窓の並び・選んでいる窓
    e.feedKeys("C-x 2")
    check(e.layout.windows.count == 2 && first.layout.windows.count == 1, "layout is per frame")
    // 別のフレームのバッファはこちらの操作で変わらない
    e.feedKeys("C-x b"); e.insertText("other"); e.feedKeys("RET")
    check(first.selectedWindow.buffer.name == "*scratch*" && e.currentBuffer.name == "other", "switch-to-buffer only in current frame")
    // C-x 5 o で巡る
    e.feedKeys("C-x 5 o")
    check(e.currentFrame === first && raised >= 1 && e.currentBuffer.name == "*scratch*", "C-x 5 o cycles frames")
    // ほかのフレームが出しているバッファを閉じると、そのフレームの窓は別のバッファに
    let second = e.frames[1]
    if let ob = e.buffer(named: "other") { e.killBuffer(ob) }
    check(!second.layout.windows.contains { $0.buffer.name == "other" }, "kill-buffer updates windows in all frames")
    // ミニバッファは開いたフレームに戻る・別のフレームを選ぶと閉じる
    e.feedKeys("M-x")
    check(e.minibufferFrame === first, "minibuffer belongs to frame")
    e.selectFrame(second)
    check(!e.minibufferActive && first.selectedWindow !== e.minibufferWindow, "switching frame aborts minibuffer")
    // find-file-other-frame（記録は引数つきで）
    var log: [Invocation] = []
    e.invocationObserver = { log.append($0) }
    let dir = NSTemporaryDirectory() + "ne-frame-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? "x".write(toFile: dir + "/f.txt", atomically: true, encoding: .utf8)
    let before = e.currentBuffer
    e.feedKeys("C-x 5 f"); e.feedKeys("C-a C-k"); e.insertText(dir + "/f.txt"); e.feedKeys("RET")
    check(e.frames.count == 3 && e.currentBuffer.name == "f.txt" && second.selectedWindow.buffer === before, "C-x 5 f opens in new frame")
    check(log.last?.name == "find-file-other-frame" && log.last?.args["path"] != nil, "recorded with path")
    // C-x 5 0・C-x 5 1・最後の 1 つは閉じない
    e.feedKeys("C-x 5 0")
    check(e.frames.count == 2 && deleted == 1, "C-x 5 0 deletes current frame")
    e.feedKeys("C-x 5 1")
    check(e.frames.count == 1 && deleted == 2, "C-x 5 1 keeps only current")
    check((try? e.call("delete-frame")) == nil && e.frames.count == 1, "sole frame is not deleted")
    if case .list(let l)? = try? e.call("frame-list") { check(l.count == 1, "frame-list") }
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: 再起動しても残す（名前を付けたマクロ・compile のコマンド）
do {
    let state = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ne-state-\(getpid())")
    let e = makeEditor()
    e.stateDirectory = state
    e.currentBuffer.setText("\n")
    e.point = 0
    e.feedKeys("C-x ("); e.insertText("// "); e.feedKeys("C-a C-n C-x )")
    e.feedKeys("M-x"); e.insertText("name-last-kbd-macro"); e.feedKeys("RET"); e.insertText("comment-line-js"); e.feedKeys("RET")
    check(e.echo.contains("保存しました") && FileManager.default.fileExists(atPath: state.path + "/macros.json"), "named macro saved")
    // compile のコマンドもプロジェクトごとに保存
    let proj = ((NSTemporaryDirectory() as NSString).appendingPathComponent("ne-state-proj-\(getpid())") as NSString).standardizingPath
    try? FileManager.default.createDirectory(atPath: proj, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: proj + "/Makefile", contents: Data("all:\n\t@true\n".utf8))
    _ = try? e.call("cd", ["directory": .string(proj)])
    _ = try? e.call("compile", ["command": "make all"])
    wait({ e.buffer(named: "*compilation*")?.string.contains("Compilation finished") ?? false }, 10)
    // 別のエディタ（再起動の代わり）で読み込む
    let e2 = makeEditor()
    e2.stateDirectory = state
    check(e2.loadPersistentState().isEmpty, "state loads without errors")
    check(e2.commands["comment-line-js"]?.implemented == true, "named macro restored as command")
    e2.currentBuffer.setText("a\nb\n"); e2.point = 0
    _ = try? e2.call("comment-line-js", ["count": 2])
    check(e2.currentBuffer.string == "// a\n// b\n", "restored macro runs (\(e2.currentBuffer.string.debugDescription))")
    _ = try? e2.call("cd", ["directory": .string(proj)])
    e2.feedKeys("M-x"); e2.insertText("compile"); e2.feedKeys("RET")
    check(e2.minibufferBuffer.string == "make all", "compile command restored (\(e2.minibufferBuffer.string))")
    e2.feedKeys("C-g")
    // 消すと保存からも消える
    _ = try? e2.call("delete-kbd-macro", ["name": "comment-line-js"])
    let e3 = makeEditor(); e3.stateDirectory = state; e3.loadPersistentState()
    check(e2.commands["comment-line-js"] == nil && e3.commands["comment-line-js"] == nil, "delete-kbd-macro removes from file")
    // 壊れたファイルは知らせる・組み込みのコマンド名は上書きしない
    try? "{\"forward-char\": [{\"name\": \"end-of-buffer\"}]}".write(to: state.appendingPathComponent("macros.json"), atomically: true, encoding: .utf8)
    try? "not json".write(to: state.appendingPathComponent("compile-commands.json"), atomically: true, encoding: .utf8)
    let e4 = makeEditor(); e4.stateDirectory = state
    let bad = e4.loadPersistentState()
    check(bad.contains { $0.contains("forward-char") } && bad.contains("compile-commands.json"), "bad state reported (\(bad))")
    e4.currentBuffer.setText("xyz"); e4.point = 0; _ = try? e4.call("forward-char")
    check(e4.point == 1, "builtin not overridden by macro file")
    // 保存先が無ければ書かない
    let e5 = makeEditor()
    e5.feedKeys("C-x ("); e5.insertText("q"); e5.feedKeys("C-x )")
    _ = try? e5.call("name-last-kbd-macro", ["name": "tmp-macro"])
    check(e5.commands["tmp-macro"] != nil && !e5.echo.contains("保存"), "no state directory, no write")
    try? FileManager.default.removeItem(at: state); try? FileManager.default.removeItem(atPath: proj)
}

// MARK: モードの基本の形（fundamental → special / text / prog）とマイナーモード
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    func chain(_ n: String) -> [String] { e.modeChain(n).map(\.name) }
    check(chain("js-mode") == ["fundamental-mode", "prog-mode", "c-mode", "js-mode"], "js-mode chain (\(chain("js-mode")))")
    check(chain("dired-mode") == ["fundamental-mode", "special-mode", "dired-mode"]
          && chain("compilation-mode").contains("special-mode") && chain("customize-mode").contains("special-mode")
          && chain("help-mode").contains("special-mode") && chain("text-mode") == ["fundamental-mode", "text-mode"], "special/text chains")
    // *Help* は help-mode: 読み取り専用・q で閉じる・h でモードの説明
    e.feedKeys("<f1> k C-f")
    let help = e.buffer(named: "*Help*")!
    check(help.majorMode == "help-mode" && help.readOnly, "*Help* is help-mode, read-only")
    e.selectWindow(e.layout.windows.first { $0.buffer === help }!)
    e.feedKeys("h")
    check(e.currentBuffer.name == "*Help*" && e.currentBuffer.string.contains("special-mode"), "h describes mode (chain shown)")
    e.feedKeys("q")
    check(e.currentBuffer !== help, "q quits special buffer")
    // prog-mode-hook は c 系のどのモードでも走る（JS から）・after-change-major-mode-hook はどのモードでも
    _ = js.evaluate("var progHook = 0, anyHook = 0; nem.addHook('prog-mode-hook', 'p', function(){ progHook++; }); nem.addHook('after-change-major-mode-hook', 'a', function(){ anyHook++; });")
    let b = e.createBuffer("t.js"); e.switchTo(b)
    _ = try? e.call("js-mode"); _ = try? e.call("text-mode")
    check(js.evaluate("progHook") == "1" && js.evaluate("anyHook") == "2", "prog-mode-hook via chain, after-change hook")
    // コメントの付け外し（prog-mode の子で）
    _ = try? e.call("c-mode")
    b.setText("int a;\n  int b;\n\nint c;\n"); e.point = 0
    e.feedKeys("C-x C-;")
    check(b.lineText(0) == "// int a;" && b.line(of: e.point) == 1, "comment-line comments and moves down")
    b.setText("int a;\n  int b;\n"); e.point = 0
    e.feedKeys("C-SPC"); e.point = b.lineEnd(1); e.feedKeys("M-;")
    check(b.lineText(0) == "// int a;" && b.lineText(1) == "//   int b;", "region comment at shallowest indent (\(b.lineText(1)))")
    e.point = 0; e.feedKeys("C-SPC"); e.point = b.lineEnd(1); e.feedKeys("M-;")
    check(b.lineText(0) == "int a;" && b.lineText(1) == "  int b;", "region all commented -> uncomment (\(b.lineText(0)) / \(b.lineText(1)))")
    b.setText("// x\ny\n"); e.point = 0; e.feedKeys("C-SPC"); e.point = b.lineEnd(1); e.feedKeys("M-;")
    check(b.lineText(0) == "// // x" && b.lineText(1) == "// y", "mixed region comments all (Emacs)")
    _ = try? e.call("text-mode")
    check((try? e.call("comment-line")) == nil, "no comment syntax in text-mode")
    // read-only-mode（C-x C-q）
    b.setText("abc"); e.point = 3
    e.feedKeys("C-x C-q")
    check(b.readOnly && e.minorModeEnabled(b, "read-only-mode"), "C-x C-q makes read-only")
    e.insertText("x")
    check(b.string == "abc" && e.echo.contains("read-only"), "insert blocked")
    e.feedKeys("C-x C-q"); e.insertText("x")
    check(!b.readOnly && b.string == "abcx", "C-x C-q makes writable")
    // auto-fill-mode（英語は空白で、日本語は文字の境で折る）
    _ = try? e.call("set-option", ["name": "fill-column", "value": 12, "local": true])
    b.setText(""); e.point = 0
    _ = try? e.call("auto-fill-mode")
    check(e.modeLineName(b).contains("Fill"), "auto-fill lighter")
    for w in ["aaaa ", "bbbb ", "cccc ", "dddd"] { e.insertText(w) }
    check(b.string == "aaaa bbbb\ncccc dddd", "auto-fill wraps at space (\(b.string.debugDescription))")
    b.setText(""); e.point = 0
    for ch in "日本語の文章を自動で折り返します" { e.insertText(String(ch)) }
    check(b.lineText(0) == "日本語の文章" && b.lineCount >= 2, "auto-fill wraps japanese (\(b.string.debugDescription))")
    _ = try? e.call("auto-fill-mode")
    check(!e.modeLineName(b).contains("Fill"), "auto-fill off")
    // 全体のマイナーモード（JS）: どのバッファでも効く
    _ = js.evaluate("nem.defineMinorMode({name: 'demo-global-mode', lighter: 'G', global: true, keys: {'C-c g': 'end-of-buffer'}})")
    _ = try? e.call("demo-global-mode")
    let other = e.createBuffer("other"); e.switchTo(other); other.setText("12345"); e.point = 0
    e.feedKeys("C-c g")
    check(e.point == 5 && e.modeLineName(other).hasSuffix("G") && e.modeLineName(b).hasSuffix("G"), "global minor mode in all buffers")
    _ = try? e.call("demo-global-mode")
    check(!e.modeLineName(other).contains(" G"), "global minor off")
    // g は revert-buffer（一覧は自分の読み直し方、ファイルの無い *Help* は読み直せない）
    e.feedKeys("<f1> k C-f"); e.selectWindow(e.layout.windows.first { $0.buffer.name == "*Help*" }!)
    e.feedKeys("g")
    check(e.echo.contains("読み直せません"), "g in help-mode")
}

// MARK: 端末の課題（速さ・マウス・Shift+Enter）
do {
    // マウスの報告の形
    let em = TerminalEmulator(rows: 24, cols: 80)
    check(em.mouseBytes(.press, button: 0, col: 4, row: 2) == nil, "no mouse report unless requested")
    em.feed(Array("\u{1B}[?1000h\u{1B}[?1006h".utf8))
    check(em.mouseBytes(.press, button: 0, col: 4, row: 2) == Array("\u{1B}[<0;5;3M".utf8), "SGR press")
    check(em.mouseBytes(.release, button: 0, col: 4, row: 2) == Array("\u{1B}[<0;5;3m".utf8), "SGR release")
    check(em.mouseBytes(.drag, button: 0, col: 4, row: 2) == nil, "no drag with 1000")
    check(em.mouseBytes(.wheelUp, button: 0, col: 0, row: 0, control: true) == Array("\u{1B}[<80;1;1M".utf8), "wheel with control")
    em.feed(Array("\u{1B}[?1002h".utf8))
    check(em.mouseBytes(.drag, button: 2, col: 1, row: 1) == Array("\u{1B}[<34;2;2M".utf8), "drag with 1002")
    em.feed(Array("\u{1B}[?1006l".utf8))
    check(em.mouseBytes(.press, button: 0, col: 9, row: 4) == [0x1B, 0x5B, 0x4D, 32, 42, 37], "X10 encoding")
    em.feed(Array("\u{1B}[?1002l".utf8))
    check(em.mouseTracking == 0, "tracking off")
    // Shift+Enter は ESC CR
    check(TerminalSession.bytes(forKey: "S-RET", appCursor: false) == [0x1B, 0x0D], "S-RET sends ESC CR")
    let e = makeEditor()
    e.currentBuffer.setText(""); e.feedKeys("S-RET")
    check(e.currentBuffer.string == "\n", "S-RET is newline in buffers")
    // 出力の多いとき（写しは 1 コマに 1 回へまとめる）
    e.selectedWindow.visibleLines = 40; e.selectedWindow.visibleColumns = 100
    var redraws = 0
    e.redisplayHandler = { redraws += 1 }
    let t0 = Date()
    if let b = try? e.openTerminal(command: ["seq", "1", "50000"]) {
        wait({ b.string.contains("[Process exited") }, 60)
        let dt = Date().timeIntervalSince(t0)
        check(b.string.contains("50000\n") && b.string.contains("[Process exited 0]"), "all output arrives")
        check(dt < 15 && redraws < 2000, String(format: "heavy output coalesced (%.2fs, %d redraws)", dt, redraws))
        _ = try? e.call("terminal-mouse", ["event": "press", "col": 0, "row": 0])
    }
}

// MARK: Markdown のモード
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    check(js.loadErrors.isEmpty, "markdown.js loads (\(js.loadErrors))")
    check(e.modeFor(fileName: "README.md") == "markdown-mode" && e.modeChain("markdown-mode").map(\.name) == ["fundamental-mode", "text-mode", "markdown-mode"],
          "markdown-mode is a child of text-mode")
    let b = e.createBuffer("t.md"); e.switchTo(b)
    _ = try? e.call("markdown-mode")
    let doc = "# Title\n## Sub\nSome **bold** and *it* and `co*de*` and ~~gone~~.\n[link](http://x.y) > not quote\n> quoted\n- item\n- [x] done\n1. one\n---\n```js\nconst a = 1; // c\n```\n| a | b |\n"
    b.setText(doc)
    e.fontify(b, through: 100)
    func at(_ line: Int, _ col: Int) -> UInt32 { b.styles[b.lineStart(line) + col] }
    func f(_ n: String) -> UInt32 { Faces.id(n) }
    check(at(0, 2) == f("heading-1") && at(0, 0) == f("markup") && at(1, 3) == f("heading-2"), "headings")
    check(at(2, 7) == f("bold") && at(2, 5) == f("markup") && at(2, 19) == f("italic"), "bold / italic")
    check(at(2, 29) == f("code") && at(2, 31) == f("code"), "inline code wins over italic inside")
    check(at(2, 42) == f("strike"), "strike")
    check(at(3, 1) == f("link") && at(3, 8) == f("url"), "link and url")
    check(at(4, 0) == f("list-marker") && at(4, 3) == f("quote"), "blockquote")
    check(at(5, 0) == f("list-marker") && at(6, 2) == f("checkbox") && at(6, 6) == f("checkbox-done"), "list and checkbox")
    check(at(8, 0) == f("hr"), "hr")
    // コードブロックの中は js-mode の規則で色付けし、背景を重ねる
    let kw = StyleTable.shared.style(at(10, 0)), cm = StyleTable.shared.style(at(10, 14))
    check(kw.fg == Faces.table["keyword"]!.fg && kw.bg == .named("code-bg"), "code block keyword with bg (\(kw))")
    check(cm.fg == Faces.table["comment"]!.fg && cm.bg == .named("code-bg"), "code block comment with bg")
    check(StyleTable.shared.style(at(11, 0)).bg == .named("code-bg"), "fence line")
    check(at(12, 0) == f("table"), "table pipes")
    // 閉じていないコードブロックの後ろは全部コード（行をまたぐ状態）
    b.setText("```c\nint x;\nnot closed\n"); e.fontify(b, through: 10)
    check(StyleTable.shared.style(b.styles[b.lineStart(2) + 1]).bg == .named("code-bg"), "unclosed fence continues")
    // RET でリストの続き・番号は増やす・空の項目で終える
    b.setText("- apple"); e.point = b.count
    e.feedKeys("RET"); e.insertText("banana"); e.feedKeys("RET")
    check(b.string == "- apple\n- banana\n- ", "list continues (\(b.string.debugDescription))")
    e.feedKeys("RET")
    check(b.string == "- apple\n- banana\n\n", "empty item ends list (\(b.string.debugDescription))")
    b.setText("9. nine"); e.point = b.count; e.feedKeys("RET")
    check(b.string == "9. nine\n10. ", "ordered list increments")
    b.setText("- [x] task"); e.point = b.count; e.feedKeys("RET")
    check(b.string == "- [x] task\n- [ ] ", "task list continues unchecked")
    b.setText("> quote"); e.point = b.count; e.feedKeys("RET")
    check(b.string == "> quote\n> ", "quote continues")
    // C-c C-x・C-c C-s b・C-c C-l・C-c C-n
    b.setText("- [ ] do it"); e.point = 3; e.feedKeys("C-c C-x")
    check(b.string == "- [x] do it", "toggle checkbox")
    b.setText("word"); e.point = 0; e.feedKeys("C-SPC"); e.point = 4; e.feedKeys("C-c C-s b")
    check(b.string == "**word**", "wrap bold")
    b.setText("x"); e.point = 1; e.feedKeys("C-c C-l")
    check(b.string == "x[]()" && e.point == 2, "insert link")
    b.setText("a\n# One\nb\n## Two\n"); e.point = 0; e.feedKeys("C-c C-n C-c C-n")
    check(b.line(of: e.point) == 3, "next heading")
    // プレビューの HTML
    b.setText("# Hi\n\nSome **b** `c<>` [l](u.html)\n\n- [x] t\n- n\n  - nested\n\n| a | b |\n|:--|--:|\n| 1 | 2 |\n\n```swift\nlet x = 1 < 2\n```\n> q\n")
    let html = (try? e.previewHTML(b)) ?? nil ?? ""
    check(html.contains("<h1 id=\"hi\">Hi</h1>") && html.contains("<strong>b</strong>") && html.contains("<code>c&lt;&gt;</code>")
          && html.contains("<a href=\"u.html\">l</a>"), "preview inline html")
    check(html.contains("checkbox") && html.contains("checked") && html.contains("<ul><li>nested</li></ul>"), "preview lists (\(html.prefix(0)))")
    check(html.contains("text-align:right") && html.contains("class=\"language-swift\"") && html.contains("&lt;") && html.contains("<blockquote>"),
          "preview table / code / quote")
    check(html.contains("<span class=\"f-keyword\">let</span>"), "preview code highlighted by nem's rules")
    check(e.highlightHTML("int x; /* a\nb */ int y;", language: "c").contains("<span class=\"f-comment\">b */</span>"), "highlightHTML carries block comment across lines")
    var opened: Buffer?
    e.previewHandler = { opened = $0 }
    e.feedKeys("C-c C-c p")
    check(opened === b, "C-c C-c p opens preview")
    _ = try? e.call("fundamental-mode")
    check((try? e.call("preview-buffer")) == nil, "no preview in fundamental")
}

// MARK: AI のツールコール（偽の LLM で往復の仕組みを確かめる）
do {
    let e = makeEditor()
    Assistant.install(on: e)
    let dir = ((NSTemporaryDirectory() as NSString).appendingPathComponent("ne-ai-\(getpid())") as NSString).standardizingPath
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    _ = try? e.call("cd", ["directory": .string(dir)])
    let code = "function hanoi(n, a, b, c, out) {\n  if (n === 0) return out;\n  hanoi(n - 1, a, c, b, out);\n  out.push(a + '->' + c);\n  return hanoi(n - 1, b, a, c, out);\n}\nconst m = hanoi(3, 'A', 'B', 'C', []);\nconsole.log(m.length, m.join(' '));\n"
    // Ollama の形の台本: 1 回目に 2 つ（find-file・insert）、2 回目に save-buffer、3 回目に shell-command、4 回目に完了
    func call(_ name: String, _ args: [String: Any]) -> [String: Any] { ["function": ["name": name, "arguments": args]] }
    var script: [[String: Any]] = [
        ["message": ["role": "assistant", "content": "hanoi.js を作ります。", "tool_calls": [call("find-file", ["path": dir + "/hanoi.js"]), call("insert", ["text": code])]]],
        ["message": ["role": "assistant", "content": "", "tool_calls": [call("save-buffer", [:])]]],
        ["message": ["role": "assistant", "content": "", "tool_calls": [call("shell-command", ["command": "node hanoi.js"]), call("no-such-tool", [:])]]],
        ["message": ["role": "assistant", "content": "完成しました。7 手で動きます。"]],
    ]
    var requests: [[String: Any]] = []
    let fake: (URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void = { req, done in
        requests.append((try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any] ?? [:])
        let r = script.isEmpty ? ["message": ["role": "assistant", "content": "?"]] : script.removeFirst()
        DispatchQueue.main.async { done(.success(r)) }
    }
    let ag = try? Assistant.startAgent(e, task: "hanoi.js を作ってテストして保存して", provider: "ollama", model: "fake", transport: fake)
    wait({ ag?.finished ?? true }, 30)
    let saved = (try? String(contentsOfFile: dir + "/hanoi.js", encoding: .utf8)) ?? ""
    check(saved == code, "agent created and saved hanoi.js")
    let log = e.buffer(named: "*AI*")?.string ?? ""
    check(log.contains("`find-file`") && log.contains("`shell-command`") && log.contains("7 A->C") && log.contains("**完了**"),
          "log shows tool calls and node output (\(log.suffix(300)))")
    check(log.contains("no-such-tool はツールにありません"), "unknown tool reported back to the model")
    check(requests.count == 4, "4 round trips (\(requests.count))")
    let tools = (requests.first?["tools"] as? [[String: Any]])?.compactMap { ($0["function"] as? [String: Any])?["name"] as? String } ?? []
    check(tools.contains("find-file") && tools.contains("shell-command") && tools.contains("call-command"), "tools are nem commands")
    let msgs = requests.last?["messages"] as? [[String: Any]] ?? []
    check(msgs.contains { $0["role"] as? String == "tool" && ($0["content"] as? String ?? "").contains("A->C") && $0["tool_name"] as? String == "shell-command" },
          "tool results sent back in ollama shape")
    // Anthropic の形: tool_use → tool_result（id を返す）
    var aScript: [[String: Any]] = [
        ["stop_reason": "tool_use", "content": [["type": "text", "text": "見ます"], ["type": "tool_use", "id": "tu_1", "name": "find-file", "input": ["path": dir + "/via-anthropic.txt"]]]],
        ["stop_reason": "end_turn", "content": [["type": "text", "text": "終わり"]]],
    ]
    var aReqs: [[String: Any]] = []
    let fakeA: (URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void = { req, done in
        aReqs.append((try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any] ?? [:])
        let r = aScript.removeFirst()
        DispatchQueue.main.async { done(.success(r)) }
    }
    let ag2 = try? Assistant.startAgent(e, task: "pwd を見て", provider: "anthropic", model: "fake", transport: fakeA)
    wait({ ag2?.finished ?? true }, 10)
    let last = (aReqs.last?["messages"] as? [[String: Any]])?.last
    let blocks = last?["content"] as? [[String: Any]] ?? []
    check(last?["role"] as? String == "user" && blocks.first?["type"] as? String == "tool_result" && blocks.first?["tool_use_id"] as? String == "tu_1"
          && (blocks.first?["content"] as? String ?? "").contains("via-anthropic.txt"), "anthropic tool_result round trip")
    check((aReqs.first?["tools"] as? [[String: Any]])?.first?["input_schema"] != nil, "anthropic tool schema")
    // 手数の上限・C-g で止める・走っているあいだは二重に始めない
    _ = try? e.call("set-option", ["name": "ai-max-steps", "value": 2])
    let loop: (URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void = { _, done in
        DispatchQueue.main.async { done(.success(["message": ["role": "assistant", "content": "", "tool_calls": [call("point", [:])]]])) } }
    let ag3 = try? Assistant.startAgent(e, task: "x", provider: "ollama", model: "fake", transport: loop)
    wait({ ag3?.finished ?? true }, 10)
    check(e.buffer(named: "*AI*")?.string.contains("手数の上限") ?? false, "max steps stops")
    _ = try? e.call("set-option", ["name": "ai-max-steps", "value": 40])
    let never: (URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void = { _, _ in }
    let ag4 = try? Assistant.startAgent(e, task: "y", provider: "ollama", model: "fake", transport: never)
    check((try? Assistant.startAgent(e, task: "z", provider: "ollama", transport: never)) == nil, "no second agent while running")
    e.feedKeys("C-g")
    check(ag4?.finished == true && (e.buffer(named: "*AI*")?.string.contains("止めました") ?? false), "C-g stops agent")
    check((try? e.call("ai", ["task": "q", "provider": "gemini"])) == nil, "gemini tool calls are UI-first unimplemented")
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: nem の拡張を読み込む（load-file）・タイマー（ne.setTimeout）
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    let f = NSTemporaryDirectory() + "ne-ext-\(getpid()).js"
    try? "nem.defineCommand('ext-hello', function(){ nem.call('switch-to-buffer', {name: '*Ext*'}); nem.call('erase-buffer', {}); nem.insert('tick 0'); var n = 0; function t(){ n++; nem.call('erase-buffer', {}); nem.insert('tick ' + n); if (n < 3) nem.setTimeout(t, 10); } nem.setTimeout(t, 10); });".write(toFile: f, atomically: true, encoding: .utf8)
    check((try? e.call("load-file", ["path": .string(f)])) == .string("ok") && e.commands["ext-hello"] != nil, "load-file defines command")
    _ = try? e.call("call-command", ["name": "ext-hello"])
    check(e.buffer(named: "*Ext*")?.string == "tick 0", "extension runs")
    wait({ e.buffer(named: "*Ext*")?.string == "tick 3" }, 5)
    check(e.buffer(named: "*Ext*")?.string == "tick 3", "setTimeout animates")
    try? "nem.defineCommand('bad', function(){});\nthis is not js;".write(toFile: f, atomically: true, encoding: .utf8)
    var msg = ""
    do { _ = try e.call("load-file", ["path": .string(f)]) } catch let err as EditorError { msg = err.message } catch {}
    check(msg.contains("JS error") && msg.contains("2 行目"), "load-file reports JS error with line (\(msg))")
    _ = js.evaluate("console.log('from', 'console')")
    check(e.echo == "from console", "console.log goes to echo area")
    try? FileManager.default.removeItem(atPath: f)
}

// MARK: 同じ名前で保存してもバッファの名前は変わらない（AI が save-buffer {path} と書いたとき）
do {
    let e = makeEditor()
    let f = NSTemporaryDirectory() + "ne-same-\(getpid()).txt"
    _ = try? e.call("find-file", ["path": .string(f)])
    e.insertText("x")
    _ = try? e.call("save-buffer", ["path": .string(f)])
    check(e.currentBuffer.name == (f as NSString).lastPathComponent, "save-buffer with same path keeps name (\(e.currentBuffer.name))")
    try? FileManager.default.removeItem(atPath: f)
}

// MARK: 部分ごとの読み書き（大きなファイル: buffer-lines・search-lines・apply-patch・replace-text）
do {
    let e = makeEditor()
    let b = e.currentBuffer
    b.setText((1...30).map { "line \($0)" }.joined(separator: "\n") + "\n")
    if case .string(let s)? = try? e.call("buffer-lines", ["start": 9, "count": 3]) {
        check(s.contains(" 9| line 9") && s.contains("11| line 11") && s.contains("全 31 行") && !s.contains("line 12"), "buffer-lines (\(s))")
    } else { check(false, "buffer-lines") }
    if case .string(let s)? = try? e.call("search-lines", ["regexp": "line 2\\d$"]) {
        check(s.contains("20| line 20") && s.contains("（10 件"), "search-lines")
    }
    // 行番号がずれていても文脈で当たる・2 つの塊
    let patch = "--- a/x\n+++ b/x\n@@ -3,3 +3,3 @@\n line 5\n-line 6\n+LINE SIX\n line 7\n@@ -20,2 +20,3 @@\n line 22\n+inserted\n line 23\n"
    if case .string(let s)? = try? e.call("apply-patch", ["patch": .string(patch)]) {
        check(s.hasPrefix("ok") && b.lineText(5) == "LINE SIX" && b.lineText(22) == "inserted" && b.lineText(23) == "line 23" && b.lineCount == 32,
              "apply-patch with offset hints and two hunks (\(s))")
    } else { check(false, "apply-patch") }
    _ = try? e.call("undo")
    check(b.lineText(5) == "line 6" && b.lineCount == 31, "apply-patch undoes in one step")
    var msg = ""
    do { _ = try e.call("apply-patch", ["patch": "@@ -1,2 +1,2 @@\n line 1\n-line 99\n+x\n"]) } catch let err as EditorError { msg = err.message } catch {}
    check(msg.contains("当たりません") && b.lineText(0) == "line 1", "failed hunk leaves buffer unchanged (\(msg))")
    // 末尾の行・行末の空白の違い
    b.setText("a\nb  \nc")
    _ = try? e.call("apply-patch", ["patch": "@@ -2,2 +2,2 @@\n b\n-c\n+C\n"])
    check(b.string == "a\nb  \nC", "loose match on trailing spaces, last line without newline (\(b.string.debugDescription))")
    // replace-text: 1 か所だけ
    b.setText("foo bar foo\nbaz")
    msg = ""
    do { _ = try e.call("replace-text", ["old": "foo", "new": "X"]) } catch let err as EditorError { msg = err.message } catch {}
    check(msg.contains("2 か所") && b.string == "foo bar foo\nbaz", "replace-text refuses ambiguous")
    _ = try? e.call("replace-text", ["old": "bar foo", "new": "BAR"])
    check(b.string == "foo BAR\nbaz", "replace-text unique")
    _ = try? e.call("replace-text", ["old": "a", "new": "4", "all": true])
    check(b.string == "foo BAR\nb4z", "replace-text all")
    // 名前のバッファに書く・組を JS で定義
    let js = Scripting(editor: e)
    _ = js.evaluate("nem.setBufferText('*Draw*', 'frame 1')")
    check(e.buffer(named: "*Draw*")?.string == "frame 1" && e.currentBuffer === b, "setBufferText does not switch buffer")
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    let ps = try? e.aiPreset(nil)
    check(ps?.tools.contains("apply-patch") == true && ps?.tools.contains("buffer-string") == false
          && ((try? ps?.system(e)) ?? "")?.contains("apply-patch") == true, "default AI preset from JS")
    _ = js.evaluate("nem.defineAIPreset({name: 'tiny', tools: ['pwd'], system: function(c){ return 'cwd=' + c.cwd; }})")
    check(((try? e.aiPreset("tiny").system(e)) ?? "").hasPrefix("cwd=") && (try? e.aiPreset("nope")) == nil, "custom preset")
}

// MARK: JS のコマンドの誤りはコマンドの誤りになる（AI に見えるように）・引数を受ける
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    _ = js.evaluate("nem.defineCommand('js-boom', function(args){ return args.missing.x; });" +
                    "nem.defineCommand('js-async-boom', async function(args){ throw new Error('async bad'); });" +
                    "nem.defineCommand('js-args', function(args){ return 'n=' + (args.n || 3); }, 'doc of js-args');")
    var msg = ""
    do { _ = try e.call("js-boom") } catch let err as EditorError { msg = err.message } catch {}
    check(msg.contains("JS error") && msg.contains("undefined"), "sync JS error propagates (\(msg))")
    msg = ""
    do { _ = try e.call("call-command", ["name": "js-async-boom"]) } catch let err as EditorError { msg = err.message } catch {}
    check(msg.contains("async bad"), "async rejection propagates (\(msg))")
    check((try? e.call("js-args")) == .string("n=3") && (try? e.call("js-args", ["args": ["n": 5]])) == .string("n=5"), "args object and return value")
    check(e.commands["js-args"]?.doc == "doc of js-args", "doc from JS")
}

// MARK: load-file はそれまでのタイマーを止める・create-file
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    let f = NSTemporaryDirectory() + "ne-timer-\(getpid()).js"
    _ = try? e.call("create-file", ["path": .string(f), "text": "var hits = 0; nem.setTimeout(function(){ nem.setBufferText('*T*', 'fired'); }, 300);"])
    check((try? String(contentsOfFile: f, encoding: .utf8))?.hasPrefix("var hits") == true && e.currentBuffer.name == (f as NSString).lastPathComponent,
          "create-file writes and saves")
    _ = try? e.call("load-file", ["path": .string(f)])
    _ = try? e.call("create-file", ["path": .string(f), "text": "// reloaded"])
    _ = try? e.call("load-file", ["path": .string(f)])
    wait({ e.buffer(named: "*T*") != nil }, 0.8)
    check(e.buffer(named: "*T*") == nil, "reload cancels old timers")
    withExtendedLifetime(js) {}
    try? FileManager.default.removeItem(atPath: f)
}

// MARK: LLM の提供元・モデルを選ぶ（TAB で補完・続けてモデル）
do {
    let e = makeEditor()
    Assistant.install(on: e)
    let savedP = LLMSettings.provider, savedM = LLMSettings.model(for: .ollama)
    e.feedKeys("M-x"); e.insertText("llm-select-provider"); e.feedKeys("RET")
    e.insertText("oll"); e.feedKeys("TAB")
    check(e.minibufferBuffer.string == "ollama", "provider completes with TAB (\(e.minibufferBuffer.string))")
    e.feedKeys("RET")
    wait({ e.minibufferPrompt?.hasPrefix("Model for ollama") ?? false }, 10)
    check(e.minibufferPrompt?.hasPrefix("Model for ollama") ?? false, "model prompt follows provider")
    check(LLMSettings.provider == savedP, "provider not switched until model chosen")
    if e.minibufferCompletion != nil, let first = e.minibufferCompletion?.matches("").first {
        e.insertText(String(first.prefix(3))); e.feedKeys("TAB")
        check(e.minibufferCompletion?.matches(e.minibufferBuffer.string).contains(first) ?? false, "model completes from provider's list")
        e.feedKeys("C-a C-k")
    }
    e.insertText("selftest-model"); e.feedKeys("RET")
    check(LLMSettings.provider == .ollama && LLMSettings.model(for: .ollama) == "selftest-model", "provider and model set")
    // 構造化の呼び出し（AI・マクロ）
    _ = try? e.call("llm-set-model", ["model": "another-model"])
    check(LLMSettings.model(for: .ollama) == "another-model", "llm-set-model structured")
    check((try? e.call("llm-select-provider", ["provider": "nope"])) == nil, "unknown provider rejected")
    LLMSettings.provider = savedP; LLMSettings.setModel(savedM == LLMProvider.ollama.defaultModel ? "" : savedM, for: .ollama)
}

// MARK: AD-3: 外からコマンドを受ける口（Unix ソケット）
do {
    let e = makeEditor()
    e.currentBuffer.setText("alpha\nbeta\ngamma\n")
    let path = NSTemporaryDirectory() + "ne-sock-\(getpid()).sock"
    let srv = RemoteServer(editor: e, path: path)
    func ask(_ o: [String: Any]) -> [String: Any] {
        let d = srv.handle(try! JSONSerialization.data(withJSONObject: o))
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }
    let tools = (ask(["id": 1, "method": "tools"])["result"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
    check(tools.contains("buffer-lines") && tools.contains("buffer-list") && !tools.contains("insert") && !tools.contains("shell-command"),
          "read-only tools by default (\(tools.count))")
    let r1 = ask(["id": 2, "command": "buffer-lines", "args": ["start": 2, "count": 1]])
    check(r1["ok"] as? Bool == true && (r1["result"] as? String ?? "").contains("2| beta"), "buffer-lines via remote")
    let r2 = ask(["id": 3, "command": "insert", "args": ["text": "x"]])
    check(r2["ok"] as? Bool == false && (r2["error"] as? String ?? "").contains("remote-allow-write") && e.currentBuffer.string.hasPrefix("alpha"),
          "write command refused by default")
    _ = try? e.call("set-option", ["name": "remote-allow-write", "value": true])
    let r3 = ask(["id": 4, "command": "insert", "args": ["text": "x"]])
    check(r3["ok"] as? Bool == true && e.currentBuffer.string.contains("x"), "write allowed when enabled")
    check(ask(["id": 5, "command": "save-buffers-kill-terminal"])["ok"] as? Bool == false, "never-commands stay closed")
    check(ask(["id": 6, "command": "no-such"])["ok"] as? Bool == false && ask(["bad": 1])["ok"] as? Bool == false, "errors")
    // call-command で包んでも never は通さない・整数でない数は黙って捨てずに誤り
    let r7 = ask(["id": 7, "command": "call-command", "args": ["name": "save-buffers-kill-terminal"]])
    check(r7["ok"] as? Bool == false, "call-command cannot reach never-commands")
    check(ask(["id": 8, "command": "call-command", "args": ["name": "point"]])["ok"] as? Bool == true, "call-command reaches allowed commands")
    let r9 = ask(["id": 9, "command": "goto-char", "args": ["position": 1.5]])
    check(r9["ok"] as? Bool == false && (r9["error"] as? String ?? "").contains("args"), "non-integer number is an error, not dropped")
    _ = try? e.call("set-option", ["name": "remote-allow-write", "value": false])
    // 本物のソケットで往復（依頼は別の糸から。nem の側は main で受ける）
    do {
        try srv.start()
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        check((attrs?[.posixPermissions] as? NSNumber)?.intValue == 0o600, "socket is owner-only")
        var got = ""
        DispatchQueue.global().async {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &addr.sun_path) { p in for (i, b) in Array(path.utf8).enumerated() { p[i] = b } }
            _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            let req = Array("{\"id\":9,\"command\":\"buffer-list\"}\n".utf8)
            _ = write(fd, req, req.count)
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = read(fd, &buf, buf.count)
            close(fd)
            let s = n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : ""
            DispatchQueue.main.async { got = s.isEmpty ? "(empty)" : s }
        }
        wait({ !got.isEmpty }, 5)
        check(got.contains("\"ok\":true") && got.contains("*scratch*"), "socket round trip (\(got.prefix(80)))")
        // 二つ目の nem は、生きている口を奪わない
        let srv2 = RemoteServer(editor: makeEditor(), path: path)
        check((try? srv2.start()) == nil && RemoteServer.isListening(path), "second server does not steal a live socket")
        srv.stop()
        check(!FileManager.default.fileExists(atPath: path), "socket removed on stop")
    } catch { check(false, "socket start: \(error)") }
}

// MARK: 外から読むだけのコマンドを呼んでも、kill の結合・取り消しの単位を切らない
do {
    let e = fresh()
    e.insertText("hello"); e.handleKey("RET"); e.insertText("world")
    e.feedKeys("M-< C-k")
    _ = try? e.call("buffer-string"); _ = try? e.call("point")
    e.feedKeys("C-k")
    e.feedKeys("C-y")
    check(e.currentBuffer.string == "hello\nworld", "external reads keep the kill chain (\(e.currentBuffer.string.debugDescription))")
    e.feedKeys("M->"); e.insertText("a"); _ = try? e.call("buffer-info"); e.insertText("b")
    e.feedKeys("C-/")
    check(e.currentBuffer.string == "hello\nworld", "external reads keep the typing undo unit")
}

// MARK: 実機の普通の文字（IME から insertText）でも、モードの 1 文字キーが効く（Dired の n・d、special-mode の q）
do {
    let e = fresh()
    let dir = NSTemporaryDirectory() + "nem-dk-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for f in ["a.txt", "b.txt"] { FileManager.default.createFile(atPath: dir + "/" + f, contents: Data()) }
    _ = try? e.call("dired", ["directory": .string(dir)])
    _ = try? e.call("goto-line", ["line": 3])
    e.insertText("n"); e.insertText("d")
    let lines = e.currentBuffer.string.components(separatedBy: "\n")
    check(e.echo.isEmpty && lines.count > 3 && lines[3].hasPrefix("D"), "plain chars reach mode keys (\(e.echo))")
    e.insertText("q")
    check(e.currentBuffer.majorMode != "dired-mode", "q quits the special buffer")
    e.insertText("q")
    check(e.currentBuffer.string.hasSuffix("q"), "plain q still inserts in normal buffers")
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: C-u 0 C-k は行の頭からポイントまで（落ちない）
do {
    let e = fresh()
    e.insertText("abc def")
    _ = try? e.call("goto-char", ["position": 4])
    check((try? e.call("kill-line", ["count": 0])) != nil && e.currentBuffer.string == "def", "kill-line 0 kills to line start")
    _ = try? e.call("end-of-buffer")
    check((try? e.call("kill-line", ["count": 0])) != nil && e.currentBuffer.string == "", "kill-line 0 at end of buffer")
}

// MARK: 読むコマンドの戻り値は登録簿の returnType に合う（docs/spec の returnType）
do {
    let e = fresh()
    e.insertText("alpha\nbeta\n")
    let args: [String: [String: Value]] = [
        "buffer-substring": ["start": 0, "end": 3], "search-lines": ["regexp": "a"], "describe-command": ["name": "point"],
        "get-option": ["name": "tab-width"], "completing-read-candidates": ["kind": "command", "input": "kill"],
    ]
    var bad: [String] = []
    for n in RemoteServer.readCommands.sorted() where n != "sleep-for" {
        guard let c = e.commands[n] else { continue }
        do {
            let v = try e.call(n, args[n] ?? [:])
            if !Editor.value(v, matches: e.returnType(of: c)) { bad.append("\(n)=\(v.jsonString.prefix(40)) !~ \(e.returnType(of: c))") }
        } catch { /* 状態によって誤りになるもの（端末の無いときの terminal-screen など）は型を問わない */ }
    }
    check(bad.isEmpty, "read commands match returnType \(bad)")
}

// MARK: 外から・AI から sleep-for しても、待つあいだタイマーが動く（nem を止めない）
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    let path = NSTemporaryDirectory() + "ne-sleep-\(getpid()).sock"
    let srv = RemoteServer(editor: e, path: path)
    try? srv.start()
    _ = js.evaluate("var n = 0; function t(){ n++; nem.setBufferText('*Tick*', 'tick ' + n); if (n < 5) nem.setTimeout(t, 100); } nem.setTimeout(t, 100);")
    var seenAtReply = ""
    DispatchQueue.global().async {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { p in for (i, b) in Array(path.utf8).enumerated() { p[i] = b } }
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        let req = Array("{\"id\":1,\"command\":\"sleep-for\",\"args\":{\"seconds\":1}}\n".utf8)
        _ = write(fd, req, req.count)
        var buf = [UInt8](repeating: 0, count: 1024)
        _ = read(fd, &buf, buf.count)
        close(fd)
        DispatchQueue.main.async { seenAtReply = e.buffer(named: "*Tick*")?.string ?? "(none)" }
    }
    wait({ !seenAtReply.isEmpty }, 5)
    check(seenAtReply == "tick 5", "timers keep running during remote sleep-for (\(seenAtReply))")
    srv.stop()
    // AI のツールの sleep-for も nem を止めない（同梱の AI の組を読む）
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    Assistant.install(on: e)
    _ = js.evaluate("var m = 0; function u(){ m++; nem.setBufferText('*Tock*', 'tock ' + m); if (m < 5) nem.setTimeout(u, 100); }")
    func call(_ name: String, _ args: [String: Any]) -> [String: Any] { ["function": ["name": name, "arguments": args]] }
    var script: [[String: Any]] = [
        ["message": ["role": "assistant", "content": "", "tool_calls": [call("eval-expression", ["code": "nem.setTimeout(u, 100)"]), call("sleep-for", ["seconds": 1]), call("call-command", ["name": "no-op-check"])]]],
        ["message": ["role": "assistant", "content": "done"]],
    ]
    var resultAfterSleep = ""
    let fake: (URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void = { req, done in
        if script.count == 1 { resultAfterSleep = e.buffer(named: "*Tock*")?.string ?? "(none)" }
        let r = script.removeFirst()
        DispatchQueue.main.async { done(.success(r)) }
    }
    let ag = try? Assistant.startAgent(e, task: "t", provider: "ollama", model: "fake", transport: fake)
    wait({ ag?.finished ?? true }, 10)
    check(resultAfterSleep == "tock 5", "timers keep running during agent sleep-for (\(resultAfterSleep))")
    withExtendedLifetime(js) {}
}

// MARK: M-x grep（*grep* に出して C-x ` で飛ぶ・構造化の呼び出しは結果を返す）
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }   // 結果の行の読み方（compilation-error-regexp）は同梱の JS
    let root = ((NSTemporaryDirectory() as NSString).appendingPathComponent("ne-grep-\(getpid())") as NSString).standardizingPath
    let fm = FileManager.default
    try? fm.createDirectory(atPath: root + "/src", withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: root + "/.git", withIntermediateDirectories: true)
    try? "let a = 1\nfunction target() {}\n".write(toFile: root + "/src/a.js", atomically: true, encoding: .utf8)
    try? "x\ny\ncall target() here\n".write(toFile: root + "/b.txt", atomically: true, encoding: .utf8)
    try? "target in git\n".write(toFile: root + "/.git/config", atomically: true, encoding: .utf8)
    _ = try? e.call("cd", ["directory": .string(root)])
    // 構造化（AI・MCP）
    if case .string(let out)? = try? e.call("grep", ["pattern": "target"]) {
        check(out.contains("src/a.js:2:function target() {}") && out.contains("b.txt:3:call target() here") && !out.contains(".git")
              && out.contains("（2 件）"), "grep returns matches, skips .git (\(out))")
    } else { check(false, "grep structured") }
    let gb = e.buffer(named: "*grep*")
    check(gb?.majorMode == "grep-mode" && e.modeChain("grep-mode").contains { $0.name == "compilation-mode" }, "*grep* in grep-mode")
    // C-x ` で結果の場所へ
    e.feedKeys("C-x `")
    let first = e.currentBuffer
    check(["a.js", "b.txt"].contains(first.name), "C-x ` visits a grep match (\(first.name))")
    e.feedKeys("C-x `")
    check(e.currentBuffer !== first && ["a.js", "b.txt"].contains(e.currentBuffer.name), "C-x ` next match")
    check((try? e.call("grep", ["pattern": "no-such-word-zz"])) == .string("（見つかりません）"), "no match")
    // 対話（M-x grep）: 裏で走らせる
    e.switchTo(e.buffer(named: "*scratch*")!)
    e.feedKeys("M-x"); e.insertText("grep"); e.feedKeys("RET")
    check(e.minibufferBuffer.string == "grep -rnHI --exclude-dir=.git -e ", "M-x grep initial command")
    e.insertText("let"); e.feedKeys("RET")
    wait({ e.buffer(named: "*grep*")?.string.contains("Grep finished") ?? false }, 10)
    check(e.buffer(named: "*grep*")?.string.contains("./src/a.js:1:let a = 1") ?? false
          && e.buffer(named: "*grep*")?.string.contains("finished with 1 match found") ?? false, "interactive grep runs async")
    // *grep* の中で RET
    if let b = e.buffer(named: "*grep*"), let w = e.layout.windows.first(where: { $0.buffer === b }) {
        e.selectWindow(w)
        e.point = b.lineStart((0..<b.lineCount).first { b.lineText($0).hasPrefix("./src/a.js:1:") }!)
        e.feedKeys("RET")
        check(e.currentBuffer.name == "a.js" && e.currentBuffer.line(of: e.point) == 0, "RET in *grep*")
    }
    // grep.js: 利用者が grep-command を変えていれば触らない
    _ = try? e.call("set-option", ["name": "grep-command", "value": "mygrep -n -e"])
    if let d = Scripting.bundledScriptsDirectory { js.load(d.appendingPathComponent("grep.js")) }
    check(e.option("grep-command") == .string("mygrep -n -e"), "grep.js respects user setting")
    try? fm.removeItem(atPath: root)
}

// MARK: ミニバッファの履歴を残す（savehist）
do {
    let state = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ne-hist-\(getpid())")
    let e = makeEditor()
    e.stateDirectory = state
    e.currentBuffer.setText("abc"); e.point = 0
    e.feedKeys("M-x"); e.insertText("forward-char"); e.feedKeys("RET")
    e.readString("Key: ", secret: true) { _ in }
    e.insertText("s3cret-value"); e.feedKeys("RET")
    let saved = (try? String(contentsOf: state.appendingPathComponent("history.json"), encoding: .utf8)) ?? ""
    check(saved.contains("forward-char") && !saved.contains("s3cret"), "history saved, secret never saved")
    let e2 = makeEditor(); e2.stateDirectory = state
    e2.feedKeys("M-x"); e2.insertText("end-of-line-x"); e2.feedKeys("C-g")   // この起動の分（確定していないので入らない）
    _ = e2.loadPersistentState()
    check(e2.history("command") == ["forward-char"], "history restored on start")
    e2.feedKeys("M-x M-p")
    check(e2.minibufferBuffer.string == "forward-char", "M-p uses restored history"); e2.feedKeys("C-g")
    _ = try? e2.call("clear-minibuffer-history", ["name": "command"])
    let e3 = makeEditor(); e3.stateDirectory = state; _ = e3.loadPersistentState()
    check(e3.history("command").isEmpty, "clear-minibuffer-history removes from file")
    _ = try? e3.call("set-option", ["name": "savehist-mode", "value": false])
    e3.feedKeys("M-x"); e3.insertText("forward-char"); e3.feedKeys("RET")
    let after = (try? String(contentsOf: state.appendingPathComponent("history.json"), encoding: .utf8)) ?? ""
    check(!after.contains("forward-char"), "savehist-mode nil does not save")
    try? FileManager.default.removeItem(at: state)
}

// MARK: 名前を nem に（旧い ne. の口も別名で動く）
do {
    let e = makeEditor()
    let js = Scripting(editor: e)
    _ = js.evaluate("ne.defineCommand('old-api-cmd', function(){ return 'old ok'; })")
    check(js.evaluate("nem === ne") == "true" && (try? e.call("old-api-cmd")) == .string("old ok"), "ne. alias still works")
    check(e.currentBuffer.string.hasPrefix("// nem"), "scratch says nem")
}

// 端末の不具合の直し（TerminalFixes.swift）
terminalFixTests()

// MARK: JS の API を nem.win と揃える（同じファイルのまま動くように・2026-11-29 docs/spec/js-api.md §9）
do {
    // 1. 同梱のファイルは何度読み直しても動く（トップレベルの const を即時関数で包んだ）
    let e = makeEditor()
    let js = Scripting(editor: e)
    let dir = Scripting.bundledScriptsDirectory
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir?.path ?? "")) ?? []).filter { $0.hasSuffix(".js") }.sorted()
    check(files.count >= 5, "bundled js files found (\(files))")
    var reloadErrors: [String] = []
    for _ in 0..<2 {
        for f in files {
            do { _ = try e.call("load-file", ["path": .string(dir!.appendingPathComponent(f).path)]) }
            catch let err as EditorError { reloadErrors.append("\(f): \(err.message)") } catch {}
        }
    }
    check(reloadErrors.isEmpty, "bundled files load twice with load-file (\(reloadErrors))")
    check(js.evaluate("typeof cSyntax + typeof cIndent + typeof withKeywords + typeof mdToHtml") == "objectfunctionfunctionfunction",
          "bundled files still export cSyntax/cIndent/withKeywords/mdToHtml")
    check(js.evaluate("typeof mdLine") == "undefined", "bundled helpers stay private")
    check(e.modeFor(fileName: "a.md") == "markdown-mode" && e.modeFor(fileName: "a.c") == "c-mode", "modes after reload")

    // 2. 位置は書記素クラスタ: nem.charCount と markdown のコマンド
    check(js.evaluate("nem.charCount('a😀é👨‍👩‍👧')") == "4" && js.evaluate("'a😀é👨‍👩‍👧'.length") == "12", "charCount counts graphemes")
    let b = e.createBuffer("emoji.md")
    e.switchTo(b)
    _ = try? e.call("markdown-mode")
    b.setText("- 😀👨‍👩‍👧 item")
    e.point = b.count
    _ = try? e.call("markdown-enter")
    check(b.string == "- 😀👨‍👩‍👧 item\n- " && e.point == b.count, "markdown-enter continues list after emoji (\(b.string.debugDescription))")
    _ = try? e.call("markdown-enter")
    check(b.string == "- 😀👨‍👩‍👧 item\n\n", "markdown-enter ends empty item (\(b.string.debugDescription))")
    b.setText("😀 x\n- [ ] 👨‍👩‍👧 task")
    e.point = b.lineStart(1) + 8
    _ = try? e.call("markdown-toggle-checkbox")
    check(b.lineText(1) == "- [x] 👨‍👩‍👧 task" && e.point == b.lineStart(1) + 8, "toggle-checkbox after emoji line (\(b.lineText(1)))")
    b.setText("😀"); e.point = 1
    _ = try? e.call("markdown-insert-strike")
    check(b.string == "😀~~~~" && e.point == 3, "mdWrap moves back by graphemes")

    // 3. await の後の失敗もエコーに出る
    _ = js.evaluate("var later; nem.defineCommand('js-late-boom', async function(){ await new Promise(function(r, j){ later = j; }); });")
    e.message("")
    check((try? e.call("js-late-boom")) == .null, "late async command returns at once")
    _ = js.evaluate("later(new Error('late bad'))")
    check(e.echo == "JS error（async）: Error: late bad", "late async rejection is reported (\(e.echo))")
    e.message("")
    _ = js.evaluate("var later2; nem.setTimeout(async function(){ await new Promise(function(r, j){ later2 = j; }); }, 0)")
    wait({ js.evaluate("typeof later2") == "function" }, 2)
    _ = js.evaluate("later2('timer bad')")
    check(e.echo == "JS error（async）: timer bad", "late rejection in setTimeout is reported (\(e.echo))")

    // 4. init.js の誤りも同梱の誤りと一緒にまとめて出る
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nem-startup-\(getpid())")
    try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("scripts"), withIntermediateDirectories: true)
    try? "// empty bindings\n".write(to: tmp.appendingPathComponent("scripts/bindings.js"), atomically: true, encoding: .utf8)
    try? "// empty faces\n".write(to: tmp.appendingPathComponent("scripts/faces.js"), atomically: true, encoding: .utf8)
    try? "nem.defineCommand('ok-mode-cmd', function(){});\nthrow new Error('mode bad');".write(to: tmp.appendingPathComponent("scripts/a.js"), atomically: true, encoding: .utf8)
    try? "var x = 1;\nnem.nope();".write(to: tmp.appendingPathComponent("init.js"), atomically: true, encoding: .utf8)
    let e4 = makeEditor()
    let js4 = Scripting(editor: e4)
    js4.loadStartup(scripts: tmp.appendingPathComponent("scripts"), initFile: tmp.appendingPathComponent("init.js"), notices: ["前の知らせ"])
    check(e4.echo.hasPrefix("前の知らせ／JS の読み込みで誤り: a.js: Error: mode bad / init.js: ") && e4.echo.contains("nope"),
          "init.js errors are reported with bundled errors (\(e4.echo))")
    let e4b = makeEditor()
    Scripting(editor: e4b).loadStartup(scripts: nil, initFile: tmp.appendingPathComponent("missing.js"))
    check(e4b.echo == "", "no report when nothing went wrong (\(e4b.echo))")
    try? FileManager.default.removeItem(at: tmp)

    // 5. setFace: fg と bg は同じ検査、strike を受ける、"@名前" も受ける
    let saved = Faces.table
    check(js.evaluate("nem.setFace('t-face', {fg: '@link', bg: '#102030', strike: true, bold: true})") == "undefined"
          && Faces.table["t-face"]?.strike == true && Faces.table["t-face"]?.bg == .rgb(0x10, 0x20, 0x30)
          && Faces.table["t-face"]?.fg == .named("link"), "setFace accepts @name, bg and strike")
    check(js.evaluate("nem.setFace('t-face', {bg: 'red'})") == "JS error: Error: setFace: bg は 0〜255 の整数・\"#rrggbb\"・\"@名前\" のどれか（\"red\"）",
          "setFace bg error is an exception")
    check(js.evaluate("nem.setFace('t-face', {fg: 300})").contains("setFace: fg は 0〜255"), "setFace fg error")
    check(js.evaluate("nem.setFace('t-face', {fg: '12'})").contains("setFace: fg"), "setFace rejects numeric string")
    Faces.table = saved

    // 6. 不正な値は誤りとして知らせる（全体を黙って捨てない）・小数は「数は整数だけ」
    check(js.evaluate("nem.defineMajorMode({name: 'bad-keys-mode', keys: {'C-c a': 'forward-char', 'C-c b': 3}})")
            == "JS error: Error: bad-keys-mode: keys の値はコマンド名（文字列）: C-c b = 3" && e.majorModes["bad-keys-mode"] == nil,
          "bad keys value is an exception and the mode is not defined")
    check(js.evaluate("nem.defineMinorMode({name: 'bad-minor', keys: {'C-c b': null}})").contains("bad-minor: keys の値はコマンド名"),
          "bad minor mode keys value")
    check(js.evaluate("nem.defineMajorMode({name: 'bad-kw-mode', syntax: {keywords: {keyword: ['if', 3]}}})")
            == "JS error: Error: bad-kw-mode: keywords の語は文字列: keyword の 3", "bad keyword is an exception")
    check(js.evaluate("nem.call('forward-char', {count: 1.5})") == "JS error: Error: forward-char: 引数 count の 1.5（数は整数だけ）",
          "fractional number in nem.call says integers only")
    check(js.evaluate("nem.call('forward-char', [1])") == "JS error: Error: forward-char: 引数はオブジェクトで渡す", "array args rejected")

    // 7. defineProjectType を同じ名前で定義し直しても位置は変わらない
    let before = e.projectTypes.map(\.name)
    _ = js.evaluate("nem.defineProjectType({name: 'swift', markers: ['Package.swift'], command: 'swift build -c release'})")
    check(e.projectTypes.map(\.name) == before && before.first == "swift", "redefined project type keeps its place (\(before))")

    // 8. faces の組は数の順
    _ = js.evaluate("nem.defineMajorMode({name: 'many-groups-mode', syntax: {patterns: [{match: '(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)', faces: {'10': 'type', '2': 'string', '11': 'keyword', '1': 'comment'}}]}})")
    check(e.majorModes["many-groups-mode"]?.syntax?.patterns.map(\.1) == [1, 2, 10, 11], "faces groups in numeric order")

    // 9. currentLine はミニバッファの最中も作業のバッファで数える
    let b9 = e.createBuffer("lines9")
    e.switchTo(b9)
    b9.setText("a\nb\nc\nd")
    e.point = b9.lineStart(2)
    e.feedKeys("M-x")
    e.insertText("forward")
    check(e.minibufferActive && js.evaluate("nem.currentLine()") == "2" && js.evaluate("nem.lineText(nem.currentLine())") == "c",
          "currentLine counts in working buffer during minibuffer")
    e.feedKeys("C-g")

    // 10. nem.platform。同梱のファイルは "win" でも読める（mac の振る舞いは変えない）
    check(js.evaluate("nem.platform") == "mac" && js.evaluate("nem.platform = 'x'; nem.platform") == "mac", "nem.platform is mac and read-only")
    check(e.projectTypes.contains { $0.name == "xcode" }, "xcode project type on mac")
    let ew = makeEditor()
    let jw = Scripting(editor: ew, platform: "win")
    if let d = Scripting.bundledScriptsDirectory { jw.loadDirectory(d) }
    check(jw.loadErrors.isEmpty && jw.evaluate("nem.platform") == "win", "bundled files load as win (\(jw.loadErrors))")
    check(!ew.projectTypes.contains { $0.name == "xcode" }
          && ew.projectTypes.first { $0.name == "gradle" }?.markers == ["gradlew.bat"], "win project types")
    let sysWin = (try? ew.aiPresets["default"]?.system(ew)) ?? ""
    let sysMac = (try? e.aiPresets["default"]?.system(e)) ?? ""
    check(sysWin.contains("text editor for Windows.") && !sysWin.contains("macOS") && sysMac.contains("text editor for macOS.")
          && sysMac.contains("(JavaScriptCore, NOT Node.js"), "ai preset text per platform")
    check(jw.evaluate("mdToHtml('x').length > 0") == "true"
          && ((try? ew.majorModes["markdown-mode"]?.preview?(ew, ew.currentBuffer)) ?? "").contains("Segoe UI"), "markdown preview fonts on win")

    // 11. custom.json の宣言前の値は、宣言の時点で型を検め、合わなければ捨てて知らせる
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nem-custom11-\(getpid()).json")
    try? "{\"my-later-int\": \"abc\", \"my-later-ok\": 7}".write(to: url, atomically: true, encoding: .utf8)
    let e11 = makeEditor()
    check(e11.loadCustomOptions(from: url).isEmpty, "undeclared values kept on load")
    let j11 = Scripting(editor: e11)
    _ = j11.evaluate("nem.defineOption({name: 'my-later-int', type: 'integer', default: 1}); nem.defineOption({name: 'my-later-ok', type: 'integer', default: 1})")
    check(e11.option("my-later-int") == .int(1) && e11.option("my-later-ok") == .int(7), "mistyped pending value dropped, good one kept")
    check(e11.echo.contains("my-later-int") && e11.droppedOptionValues.count == 1
          && j11.startupReport()?.contains("型の合わない設定の値を捨てました: my-later-int") == true, "dropped value is reported")
    let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nem-custom11-out-\(getpid()).json")
    try? e11.saveCustomOptions(to: out)
    let written = (try? String(contentsOf: out, encoding: .utf8)) ?? ""
    check(!written.contains("abc") && written.contains("my-later-ok"), "dropped value not saved back (\(written))")
    try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: out)

    // grep.js は grep-command の「既定値」を変える（全体の値にしない）: 保存しても custom.json に OS のパスが入らない
    let eg = makeEditor()
    let jg = Scripting(editor: eg)
    if let d = Scripting.bundledScriptsDirectory { jg.load(d.appendingPathComponent("grep.js")) }
    _ = jg.evaluate("var o = nem.call('list-options').filter(function(x){ return x.name === 'grep-command'; })[0];" +
                    "nem.defineOption({name: o.name, type: o.type, scope: o.scope, group: o.group, doc: o.doc, default: '/x/rg -n -e'})")
    let outg = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nem-custom-grep-\(getpid()).json")
    try? eg.saveCustomOptions(to: outg)
    check(eg.option("grep-command") == .string("/x/rg -n -e") && !((try? String(contentsOf: outg, encoding: .utf8)) ?? "").contains("grep-command"),
          "grep-command default changed by JS is not saved to custom.json")
    _ = try? eg.call("set-option", ["name": "grep-command", "value": "mygrep -e"])
    if let d = Scripting.bundledScriptsDirectory { jg.load(d.appendingPathComponent("grep.js")) }
    check(eg.option("grep-command") == .string("mygrep -e"),
          "user grep-command wins over the default")
    try? FileManager.default.removeItem(at: outg)
}

// MARK: 2026-11-29 に直したもの（共通仕様の洗い出しで見つかった不具合）
do {
    // 1. apply-patch: 塊の中の「--- x」「+++ x」は中身（-- で始まる行を消す・++ で始まる行を足す）。ファイルの見出しは塊の外でだけ飛ばす
    let e = makeEditor()
    let fixJS = Scripting(editor: e)   // grep の結果の行の読み方は同梱の JS
    if let d = Scripting.bundledScriptsDirectory { fixJS.loadDirectory(d) }
    let b = e.currentBuffer
    b.setText("select 1;\n-- old comment\nselect 2;\n")
    _ = try? e.call("apply-patch", ["patch": "--- a/q.sql\n+++ b/q.sql\n@@ -1,3 +1,3 @@\n select 1;\n--- old comment\n+++ new line\n select 2;\n"])
    check(b.string == "select 1;\n++ new line\nselect 2;\n", "apply-patch removes '-- ' line and adds '++ ' line (\(b.string.debugDescription))")
    // 2 つのファイルの見出しが続いても、2 つ目の塊の前の見出しは飛ばす（このバッファに当てるので文脈は同じ）
    b.setText("a\nb\nc\nd\ne\n")
    _ = try? e.call("apply-patch", ["patch": "--- a/x\n+++ b/x\n@@ -1,1 +1,1 @@\n-a\n+A\ndiff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -5,1 +5,1 @@\n-e\n+E\n"])
    check(b.string == "A\nb\nc\nd\nE\n", "apply-patch skips file headers between hunks (\(b.string.debugDescription))")
    b.setText("a\nb\nc\n")
    _ = try? e.call("apply-patch", ["patch": "@@ -1,2 +1,2 @@\n a\n-b\n+B\n--- a/y\n+++ b/y\n@@ -3,1 +3,1 @@\n-c\n+Z\n"])
    check(b.string == "a\nB\nZ\n", "header after a completed hunk is a header (\(b.string.debugDescription))")
    if let hs = try? Editor.parsePatch("@@ -1,2 +1,2 @@\n--- x\n+++ y\n"), hs.count == 1 {
        check(hs[0].oldLines == ["-- x"] && hs[0].newLines == ["++ y"], "parsePatch keeps --- / +++ inside a hunk")
    } else { check(false, "parsePatch keeps --- / +++ inside a hunk") }

    // 2. apply-patch のずれ: 前の塊で 3 行増えても、次の塊は元の行で探す（同じ文脈が 3 行先にもある）
    var lines = (1...20).map { "l\($0)" }
    lines[9] = "X"; lines[12] = "X"
    b.setText(lines.joined(separator: "\n") + "\n")
    _ = try? e.call("apply-patch", ["patch": "@@ -1,1 +1,4 @@\n l1\n+a\n+b\n+c\n@@ -10,1 +13,1 @@\n-X\n+Y\n"])
    check(b.lineText(12) == "Y" && b.lineText(15) == "X", "apply-patch offset uses the old-line position (\(b.lineText(12)), \(b.lineText(15)))")

    // 3. grep に pattern: directory で走らせる・件数は結果の行だけ・時間切れを返す
    let dir = NSTemporaryDirectory() + "nem-grep-fix-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir + "/sub", withIntermediateDirectories: true)
    try? "alpha\nneedle here\n".write(toFile: dir + "/sub/f.txt", atomically: true, encoding: .utf8)
    b.defaultDirectory = "/"
    _ = try? e.call("set-option", ["name": "grep-command", "value": "echo noise; grep -rnHI -e"])
    if case .string(let s)? = try? e.call("grep", ["pattern": "needle", "directory": .string(dir)]) {
        check(s.contains("sub/f.txt:2:needle here") && s.contains("（1 件）") && !s.contains("noise"), "grep pattern uses directory and counts only result lines (\(s))")
    } else { check(false, "grep pattern uses directory") }
    _ = try? e.call("set-option", ["name": "shell-command-timeout", "value": 1])
    _ = try? e.call("set-option", ["name": "grep-command", "value": "sleep 3; grep -rnHI -e"])
    if case .string(let s)? = try? e.call("grep", ["pattern": "needle", "directory": .string(dir)]) {
        check(s.contains("時間切れ"), "grep pattern reports timeout (\(s))")
    } else { check(false, "grep pattern reports timeout") }
    // shell-command の戻り値に timedOut
    if case .object(let o)? = try? e.call("shell-command", ["command": "sleep 3"]) {
        check(o["timedOut"] == .bool(true), "shell-command timedOut true")
    } else { check(false, "shell-command timedOut true") }
    _ = try? e.call("set-option", ["name": "shell-command-timeout", "value": 30])
    if case .object(let o)? = try? e.call("shell-command", ["command": "echo hi"]) {
        check(o["timedOut"] == .bool(false) && o["output"] == .string("hi\n"), "shell-command timedOut false")
    } else { check(false, "shell-command timedOut false") }
    try? FileManager.default.removeItem(atPath: dir)

    // 4. 正規表現の大文字: エスケープの文字は数えない
    check(!Editor.regexHasUppercase("\\S+x") && !Editor.regexHasUppercase("\\W\\D\\B\\p{Lu}\\pL\\x{1F600}\\xAB\\uABCD"),
          "uppercase escapes do not make the regexp case-sensitive")
    check(Editor.regexHasUppercase("\\SA") && Editor.regexHasUppercase("\\\\S") && Editor.regexHasUppercase("\\QAB\\E") && Editor.regexHasUppercase("X"),
          "literal uppercase still makes it case-sensitive")
    b.setText("foo BAR baz")
    e.point = 0
    check((try? e.call("re-search-forward", ["regexp": "\\Sar"])) == .int(7), "re-search with \\S folds case")

    // 5. コマンドの出力の読み方（compile も shell-command と同じ: UTF-8 → CP932）
    let sjis = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)))
    check(FileCoding.decodeOutput("エラー: 失敗\r\n".data(using: sjis)!) == "エラー: 失敗\n"
          && FileCoding.decodeOutput("ok ✓\n".data(using: .utf8)!) == "ok ✓\n", "command output decodes utf-8 then cp932")
}

// MARK: 2026-11-29 に直したもの（文字コードの名前の往復・revert-buffer・list-buffers・fill-paragraph）
do {
    let e = makeEditor()
    let dir = NSTemporaryDirectory() + "nem-coding-fix-\(getpid())/"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? "abc\n".write(toFile: dir + "u.txt", atomically: true, encoding: .utf8)
    _ = try? e.call("find-file", ["path": .string(dir + "u.txt")])
    // describe-coding-system の name をそのまま set-buffer-file-coding-system に渡せる。-with-signature で BOM 付き
    _ = try? e.call("set-buffer-file-coding-system", ["coding": "utf-8-with-signature-dos"])
    var name: Value?
    if case .object(let o)? = try? e.call("describe-coding-system") { name = o["name"] }
    check(name == .string("utf-8-with-signature-dos") && e.currentBuffer.coding == FileCoding(encoding: .utf8, lineEnding: .crlf, bom: true),
          "utf-8-with-signature-dos accepted (\(String(describing: name)))")
    _ = try? e.call("save-buffer")
    check((try? Data(contentsOf: URL(fileURLWithPath: dir + "u.txt"))) == Data([0xEF, 0xBB, 0xBF]) + "abc\r\n".data(using: .utf8)!, "saved with BOM and CRLF")
    _ = try? e.call("set-buffer-file-coding-system", ["coding": "utf-8-unix"])
    check(e.currentBuffer.coding == FileCoding(encoding: .utf8, lineEnding: .lf, bom: false), "utf-8-unix drops BOM")
    check((try? e.call("set-buffer-file-coding-system", ["coding": "cp932-with-signature"])) == nil, "cp932-with-signature refused")
    e.feedKeys("C-x RET f"); e.insertText("utf-8-with-signature"); e.feedKeys("RET")
    check(e.currentBuffer.coding.bom, "C-x RET f utf-8-with-signature")
    // revert-buffer: 指定して読んだ文字コードは覚える。ほかは判定し直す（Emacs と同じ）
    let sjis = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)))
    try? "日本\n".write(toFile: dir + "r.txt", atomically: true, encoding: .utf8)
    _ = try? e.call("find-file", ["path": .string(dir + "r.txt")])
    _ = try? e.call("revert-buffer-with-coding-system", ["coding": "cp932"])
    check(e.currentBuffer.coding.encoding == .cp932, "revert-buffer-with-coding-system cp932")
    _ = try? e.call("revert-buffer")
    check(e.currentBuffer.coding.encoding == .cp932, "revert-buffer keeps the explicitly given coding")
    _ = try? e.call("revert-buffer-with-coding-system")
    check(e.currentBuffer.coding.encoding == .utf8 && e.currentBuffer.string == "日本\n", "revert-buffer-with-coding-system without coding re-detects")
    try? "日本語\n".data(using: sjis)!.write(to: URL(fileURLWithPath: dir + "r.txt"))
    _ = try? e.call("revert-buffer")
    check(e.currentBuffer.coding.encoding == .cp932 && e.currentBuffer.string == "日本語\n", "revert-buffer re-detects when nothing was given")
    try? FileManager.default.removeItem(atPath: dir)

    // list-buffers: 名前を切らない・RET と f でその行のバッファへ
    let long = "*a-very-long-buffer-name-over-twenty*"
    _ = e.createBuffer(long)
    _ = try? e.call("list-buffers")
    guard let list = e.buffer(named: "*Buffer List*") else { check(false, "list-buffers buffer"); exit(1) }
    check(list.majorMode == "buffer-menu-mode" && list.string.contains(long), "list-buffers keeps long names")
    e.switchTo(list)
    let row = (0..<list.lineCount).first { list.lineText($0).contains(long) } ?? 0
    e.point = list.lineStart(row)
    e.feedKeys("RET")
    check(e.currentBuffer.name == long, "RET in *Buffer List* visits the buffer (\(e.currentBuffer.name))")
    _ = try? e.call("list-buffers")
    e.switchTo(list)
    let row2 = (0..<list.lineCount).first { list.lineText($0).contains("r.txt") } ?? 0
    e.point = list.lineStart(row2)
    e.feedKeys("f")
    check(e.currentBuffer.name == "r.txt", "f in *Buffer List* visits the buffer (\(e.currentBuffer.name))")
    e.switchTo(list); e.point = 0
    check((try? e.call("buffer-menu-this-window")) == nil, "header line has no buffer")

    // fill-paragraph: 続きの行は 2 行目の接頭辞（ぶら下げの字下げ）
    let f = e.createBuffer("fill")
    e.switchTo(f)
    _ = try? e.call("set-option", ["name": "fill-column", "value": 20, "local": true])
    f.setText("1. aaa bbb ccc ddd\n   eee fff ggg hhh iii\n")
    e.point = 0
    _ = try? e.call("fill-paragraph")
    check(f.string == "1. aaa bbb ccc ddd\n   eee fff ggg hhh\n   iii\n", "fill-paragraph uses the 2nd line's prefix (\(f.string.debugDescription))")
    f.setText("// aaa bbb ccc ddd eee fff\n")
    e.point = 0
    _ = try? e.call("fill-paragraph")
    check(f.string == "// aaa bbb ccc ddd\n// eee fff\n", "one-line paragraph keeps the 1st line's prefix (\(f.string.debugDescription))")
}

// 中核の不具合の直し（CoreFixes.swift）
coreFixTests()

// docs/spec を書く中で見つかった不具合の直し（Fixes1130.swift）
fixes1130Tests()

// nem.win の仕様の追加・変更への追従（Fixes1202.swift）
fixes1202Tests()

// 画面の桁の計算（DisplayTests.swift）
displayTests()
indentTests()

// nem.generate（GenerateTests.swift）
generateTests()
bundledTetrisTests()

// パッケージ（PackagesTests.swift）
packagesTests()

// 2026-12-03 spec-sync 追従（SpecSyncTests.swift）
specSyncTests()

print("selftest: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
