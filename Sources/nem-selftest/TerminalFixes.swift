import Foundation
import NemCore

// 端末の不具合の直し（2026-11-29。docs/spec/terminal.md の「要確認」だったもの）の検査。main.swift から呼ぶ
func terminalFixTests() {
    func bytes(_ k: String, _ app: Bool = false) -> String? {
        TerminalSession.bytes(forKey: k, appCursor: app).map { String(decoding: $0, as: UTF8.self) }
    }
    // 1. コマンド行はそのままシェルの -c へ（空白を含むコマンド・M-! … &）
    do {
        let e = fresh()
        if case .string(let n)? = try? e.call("terminal", ["command": "echo cmd-$((40+2)) | tr a-z A-Z"]), let b = e.buffer(named: n) {
            wait({ b.string.contains("[Process") }, 15)
            check(n == "*echo cmd-$((40+2)) | tr a-z A-Z*" && b.string.contains("CMD-42") && b.string.contains("[Process exited 0]"),
                  "terminal command line with spaces runs in the shell (\(b.string.suffix(80)))")
        } else { check(false, "terminal command line with spaces runs in the shell") }
        if case .string(let n)? = try? e.call("shell-command", ["command": "printf 'a b\\n'; sleep 0.1 &"]), let b = e.buffer(named: n) {
            wait({ b.string.contains("[Process") }, 15)
            check(b.string.contains("a b") && b.string.contains("[Process exited 0]"), "M-! with spaces and & runs (\(b.string.suffix(80)))")
        } else { check(false, "M-! with spaces and & runs") }
        // 引数の列は 1 つずつ引用して渡す（' を含む要素も）
        if let b = try? e.openTerminal(command: ["printf", "%s|%s\\n", "it's", "two words"]) {
            wait({ b.string.contains("[Process") }, 15)
            check(b.string.contains("it's|two words"), "argv elements are shell-quoted (\(b.string.suffix(80)))")
        } else { check(false, "argv elements are shell-quoted") }
    }

    // 4. シグナルで終わったら区別して出す
    check(TerminalSession.exitLine(0) == "[Process exited 0]" && TerminalSession.exitLine(3 << 8) == "[Process exited 3]", "exit line for exit codes")
    check(TerminalSession.exitLine(9) == "[Process killed by signal 9]" && TerminalSession.exitLine(0x80 | 11) == "[Process killed by signal 11 (core dumped)]",
          "exit line for signals")
    do {
        let e = fresh()
        if let b = try? e.openTerminal(commandLine: "kill -TERM $$") {
            wait({ b.string.contains("[Process") }, 15)
            check(b.string.contains("[Process killed by signal 15]"), "killed process is shown as killed (\(b.string.suffix(60)))")
        } else { check(false, "killed process is shown as killed") }
    }

    // 6. マウスの当たり判定はエミュレータと同じ文字幅で数える（─ や → は U+1100 以上でも幅 1）
    check(TerminalEmulator.charIndex(in: "──ab", column: 2) == 2, "hit test: box drawing is 1 column")
    check(TerminalEmulator.charIndex(in: "→x", column: 1) == 1, "hit test: arrow is 1 column")
    check(TerminalEmulator.charIndex(in: "日本x", column: 3) == 1 && TerminalEmulator.charIndex(in: "日本x", column: 4) == 2, "hit test: wide is 2 columns")
    check(TerminalEmulator.charIndex(in: "ab", column: 9) == 2, "hit test: past the end")

    // 7. 修飾つきの特殊キー・F1〜F12・Insert は xterm の形
    check(bytes("S-<up>") == "\u{1B}[1;2A" && bytes("S-<left>", true) == "\u{1B}[1;2D", "shift arrow is CSI 1;2x (also in app cursor mode)")
    check(bytes("C-<up>") == "\u{1B}[1;5A" && bytes("M-<right>") == "\u{1B}[1;3C" && bytes("C-M-<left>") == "\u{1B}[1;7D"
          && bytes("C-S-<down>") == "\u{1B}[1;6B" && bytes("M-S-<up>") == "\u{1B}[1;4A", "modified arrows")
    check(bytes("S-<home>") == "\u{1B}[1;2H" && bytes("C-<end>") == "\u{1B}[1;5F" && bytes("<home>") == "\u{1B}[H" && bytes("<end>", true) == "\u{1B}OF",
          "home/end")
    check(bytes("<f1>") == "\u{1B}OP" && bytes("<f4>") == "\u{1B}OS" && bytes("<f5>") == "\u{1B}[15~" && bytes("<f12>") == "\u{1B}[24~"
          && bytes("S-<f1>") == "\u{1B}[1;2P" && bytes("C-<f5>") == "\u{1B}[15;5~", "function keys")
    check(bytes("<insert>") == "\u{1B}[2~" && bytes("<deletechar>") == "\u{1B}[3~" && bytes("S-<deletechar>") == "\u{1B}[3;2~"
          && bytes("<prior>") == "\u{1B}[5~" && bytes("C-<next>") == "\u{1B}[6;5~", "insert/delete/page keys")
    check(bytes("<help>") == nil && bytes("S-<backtab>") == nil && bytes("S-RET") == "\u{1B}\r" && bytes("M-f") == "\u{1B}f", "unsendable keys stay errors; others unchanged")
    do {
        let e = fresh()
        if let b = try? e.openTerminal(commandLine: "stty raw -echo; echo ready; head -c 6 | od -An -tx1") {
            wait({ b.string.contains("ready") }, 15)
            check((try? e.call("terminal-send-key", ["key": "<f5>"])) == .null, "<f5> can be sent")
            _ = try? e.call("terminal-send-key", ["key": "S-<up>"])
            wait({ b.string.contains("[Process") }, 15)
            check(b.string.filter { !$0.isWhitespace }.contains("ready1b5b31357e1b"), "<f5> and S-<up> reach the child (\(b.string.debugDescription))")
        } else { check(false, "<f5> can be sent") }
    }

    // 2・3. 写しはポイント・マークを保つ／ED 3 の後は履歴の部分も消す
    do {
        let e = fresh()
        e.selectedWindow.visibleLines = 5; e.selectedWindow.visibleColumns = 20
        guard let b = try? e.openTerminal(commandLine: "stty -echo; exec sleep 30"), let t = b.terminal else {
            check(false, "terminal for projection tests"); return
        }
        wait({ false }, 0.3)
        let em = t.emulator
        em.feed("\u{1B}[H\u{1B}[2J")
        for i in 1...8 { em.feed("line\(i)\r\n") }
        t.flushProjection(); t.project()
        check(b.string.hasPrefix("line1\nline2\nline3\nline4\n"), "history projected (\(b.string))")
        // copy モード: 画面の部分の line6 の 2 文字目にポイント、line5 の頭にマーク
        _ = try? e.call("terminal-copy-mode")
        let l6 = (0..<b.lineCount).first { b.lineText($0) == "line6" }!
        let l5 = l6 - 1
        e.point = b.lineStart(l6) + 2
        b.mark = b.makeMarker(b.lineStart(l5)); b.markActive = true
        // 出力が来ても（画面の中身だけ変わる・1 行流れる）位置は同じ文字に付いている
        em.feed("\u{1B}[s\u{1B}[1;10HX\u{1B}[u")
        t.project()
        check(e.point == b.lineStart(l6) + 2 && b.lineText(l6) == "line6", "copy mode point keeps its place over projection (\(e.point))")
        check(b.mark?.position == b.lineStart(l5), "copy mode mark keeps its place")
        em.feed("line9\r\n")
        t.project()
        check(b.lineText(b.line(of: e.point)) == "line6" && e.point - b.lineStart(b.line(of: e.point)) == 2, "point follows its line into history")
        check(b.mark.map { $0.position == b.lineStart(b.line(of: $0.position)) && b.lineText(b.line(of: $0.position)).hasPrefix("line5") } == true,
              "mark follows its line into history (\(b.mark?.position ?? -1) \(b.string.debugDescription))")
        // ED 3: 履歴が消えたら、同じコマのうちに行が流れても古い履歴は残らない
        em.feed("\u{1B}[3J\u{1B}[H\u{1B}[2J")
        for i in 1...12 { em.feed("new\(i)\r\n") }
        t.project()
        check(!b.string.contains("line1\n") && b.string.hasPrefix("new1\n") && t.screenStartLine == em.scrollbackCount
              && b.lineCount == em.scrollbackCount + em.rows, "ED 3 clears projected history (\(b.string.prefix(40)))")
        _ = try? e.call("terminal-char-mode")
        check(e.point >= b.lineStart(t.screenStartLine), "char mode point back on screen after ED 3")
        b.terminal?.terminate()
    }

    // 5. 大きな貼り付けは捨てずに送り切る（子がしばらく読まなくても）
    do {
        let e = fresh()
        if let b = try? e.openTerminal(commandLine: "stty raw -echo; echo ready; sleep 2; head -c 300000 | wc -c") {
            wait({ b.string.contains("ready") }, 15)
            let big = String(repeating: "0123456789", count: 30000)
            _ = try? e.call("terminal-paste", ["text": .string(big)])
            wait({ b.string.contains("[Process") }, 30)
            check(b.string.contains("300000"), "large paste is not dropped (\(b.string.suffix(60)))")
        } else { check(false, "large paste is not dropped") }
    }
}
