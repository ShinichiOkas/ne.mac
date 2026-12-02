import Foundation
import NemCore

// nem.win の仕様の追加・変更への追従（2026-12-02。S-17・S-18・S-30・S-31・S-55・S-66・S-67）の検査。main.swift から呼ぶ
func fixes1202Tests() {
    versionTests()
    isearchRepeatTests()
    closeTests()
    unreadableCustomTests()
    previewPolicyTests()
}

// S-31: プレビューのリンクで開くもの・相対の参照で返すもの（features.md §18）
private func previewPolicyTests() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nem-pv-\(getpid())-\(UUID().uuidString)/a b")
    try? FileManager.default.createDirectory(at: dir.appendingPathComponent("x.app"), withIntermediateDirectories: true)
    for f in ["notes.txt", "doc.pdf", "run.command", "tool.sh", "README", "page.html", "s.py", "loc.webloc"] {
        FileManager.default.createFile(atPath: dir.appendingPathComponent(f).path, contents: Data("x".utf8))
    }
    let base = PreviewPolicy.baseURL(directory: dir.path)
    check(base.scheme == "nem-preview" && PreviewPolicy.localPath(base) == dir.path, "preview base round trip (\(base))")
    func rel(_ s: String) -> URL { URL(string: s, relativeTo: base)!.absoluteURL }
    func opens(_ u: URL) -> String? { PreviewPolicy.openTarget(u)?.absoluteString }
    check(opens(URL(string: "https://example.com/a")!) == "https://example.com/a", "preview opens https")
    check(opens(URL(string: "HTTP://example.com/")!) != nil, "preview opens http")
    check(opens(URL(string: "mailto:a@example.com")!) == "mailto:a@example.com", "preview opens mailto")
    for bad in ["javascript:alert(1)", "ftp://example.com/x", "file:///System/Applications/Calculator.app", "data:text/html,x", "x-apple-helpviewer://a"] {
        check(opens(URL(string: bad)!) == nil, "preview does not open \(bad)")
    }
    check(PreviewPolicy.openTarget(rel("notes.txt"))?.path == dir.appendingPathComponent("notes.txt").path, "preview opens a relative local text file")
    check(PreviewPolicy.openTarget(rel("doc.pdf")) != nil && PreviewPolicy.openTarget(rel("page.html")) != nil, "preview opens pdf and html")
    check(PreviewPolicy.openTarget(dir.appendingPathComponent("notes.txt")) != nil, "preview opens a file: URL of a text file")
    for bad in ["run.command", "tool.sh", "README", "s.py", "loc.webloc", "x.app", "missing.txt", "../a%20b"] {
        check(PreviewPolicy.openTarget(rel(bad)) == nil, "preview does not open \(bad)")
    }
    check(PreviewPolicy.resourceMIME(path: "/a/b.PNG") == "image/png" && PreviewPolicy.resourceMIME(path: "x.css") == "text/css",
          "preview serves images and CSS")
    for bad in ["a.txt", "a.html", "a.js", "a", "a.md"] { check(PreviewPolicy.resourceMIME(path: bad) == nil, "preview does not serve \(bad)") }
    check(PreviewPolicy.localPath(rel("../up.png")) == dir.deletingLastPathComponent().appendingPathComponent("up.png").path,
          "relative ../ resolves from the buffer directory")
}

