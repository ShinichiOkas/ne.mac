import Foundation

/// バッファの中で動く端末（AD-4）。端末エミュレータの画面と履歴を、普通のバッファの文字列として映す（vterm 型）。
public final class TerminalSession {
    public let emulator: TerminalEmulator
    public private(set) var process: PTYProcess?
    unowned let editor: Editor
    public private(set) weak var buffer: Buffer?
    /// true: キーをほぼ全部端末へ送る。false: エディタ操作（読み取り専用で移動・検索・コピー）
    public var charMode = true
    public private(set) var exitStatus: Int32?
    /// バッファに映し済みの履歴の行数
    var projectedScrollback = 0
    var projectedDropped = 0
    /// バッファ内で画面の始まる行
    public private(set) var screenStartLine = 0

    init(editor: Editor, buffer: Buffer, rows: Int, cols: Int) {
        self.editor = editor
        self.buffer = buffer
        emulator = TerminalEmulator(rows: rows, cols: cols)
        emulator.respond = { [weak self] bytes in self?.process?.write(bytes) }
    }

    /// 子プロセスを起動する。command が nil ならログインシェル
    func start(command: [String]?, cwd: String) throws {
        let env0 = ProcessInfo.processInfo.environment
        var env = env0
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "nem"
        env["LANG"] = env0["LANG"] ?? "ja_JP.UTF-8"
        // 背景の明暗の手がかり（前景;背景。15 は白、0 は黒）
        let bgLight = emulator.defaultBackgroundRGB.0 > 128
        env["COLORFGBG"] = bgLight ? "0;15" : "15;0"
        env.removeValue(forKey: "NEM_SNAPSHOT"); env.removeValue(forKey: "NEM_SCRIPT")
        let exe: String, argv: [String]
        if let command, let first = command.first {
            // コマンドはログインシェル経由で実行する（Finder から起動しても PATH が整う）
            let shell = env0["SHELL"] ?? "/bin/zsh"
            exe = shell
            argv = ["-" + (shell as NSString).lastPathComponent, "-c",
                    command.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")]
            _ = first
        } else {
            exe = env0["SHELL"] ?? "/bin/zsh"
            argv = ["-" + (exe as NSString).lastPathComponent]
        }
        let p = try PTYProcess(executable: exe, argv: argv, env: env, cwd: cwd,
                               rows: emulator.rows, cols: emulator.cols)
        p.onOutput = { [weak self] bytes in self?.output(bytes) }
        p.onExit = { [weak self] status in self?.exited(status) }
        process = p
        project()
    }

    public var running: Bool { process != nil && exitStatus == nil }

    /// バッファへの写しを予約済みか（出力が続くあいだは 1 コマに 1 回へまとめる）
    var projectScheduled = false
    /// 写しをまとめる間隔（秒）。画面の 1 コマ程度
    static let projectInterval: TimeInterval = 0.008

    func output(_ bytes: [UInt8]) {
        emulator.feed(bytes)
        // シェルが cd を知らせてきたら、バッファのカレントディレクトリも追う（dirtrack）
        if let d = emulator.workingDirectory, let b = buffer, b.defaultDirectory != d { b.defaultDirectory = d }
        guard !projectScheduled else { return }
        projectScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + TerminalSession.projectInterval) { [weak self] in
            guard let self else { return }
            self.projectScheduled = false
            self.project()
            self.editor.redisplayHandler?()
        }
    }

    /// 予約している写しをすぐに行う（終了の前・キーを打った直後の確かめなど）
    public func flushProjection() {
        guard projectScheduled else { return }
        projectScheduled = false
        project()
    }

    func exited(_ status: Int32) {
        flushProjection()
        exitStatus = status
        guard let b = buffer else { return }
        b.undoEnabled = false
        b.insert("\n\n[Process exited \(status >> 8)]\n", at: b.count)
        b.undoEnabled = true
        b.modified = false
        charMode = false
        editor.message("\(b.name): プロセスが終了しました")
        editor.redisplayHandler?()
    }

    public func send(_ bytes: [UInt8]) {
        guard running else { return }
        process?.write(bytes)
    }

    public func send(_ s: String) { send(Array(s.utf8)) }

    /// 貼り付け（相手が bracketed paste を有効にしていれば囲む）
    public func paste(_ s: String) {
        let body = s.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        send(emulator.bracketedPaste ? "\u{1B}[200~" + body + "\u{1B}[201~" : body)
    }

    public func resize(rows: Int, cols: Int) {
        guard rows != emulator.rows || cols != emulator.cols, rows > 0, cols > 0 else { return }
        emulator.resize(rows: rows, cols: cols)
        process?.resize(rows: rows, cols: cols)
        project()
    }

    public func terminate() { process?.terminate() }

    // MARK: - バッファへの写し

