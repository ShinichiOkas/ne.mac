import Foundation
import NECore
import NEScript
import NEAssist

// 中核の単体テスト。`swift run ne-selftest` で走る。失敗があれば終了コード 1。
var failures = 0
var passed = 0
func check(_ cond: @autoclosure () -> Bool, _ label: String, file: String = #file, line: Int = #line) {
    if cond() { passed += 1 } else { failures += 1; print("FAIL \(label) (\((file as NSString).lastPathComponent):\(line))") }
}
func fresh() -> Editor {
    let e = Editor()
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
    e.feedKeys("M-%")
    check(e.echo == "未実装: query-replace", "unimplemented answers")
    e.feedKeys("C-x C-z")
    check(e.echo.contains("undefined"), "undefined key")
}

// ファイル
do {
    let e = fresh()
    let path = NSTemporaryDirectory() + "ne-selftest-\(getpid()).txt"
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
    _ = js.evaluate("ne.defineCommand('hello', () => ne.insert('hi')); ne.bindKey('C-c h', 'hello')")
    e.feedKeys("C-c h")
    check(e.currentBuffer.string == "hi", "JS command via key")
    check(js.evaluate("throw new Error('x')").hasPrefix("JS error"), "JS error reported")
}

// M-x siri（偽の応答で置き換えの流れを確かめる）
do {
    let e = fresh()
    e.insertText("before QUESTION after")
    var pending: ((Result<String, Error>) -> Void)?
    var asked = ""
    e.assistantHandler = { p, done in asked = p; pending = done }
    e.point = 7
    e.feedKeys("C-SPC")
    e.point = 15
    e.feedKeys("M-x"); e.insertText("siri"); e.feedKeys("RET")
    check(asked == "QUESTION", "siri passes region")
    e.feedKeys("C-a"); e.insertText(">> ")   // 待つ間の編集
    pending?(.success("ANSWER"))
    check(e.currentBuffer.string == ">> before ANSWER after", "siri replaces region (\(e.currentBuffer.string))")
    e.feedKeys("C-/")
    check(e.currentBuffer.string == ">> before QUESTION after", "siri undo")
    e.currentBuffer.markActive = false
    e.feedKeys("C-x h"); e.currentBuffer.mark = nil
    e.feedKeys("M-x"); e.insertText("siri"); e.feedKeys("RET")
    check(e.echo.contains("no region"), "siri without region")
}

// 実機の Apple Intelligence（使えない機械では飛ばす）
if let why = Assistant.availability() {
    print("SKIP Apple Intelligence: \(why)")
} else {
    let e = fresh()
    Assistant.install(on: e)
    e.insertText("1+1=")
    e.feedKeys("C-x h")
    e.run("siri")
    let deadline = Date().addingTimeInterval(30)
    while e.echo.hasPrefix("Siri に問い合わせ中") && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    print("  Apple Intelligence: \"1+1=\" → \"\(e.currentBuffer.string)\"")
    check(e.echo.hasPrefix("Siri: 置き換えました") && e.currentBuffer.string.contains("2"), "real Apple Intelligence replaces")
}

print("selftest: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