// S-30: 読めない custom.json は上書きしない（options-modes §1.6・files-state §1.3・§1.4）
private func unreadableCustomTests() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nem-custom-\(getpid())-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func editor(_ name: String, _ bytes: Data?) -> (Editor, URL) {
        let u = dir.appendingPathComponent(name)
        if let bytes { FileManager.default.createFile(atPath: u.path, contents: bytes) }
        let e = fresh()
        e.customFile = u
        return (e, u)
    }
    func saveError(_ e: Editor) -> String? {
        do { _ = try e.call("save-options"); return nil } catch { return (error as? EditorError)?.message ?? "\(error)" }
    }
    for (name, text) in [("broken.json", "{\"tab-width\": 4,"), ("array.json", "[1, 2]"), ("string.json", "\"x\"")] {
        let (e, u) = editor(name, Data(text.utf8))
        check(e.loadCustomOptions(from: u).isEmpty && e.unreadableCustomFile == u, "unreadable custom.json is marked (\(name))")
        _ = try? e.call("set-option", ["name": "tab-width", "value": .int(3)])
        check(saveError(e) == "custom.json に書けません: 起動のときに読めなかったので上書きしません（直して nem を起動し直す）",
              "save-options refuses to overwrite an unreadable custom.json (\(name))")
        check((try? String(contentsOf: u, encoding: .utf8)) == text, "unreadable custom.json is kept (\(name))")
    }
    // UTF-8 でない
    do {
        let (e, u) = editor("latin1.json", Data([0x7B, 0x22, 0xFF, 0x22, 0x3A, 0x31, 0x7D]))
        e.loadCustomOptions(from: u)
        check(e.unreadableCustomFile == u, "non-UTF-8 custom.json is unreadable")
    }
    // 無い・空白だけ・BOM つきは読める
    do {
        let (e, u) = editor("missing.json", nil)
        check(e.loadCustomOptions(from: u).isEmpty && e.unreadableCustomFile == nil, "missing custom.json is not an error")
        _ = try? e.call("set-option", ["name": "tab-width", "value": .int(3)])
        check(saveError(e) == nil && FileManager.default.fileExists(atPath: u.path), "save-options writes a new custom.json")
        let (e2, u2) = editor("blank.json", Data(" \n\t".utf8))
        e2.loadCustomOptions(from: u2)
        check(e2.unreadableCustomFile == nil && saveError(e2) == nil, "blank custom.json is an empty object")
        let (e3, u3) = editor("bom.json", Data([0xEF, 0xBB, 0xBF] + Array("{\"tab-width\": 5}".utf8)))
        e3.loadCustomOptions(from: u3)
        check(e3.unreadableCustomFile == nil && (try? e3.call("get-option", ["name": "tab-width"])) == .int(5), "custom.json with a BOM is read")
    }
    // 起動の後に壊れたファイルも上書きしない
    do {
        let (e, u) = editor("later.json", Data("{}".utf8))
        e.loadCustomOptions(from: u)
        try? Data("{oops".utf8).write(to: u)
        check(saveError(e) == "custom.json に書けません: いまのファイルが読めないので上書きしません", "save-options refuses a custom.json broken after start")
        check((try? String(contentsOf: u, encoding: .utf8)) == "{oops", "custom.json broken after start is kept")
    }
}

/// ファイルを持つ未保存のバッファがあるエディタ
private func dirtyEditor() -> (Editor, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nem-close-\(getpid())-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let f = dir.appendingPathComponent("a.txt")
    try? "abc abc\n".write(to: f, atomically: true, encoding: .utf8)
    let e = fresh()
    _ = try? e.call("find-file", ["path": .string(f.path)])
    e.insertText("x")
    return (e, f)
}