    func project() {
        guard let b = buffer, exitStatus == nil else { return }
        let e = emulator
        b.undoEnabled = false
        defer { b.undoEnabled = true; b.modified = false }

        // 履歴の先頭が捨てられた分、バッファからも消す
        let dropped = e.droppedScrollback - projectedDropped
        if dropped > 0 {
            let n = min(dropped, projectedScrollback)
            if n > 0 { b.delete(0..<b.lineStart(n)) }
            projectedScrollback -= n
            projectedDropped = e.droppedScrollback
        }
        // 新しく履歴に入った行と、いまの画面
        var text = ""
        var ids: [UInt32] = []
        let table = StyleTable.shared
        func add(_ t: (text: String, styles: [CellStyle], colToChar: [Int]), newline: Bool) {
            text += t.text
            ids += t.styles.map(table.id)
            if newline { text += "\n"; ids.append(0) }
        }
        let sb = e.scrollback
        if projectedScrollback < sb.count {
            for l in sb[projectedScrollback...] { add(TerminalEmulator.text(of: l), newline: true) }
        }
        var cursorLineText: (text: String, styles: [CellStyle], colToChar: [Int])?
        for (r, l) in e.screen.enumerated() {
            let t = TerminalEmulator.text(of: l, minCols: r == e.cursorRow ? e.cursorCol : 0)
            if r == e.cursorRow { cursorLineText = t }
            add(t, newline: r < e.rows - 1)
        }
        let from = projectedScrollback == 0 ? 0 : b.lineStart(projectedScrollback)
        b.delete(from..<b.count)
        b.insert(text, at: from, styles: ids)
        projectedScrollback = sb.count
        screenStartLine = sb.count

        // カーソルの位置をポイントにする（端末の操作中の窓）
        let cl = screenStartLine + e.cursorRow
        let col = min(e.cursorCol, (cursorLineText?.colToChar.count ?? 1) - 1)
        let pos = b.lineStart(cl) + (cursorLineText?.colToChar[max(0, col)] ?? 0)
        if charMode {
            b.point.position = pos
            for w in editor.allWindows where w.buffer === b {
                w.goto(pos)
                w.pinStart(line: screenStartLine)
            }
        }
    }

    // MARK: - キー → バイト列

    /// Emacs 表記のキーを端末へ送るバイト列にする
    public static func bytes(forKey key: String, appCursor: Bool) -> [UInt8]? {
        var k = key
        var meta = false
        if k.hasPrefix("C-M-") { meta = true; k = "C-" + k.dropFirst(4) }
        else if k.hasPrefix("M-") && k.count > 2 { meta = true; k = String(k.dropFirst(2)) }
        let esc: [UInt8] = [0x1B]
        let csi = "\u{1B}["
        let ss3 = "\u{1B}O"
        func s(_ x: String) -> [UInt8] { Array(x.utf8) }
        var out: [UInt8]?
        switch k {
        case "RET": out = [0x0D]
        // Shift+Enter は ESC CR（Option+Enter と同じ。Claude Code・Gemini CLI などは入力欄に改行を入れる）
        case "S-RET": out = [0x1B, 0x0D]
        case "TAB": out = [0x09]
        case "DEL": out = [0x7F]
        case "ESC": out = esc
        case "SPC": out = [0x20]
        case "<backtab>": out = s(csi + "Z")
        case "<up>": out = s((appCursor ? ss3 : csi) + "A")
        case "<down>": out = s((appCursor ? ss3 : csi) + "B")
        case "<right>": out = s((appCursor ? ss3 : csi) + "C")
        case "<left>": out = s((appCursor ? ss3 : csi) + "D")
        case "<home>": out = s((appCursor ? ss3 : csi) + "H")
        case "<end>": out = s((appCursor ? ss3 : csi) + "F")
        case "<deletechar>": out = s(csi + "3~")
        case "<prior>": out = s(csi + "5~")
        case "<next>": out = s(csi + "6~")
        case "C-<up>": out = s(csi + "1;5A")
        case "C-<down>": out = s(csi + "1;5B")
        case "C-<right>": out = s(csi + "1;5C")
        case "C-<left>": out = s(csi + "1;5D")
        case "C-SPC", "C-@": out = [0x00]
        case "C-[": out = esc
        case "C-\\": out = [0x1C]
        case "C-]": out = [0x1D]
        case "C-^": out = [0x1E]
        case "C-_", "C-/": out = [0x1F]
        default:
            if k.hasPrefix("C-"), k.count == 3, let c = k.last, c.isASCII, c.isLetter {
                out = [UInt8(c.lowercased().utf8.first! & 0x1F)]
            } else if !k.hasPrefix("C-") && !k.hasPrefix("<") {
                out = s(k)
            }
        }
        guard let o = out else { return nil }
        if meta {
            // 修飾つきの矢印は CSI 1;3x
            if k.hasPrefix("<"), o.count == 3, o[0] == 0x1B { return s(csi + "1;3") + [o[2]] }
            return esc + o
        }
        return o
    }
}

extension Window {
    /// 先頭の行を固定する（端末の画面をそのまま見せる）
    public func pinStart(line: Int) {
        let b = buffer
        let n = max(1, visibleLines)
        let pl = b.line(of: point.position)
        // 窓が画面より小さいときは、カーソルが見える範囲で画面の先頭に寄せる
        let sl = pl - line < n ? line : pl - n + 1
        startLine = sl
    }
}
