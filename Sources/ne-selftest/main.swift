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
    e.assistantHandler = { _, p, done in asked = p; pending = done }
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
    while e.echo.contains("問い合わせ中") && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    print("  Apple Intelligence: \"1+1=\" → \"\(e.currentBuffer.string)\"")
    check(e.echo.contains("置き換えました") && e.currentBuffer.string.contains("2"), "real Apple Intelligence replaces")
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
for p in [LLMProvider.anthropic, .openai, .gemini, .grok] {
    for k in p.envKeys { unsetenv(k) }
    if LLMSettings.apiKey(for: p) == nil {
        var r1: Result<String, Error>?
        LLMClient.complete(provider: p, system: "s", prompt: "hi") { r1 = $0 }
        wait { r1 != nil }
        check("\(r1.map { if case .failure(let e) = $0 { return "\(e)" } else { return "" } } ?? "")".contains("API キーが未設定"), "\(p) without key")
        setenv(p.envKeys[0], "ne-selftest-invalid-key", 1)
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

// Ollama の既定モデル（師匠の指定）で実際に応答する
check(LLMProvider.ollama.defaultModel == "gemma4:31b-cloud", "ollama default model")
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

print("selftest: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