// S-17・S-18: 閉じるボタン・終了の問いの前に、打鍵を先に取る対話を終える
private func closeTests() {
    // 再現: 検索の最中に終了の問いを出すと、答えが検索に入る
    do {
        let (e, _) = dirtyEditor()
        var quit = false
        e.quitHandler = { quit = true }
        e.feedKeys("M-<"); e.feedKeys("C-s"); e.insertText("abc")
        e.requestQuit()
        e.insertText("yes"); e.feedKeys("RET")
        check(quit, "close during isearch: the answer reaches the quit question (\(e.echo))")
        check(e.isearch == nil, "close ends isearch")
    }
    // query-replace の最中も同じ。いまの位置のまま終える
    do {
        let (e, f) = dirtyEditor()
        var quit = false
        e.quitHandler = { quit = true }
        e.feedKeys("M-<"); e.feedKeys("M-%"); e.insertText("abc"); e.feedKeys("RET"); e.insertText("X"); e.feedKeys("RET")
        check(e.queryReplace != nil, "query-replace is asking")
        e.requestQuit()
        check(e.queryReplace == nil && e.minibufferActive, "close ends query-replace and asks")
        e.insertText("no"); e.feedKeys("RET")
        check(!quit && !e.minibufferActive, "answering no keeps nem")
        check((try? String(contentsOf: f, encoding: .utf8)) == "abc abc\n", "file untouched")
    }
    // describe-key の読み取りの最中・前置きの途中
    do {
        let (e, _) = dirtyEditor()
        var quit = false
        e.quitHandler = { quit = true }
        e.feedKeys("<f1> k")
        e.requestQuit()
        e.insertText("yes"); e.feedKeys("RET")
        check(quit, "close during describe-key reading asks and quits (\(e.echo))")
        let (e2, _) = dirtyEditor()
        var quit2 = false
        e2.quitHandler = { quit2 = true }
        e2.feedKeys("C-x")
        e2.requestQuit()
        e2.insertText("yes"); e2.feedKeys("RET")
        check(quit2, "close in the middle of a prefix key asks and quits (\(e2.echo))")
    }
    // ミニバッファで別の問いの最中は、尋ねられない誤りを出してその問いを残す
    do {
        let (e, _) = dirtyEditor()
        var quit = false
        e.quitHandler = { quit = true }
        e.feedKeys("M-x"); e.insertText("goto")
        e.requestQuit()
        check(!quit && e.minibufferActive && e.minibufferBuffer.string == "goto", "close during a minibuffer question keeps it (\(e.echo))")
        e.feedKeys("C-g")
    }
    // 未保存が無ければ問わずに終える
    do {
        let e = fresh()
        var quit = false
        e.quitHandler = { quit = true }
        e.feedKeys("C-s"); e.insertText("a")
        e.requestQuit()
        check(quit && e.isearch == nil, "close with nothing unsaved quits at once")
        check(e.unsavedFileBuffers.isEmpty, "no unsaved file buffers")
        let (d, _) = dirtyEditor()
        check(d.unsavedFileBuffers.map(\.name) == ["a.txt"], "unsaved file buffers listed")
    }
}

// S-55: isearch の連打（features.md §9）
private func isearchRepeatTests() {
    // 失敗した後にもう一度 C-s を押すと先頭から回り込む
    do {
        let e = fresh()
        e.insertText("abc abc"); e.point = 0
        e.feedKeys("C-s"); e.insertText("abc")
        check(e.point == 3, "isearch first match (\(e.point))")
        e.feedKeys("C-s"); check(e.point == 7, "isearch second match (\(e.point))")
        e.feedKeys("C-s"); check(e.isearch?.failing == true && e.point == 7, "isearch fails at the end")
        e.feedKeys("C-s"); check(e.isearch?.failing == false && e.point == 3, "C-s after failing wraps to the top (\(e.point) \(String(describing: e.isearch?.failing)))")
        e.feedKeys("RET")
    }
    // 後ろへも: 失敗した後の C-r は末尾から回り込む
    do {
        let e = fresh()
        e.insertText("abc abc")
        e.feedKeys("C-r"); e.insertText("abc")
        check(e.point == 4, "isearch backward first (\(e.point))")
        e.feedKeys("C-r"); check(e.point == 0, "isearch backward second (\(e.point))")
        e.feedKeys("C-r"); check(e.isearch?.failing == true, "isearch backward fails at the top")
        e.feedKeys("C-r"); check(e.isearch?.failing == false && e.point == 4, "C-r after failing wraps to the end (\(e.point))")
        e.feedKeys("RET")
    }
    // 正規表現の後ろ向きの連打は同じ一致に当たらない
    do {
        let e = fresh()
        e.insertText("ab ab ab")
        e.feedKeys("C-M-r"); e.insertText("ab")
        check(e.point == 6, "regexp isearch backward first (\(e.point))")
        e.feedKeys("C-M-r"); check(e.point == 3, "regexp isearch backward repeat moves to the previous match (\(e.point))")
        e.feedKeys("C-M-r"); check(e.point == 0, "regexp isearch backward repeat again (\(e.point))")
        e.feedKeys("RET")
    }
    // 正規表現の前向きの連打・失敗の後の回り込み
    do {
        let e = fresh()
        e.insertText("x1 x2"); e.point = 0
        e.feedKeys("C-M-s"); e.insertText("x[0-9]")
        e.feedKeys("C-M-s"); check(e.point == 5, "regexp isearch forward repeat (\(e.point))")
        e.feedKeys("C-M-s"); check(e.isearch?.failing == true, "regexp isearch forward fails")
        e.feedKeys("C-M-s"); check(e.point == 2 && e.isearch?.failing == false, "regexp isearch wraps after failing (\(e.point))")
        e.feedKeys("RET")
    }
}

