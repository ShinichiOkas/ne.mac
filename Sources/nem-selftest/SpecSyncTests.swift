import Foundation
import NemCore
import NemScript
import NemAssist

// 2026-12-03 spec-sync 追従項目の自己診断テスト（S-37・S-38・S-14・S-02・S-59・S-15/16）
func specSyncTests() {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nem-spec-sync-\(getpid())")
    try? fm.removeItem(at: root)
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    func touchDifferentMtime(_ url: URL, content: String, offsetSec: TimeInterval = 5) {
        try? content.write(to: url, atomically: true, encoding: .utf8)
        let future = Date().addingTimeInterval(offsetSec)
        try? fm.setAttributes([.modificationDate: future], ofItemAtPath: url.path)
    }

    // 1. S-37 第 1 段: save-buffer の外変更検知（非対話エラー / 対話 yes-or-no-p）と write-file の既存ファイル確認（y-or-n-p）
    do {
        let f = root.appendingPathComponent("s37-save.txt")
        try? "initial\n".write(to: f, atomically: true, encoding: .utf8)
        let e = fresh()
        _ = try? e.call("find-file", ["path": .string(f.path)])
        e.insertText("A")
        touchDifferentMtime(f, content: "external\n", offsetSec: 10)
        // 非対話は誤りで書かない
        var errMsg = ""
        do { _ = try e.call("save-buffer") } catch let err as EditorError { errMsg = err.message } catch {}
        check(errMsg == "s37-save.txt has changed since visited or saved; save not confirmed",
              "S-37 non-interactive save-buffer refuses external change (\(errMsg))")
        check((try? String(contentsOf: f, encoding: .utf8)) == "external\n", "S-37 disk file preserved on refusal")
        // 対話で no なら書かない
        e.feedKeys("C-x C-s")
        check(e.minibufferActive && e.minibufferPrompt == "s37-save.txt has changed since visited or saved.  Save anyway? (yes or no) ",
              "S-37 interactive save-buffer asks yes-or-no-p (\(e.minibufferPrompt ?? "nil"))")
        check(e.wantsASCIIInput, "S-37 yes-or-no-p wants ASCII input")
        e.insertText("no"); e.feedKeys("RET")
        check(e.echo == "Save not confirmed", "S-37 save-buffer no -> Save not confirmed (\(e.echo))")
        check((try? String(contentsOf: f, encoding: .utf8)) == "external\n", "S-37 disk unchanged after no")
        // 対話で yes なら書く
        e.feedKeys("C-x C-s"); e.insertText("yes"); e.feedKeys("RET")
        check((try? String(contentsOf: f, encoding: .utf8)) == "Ainitial\n", "S-37 save-buffer yes writes")

        // 対話 write-file の既存ファイル確認（y-or-n-p）
        let f2 = root.appendingPathComponent("s37-exists.txt")
        try? "keep\n".write(to: f2, atomically: true, encoding: .utf8)
        e.feedKeys("C-x C-w"); e.feedKeys("C-a C-k"); e.insertText(f2.path); e.feedKeys("RET")
        check(e.echo.contains("exists; overwrite? (y or n)"), "S-37 write-file asks y-or-n-p (\(e.echo))")
        e.handleKey("n")
        check(e.echo == "Canceled" && (try? String(contentsOf: f2, encoding: .utf8)) == "keep\n",
              "S-37 write-file n cancels (\(e.echo))")
    }

    // 2. S-37 第 2 段: 最初の変更の前の確認（supersession-threat）と全入口
    do {
        let f = root.appendingPathComponent("s37-edit.txt")
        try? "hello\n".write(to: f, atomically: true, encoding: .utf8)
        let e = fresh()
        _ = try? e.call("find-file", ["path": .string(f.path)])
        // 中身が同じなら問わない（時刻だけ更新）
        touchDifferentMtime(f, content: "hello\n", offsetSec: 10)
        e.insertText("X")
        check(e.currentBuffer.string == "Xhello\n", "S-37 unchanged content does not prompt")
        _ = try? e.call("save-buffer")

        // 中身が変わったとき: 非対話は誤り
        touchDifferentMtime(f, content: "disk\n", offsetSec: 20)
        var nonIntErr = ""
        do { _ = try e.call("insert", ["text": "Z"]) } catch let err as EditorError { nonIntErr = err.message } catch {}
        check(nonIntErr == "s37-edit.txt changed on disk; edit not confirmed",
              "S-37 non-interactive edit refused (\(nonIntErr))")
        // set-buffer-text / replace-text も拒む
        var sbtErr = ""
        do { _ = try e.call("set-buffer-text", ["name": .string(e.currentBuffer.name), "text": "Z"]) } catch let err as EditorError { sbtErr = err.message } catch {}
        check(sbtErr == "s37-edit.txt changed on disk; edit not confirmed", "S-37 set-buffer-text refused (\(sbtErr))")
        // 対話では supersession-threat の問いが出る → n で拒否
        e.handleKey("a")
        check(e.echo == "s37-edit.txt changed on disk; really edit the buffer? (y, n, r or C-h) ",
              "S-37 prompts supersession-threat (\(e.echo))")
        e.handleKey("z") // other: 問いを続ける
        check(e.wantsASCIIInput, "S-37 supersession-threat stays active on other key")
        e.handleKey("?")
        check(e.buffer(named: "*Help*") != nil, "S-37 ? opens help")
        e.handleKey("n")
        check(e.echo.hasPrefix("File changed on disk: "), "S-37 n aborts (\(e.echo))")
        check(e.currentBuffer.string == "Xhello\n", "S-37 n keeps buffer unchanged")
        // 対話で r → 読み直し
        e.handleKey("a")
        e.handleKey("r")
        check(e.echo.hasPrefix("File reverted: ") && e.currentBuffer.string == "disk\n",
              "S-37 r reverts buffer (\(e.echo) / \(e.currentBuffer.string))")
        // 再び外変更 → y で編集実行し直し
        e.point = 0
        touchDifferentMtime(f, content: "disk2\n", offsetSec: 30)
        e.handleKey("Q")
        e.handleKey("y")
        check(e.currentBuffer.string == "Qdisk\n", "S-37 y retries original edit (\(e.currentBuffer.string))")
    }

    // 3. S-38: 対話の kill-buffer で未保存のファイル付きバッファを閉じるときの確認
    do {
        let f = root.appendingPathComponent("s38-kill.txt")
        try? "orig\n".write(to: f, atomically: true, encoding: .utf8)
        let e = fresh()
        _ = try? e.call("find-file", ["path": .string(f.path)])
        e.insertText("M")
        e.feedKeys("C-x k"); e.feedKeys("RET")
        check(e.minibufferActive && e.minibufferPrompt == "Buffer s38-kill.txt modified; kill anyway? (yes/no/save and then kill) ",
              "S-38 kill-buffer asks on modified file buffer (\(e.minibufferPrompt ?? "nil"))")
        e.insertText("no"); e.feedKeys("RET")
        check(e.buffer(named: "s38-kill.txt") != nil, "S-38 no keeps buffer")
        e.feedKeys("C-x k"); e.feedKeys("RET"); e.insertText("save and then kill"); e.feedKeys("RET")
        check(e.buffer(named: "s38-kill.txt") == nil && (try? String(contentsOf: f, encoding: .utf8)) == "Morig\n",
              "S-38 save and then kill saves and closes")
    }

    // 4. S-14 (local-os 別名) & S-02 (llm.json 保存)
    do {
        check(LLMProvider.parse("local-os") == .apple, "S-14 local-os resolves to .apple")
        let savedURL = LLMSettings.storageFileURL
        let savedMem = LLMSettings.memoryOnly
        defer { LLMSettings.storageFileURL = savedURL; LLMSettings.memoryOnly = savedMem }
        let jsonURL = root.appendingPathComponent("llm.json")
        LLMSettings.memoryOnly = false
        LLMSettings.storageFileURL = jsonURL
        LLMSettings.provider = .ollama
        LLMSettings.setModel("llama3", for: .ollama)
        check(fm.fileExists(atPath: jsonURL.path), "S-02 writes llm.json")
        check(LLMSettings.provider == .ollama && LLMSettings.model(for: .ollama) == "llama3", "S-02 reads back from llm.json")
    }

    // 5. S-59: 代替画面リサイズ時に本画面の上行を履歴へ送る
    do {
        let em = TerminalEmulator(rows: 4, cols: 10)
        em.feed(Array("line1\r\nline2\r\nline3\r\nline4".utf8))
        em.feed(Array("\u{1B}[?1049h".utf8)) // 代替画面へ
        let sbBefore = em.scrollbackCount
        em.resize(rows: 2, cols: 10)
        check(em.scrollbackCount == sbBefore + 2, "S-59 alt-screen shrink pushes mainScreen top rows to scrollback (\(em.scrollbackCount))")
    }

    // 6. S-15 / S-16: customize-external-tools
    do {
        let e = fresh()
        _ = try? e.call("customize")
        check(e.currentBuffer.lineText(2).contains("customize-external-tools"), "S-16 *Customize* 3rd line links to external tools")
        e.point = e.currentBuffer.lineStart(2)
        _ = try? e.call("customize-set")
        check(e.currentBuffer.name == "*Customize External Tools*", "S-16 RET on 3rd line opens *Customize External Tools*")
        for id in ["grep", "shell", "terminal", "compile", "js-engine", "llm", "ollama", "llm-keys", "remote"] {
            check(e.currentBuffer.string.contains("■ \(id)  ["), "S-16 section \(id) present")
        }
    }

    // 7. S-79: bundledScriptsDirectory は Resources/scripts を指し、旧 modes は読まない
    do {
        let dir = Scripting.bundledScriptsDirectory
        check(dir?.lastPathComponent == "scripts", "S-79 bundledScriptsDirectory ends with scripts (\(dir?.path ?? "nil"))")
        if let dir {
            let parent = dir.deletingLastPathComponent()
            check(!fm.fileExists(atPath: parent.appendingPathComponent("modes").path), "S-79 old Resources/modes removed")
        }
    }

    // 8. concepts.md §9.2: ファイル名補完のパス置換とホーム (~) 単体補完
    do {
        check(CompletionTable.substituteInFileName("/Users/a/b//etc/hosts") == "/etc/hosts", "substitute // resets to absolute")
        check(CompletionTable.substituteInFileName("/Users/a/b/~") == "~", "substitute /~ resets to ~")
        check(CompletionTable.substituteInFileName("/Users/a/b/~/work") == "~/work", "substitute /~/ resets to ~/")
        check(CompletionTable.substituteInFileName("/Users/a/b/foo~bar") == "/Users/a/b/foo~bar", "non-slash ~ is preserved")
        check(CompletionTable.substituteInFileName("/Users/a/b/~foo") == "/Users/a/b/~foo", "non-home ~foo is preserved")
        let tbl = CompletionTable.files(relativeTo: root.path)
        check(tbl.matches("/tmp/any/~") == ["~/"], "tilde completion yields ~/")
        check(tbl.complete("/tmp/any/~") == .extended("~/", sole: true), "TAB on /tmp/any/~ replaces with ~/")
        let tblDir = CompletionTable.files(relativeTo: root.path, directoriesOnly: true)
        check(tblDir.matches("/tmp/any/~") == ["~/"], "directoriesOnly tilde completion yields ~/")
    }

    // 9. C-x 4 対話の kill-buffer-and-window 未保存確認
    do {
        let e = fresh()
        let f = root.appendingPathComponent("cx4-dirty.txt")
        try? "orig\n".write(to: f, atomically: true, encoding: .utf8)
        _ = try? e.call("find-file-other-window", ["path": .string(f.path)])
        e.insertText("X")
        check(e.layout.windows.count == 2 && e.currentBuffer.modified, "C-x 4 opened dirty buffer in 2nd window")
        e.feedKeys("C-x 4 0")
        check(e.minibufferActive && e.minibufferPrompt == "Buffer cx4-dirty.txt modified; kill anyway? (yes/no/save and then kill) ",
              "C-x 4 0 asks confirmation on modified file buffer")
        e.insertText("no"); e.feedKeys("RET")
        check(e.layout.windows.count == 2 && e.buffer(named: "cx4-dirty.txt") != nil, "C-x 4 0 no keeps window and buffer")
        e.feedKeys("C-x 4 0"); e.insertText("yes"); e.feedKeys("RET")
        check(e.layout.windows.count == 1 && e.buffer(named: "cx4-dirty.txt") == nil, "C-x 4 0 yes kills buffer and window")
    }
}