/// リポジトリの根（このファイルから 3 つ上）
private let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

// S-66・S-67: M-x version と版の表記
private func versionTests() {
    // 番号は version.txt・Info.plist・nem-mcp の serverInfo・中核の定数で同じ
    let txt = (try? String(contentsOf: repoRoot.appendingPathComponent("version.txt"), encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    check(!txt.isEmpty && txt == NemVersion.number, "version.txt matches NemVersion.number (\(txt) \(NemVersion.number))")
    check(txt.split(separator: ".").count == 3 && txt.split(separator: ".").allSatisfy { Int($0) != nil }, "version is major.minor.patch (\(txt))")
    let plist = (try? Data(contentsOf: repoRoot.appendingPathComponent("Resources/Info.plist")))
        .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    check(plist?["CFBundleShortVersionString"] as? String == txt, "Info.plist version matches version.txt")
    let mcp = (try? String(contentsOf: repoRoot.appendingPathComponent("Sources/nem-mcp/main.swift"), encoding: .utf8)) ?? ""
    check(mcp.contains("\"serverInfo\": [\"name\": \"nem\", \"version\": \"\(txt)\"]"), "nem-mcp serverInfo.version matches version.txt")

    // 文面（W-34 の ①〜④）
    let run = NemVersion.Stamp(version: "0.1.1", commit: "abc1234", time: "2026-12-02 00:32:10")
    let loc = "/Users/x/Applications/nem.app"
    check(NemVersion.text(running: run, placed: .stamp(run), location: loc)
          == "nem 0.1.1 (abc1234, 2026-12-02 00:32) 置かれた版と同じ /Users/x/Applications/nem.app", "version: same")
    let newer = NemVersion.Stamp(version: "0.1.2", commit: "def5678-dirty", time: "2026-12-02 00:32:11")
    check(NemVersion.text(running: run, placed: .stamp(newer), location: loc)
          == "この起動より新しい版が置かれています（0.1.2 (def5678（未コミットの変更あり）, 2026-12-02 00:32)）。閉じて起動し直してください 起動中: 0.1.1 (abc1234, 2026-12-02 00:32) /Users/x/Applications/nem.app",
          "version: newer placed (compares seconds)")
    let older = NemVersion.Stamp(version: "0.1.0", commit: "unknown", time: "2026-12-01 09:00:00")
    check(NemVersion.text(running: run, placed: .stamp(older), location: loc)
          == "この起動と違う版（起動中より前のビルド）が置かれています（0.1.0 (commit 不明, 2026-12-01 09:00)）。閉じて起動し直してください 起動中: 0.1.1 (abc1234, 2026-12-02 00:32) /Users/x/Applications/nem.app",
          "version: older placed")
    check(NemVersion.text(running: run, placed: .unreadable("版の情報を読めません"), location: loc)
          == "nem 0.1.1 (abc1234, 2026-12-02 00:32)・置かれている版は読めません（版の情報を読めません） /Users/x/Applications/nem.app",
          "version: unreadable")
    check(!NemVersion.text(running: run, placed: .stamp(run), location: loc).contains("最新"), "version never says latest")

    // コマンド: 戻り値は文字列。対話で呼ぶとエコーに同じ文、構造化ではエコーに出さない
    let e = fresh()
    e.message("")
    let r = (try? e.call("version"))?.stringValue ?? ""
    check(r.hasPrefix("nem ") || r.hasPrefix("この起動"), "version returns the text (\(r))")
    check(e.echo == "", "version called structurally does not echo (\(e.echo))")
    e.run("version")
    check(e.echo == r, "M-x version echoes the same text (\(e.echo))")
    check(e.returnType(of: e.commands["version"]!) == "string", "version returnType string")
}
