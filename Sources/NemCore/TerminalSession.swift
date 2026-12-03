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
    var projectedClears = 0
    /// バッファ内で画面の始まる行
    public private(set) var screenStartLine = 0

    init(editor: Editor, buffer: Buffer, rows: Int, cols: Int) {
        self.editor = editor
        self.buffer = buffer
        emulator = TerminalEmulator(rows: rows, cols: cols)
        emulator.respond = { [weak self] bytes in self?.process?.write(bytes) }
    }

    /// 子プロセスを起動する。commandLine が nil ならログインシェル。
    /// commandLine はシェルのコマンド行としてそのまま `-c` に渡す（空白で区切った引数・パイプ・& もシェルが解く。2026-11-29 に直した）
    func start(commandLine: String?, cwd: String) throws {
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
        let exe = env0["SHELL"] ?? "/bin/zsh"
        var argv = ["-" + (exe as NSString).lastPathComponent]
        // コマンドはログインシェル経由で実行する（Finder から起動しても PATH が整う）
        if let commandLine { argv += ["-c", commandLine] }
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
        b.insert("\n\n" + TerminalSession.exitLine(status) + "\n", at: b.count)
        b.undoEnabled = true
        b.modified = false
        charMode = false
        editor.message("\(b.name): プロセスが終了しました")
        editor.redisplayHandler?()
    }

    /// waitpid の状態を終了の行にする。シグナルで終わったら区別する（2026-11-29 に直した。以前はシグナルでも exited 0 と出た）
    public static func exitLine(_ status: Int32) -> String {
        let sig = status & 0x7F
        if sig != 0 && sig != 0x7F {
            return "[Process killed by signal \(sig)\((status & 0x80) != 0 ? " (core dumped)" : "")]"
        }
        return "[Process exited \((status >> 8) & 0xFF)]"
    }

    public func send(_ bytes: [UInt8]) {
        guard running else { return }
        process?.write(bytes)
    }

    public func send(_ s: String) { send(Array(s.utf8)) }

    /// 貼り付け（相手が bracketed paste を有効にしていれば囲む。終わりの印 ESC [ 201 ~ は繰り返し除去・S-60）
    public func paste(_ s: String) {
        var body = s.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        if emulator.bracketedPaste {
            while body.contains("\u{1B}[201~") {
                body = body.replacingOccurrences(of: "\u{1B}[201~", with: "")
            }
            send("\u{1B}[200~" + body + "\u{1B}[201~")
        } else {
            send(body)
        }
    }

    public func resize(rows: Int, cols: Int) {
        guard rows != emulator.rows || cols != emulator.cols, rows > 0, cols > 0 else { return }
        emulator.resize(rows: rows, cols: cols)
        process?.resize(rows: rows, cols: cols)
        project()
    }

    public func terminate() { process?.terminate() }

    // MARK: - バッファへの写し

    /// 端末の画面と新しい履歴をバッファへ写す（ふつうは出力のあと 1 コマにまとめて自動で呼ばれる）
    public func project() {
        guard let b = buffer, exitStatus == nil else { return }
        let e = emulator
        b.undoEnabled = false
        defer { b.undoEnabled = true; b.modified = false }

        if e.scrollbackClears != projectedClears {
            // ED 3 で履歴が消された: バッファの履歴の部分も消して、画面だけにする（2026-11-29 に直した）
            projectedClears = e.scrollbackClears
            projectedScrollback = 0
            projectedDropped = e.droppedScrollback
        }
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
        // 書き直す部分にあるポイント・マークは、行と桁で覚えて戻す（copy モードの領域が写しのたびに崩れないように。2026-11-29 に直した）
        var keep: [(Marker, line: Int, col: Int)] = []
        if !charMode || b.markActive {
            var ms: [Marker] = [b.point]
            if let m = b.mark { ms.append(m) }
            for w in editor.allWindows where w.buffer === b { ms += [w.point, w.start] }
            for m in ms where m.position >= from {
                let l = b.line(of: m.position)
                keep.append((m, l, m.position - b.lineStart(l)))
            }
        }
        b.delete(from..<b.count)
        b.insert(text, at: from, styles: ids)
        for (m, l, c) in keep {
            if l < b.lineCount { m.position = min(b.lineStart(l) + c, b.lineEnd(l)) }
            else { m.position = b.count }
        }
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

    /// 矢印・Home/End・Insert/Delete・PageUp/Down・F1〜F12 の xterm の列（修飾は C-・M-・S- をどの順でも）。
    /// 修飾なしは xterm の素の形、修飾つきは CSI 1;m X / CSI n;m ~（m = 1 + Shift 1 + Meta 2 + Ctrl 4）。2026-11-29 に足した
    static func xtermKeyBytes(_ key: String, appCursor: Bool) -> [UInt8]? {
        var rest = Substring(key)
        var bits = 0
        while rest.count > 2, rest.dropFirst().first == "-", let c = rest.first {
            switch c {
            case "S": bits |= 1
            case "M": bits |= 2
            case "C": bits |= 4
            default: return nil
            }
            rest = rest.dropFirst(2)
        }
        let m = 1 + bits
        guard rest.hasPrefix("<"), rest.hasSuffix(">") else { return nil }
        let name = rest.dropFirst().dropLast()
        let letters: [Substring: Character] = ["up": "A", "down": "B", "right": "C", "left": "D", "home": "H", "end": "F"]
        let fkeys: [Substring: Character] = ["f1": "P", "f2": "Q", "f3": "R", "f4": "S"]
        let tilde: [Substring: Int] = ["insert": 2, "deletechar": 3, "prior": 5, "next": 6,
                                       "f5": 15, "f6": 17, "f7": 18, "f8": 19, "f9": 20, "f10": 21, "f11": 23, "f12": 24]
        func s(_ x: String) -> [UInt8] { Array(x.utf8) }
        if let ch = letters[name] {
            return m == 1 ? s((appCursor ? "\u{1B}O" : "\u{1B}[") + String(ch)) : s("\u{1B}[1;\(m)" + String(ch))
        }
        if let ch = fkeys[name] {
            return m == 1 ? s("\u{1B}O" + String(ch)) : s("\u{1B}[1;\(m)" + String(ch))
        }
        if let n = tilde[name] {
            return m == 1 ? s("\u{1B}[\(n)~") : s("\u{1B}[\(n);\(m)~")
        }
        return nil
    }

    /// 名前キーの形（<…> か S-<…>）。基の文字 "<" そのものは名前キーではない
    private static func isNamedKey(_ k: String) -> Bool {
        let r = k.hasPrefix("S-") ? k.dropFirst(2) : k[...]
        return r.count > 2 && r.first == "<" && r.last == ">"
    }

    /// Emacs 表記のキーを端末へ送るバイト列にする
    public static func bytes(forKey key: String, appCursor: Bool) -> [UInt8]? {
        if let x = xtermKeyBytes(key, appCursor: appCursor) { return x }
        var k = key
        var meta = false
        if k.hasPrefix("C-M-") { meta = true; k = "C-" + k.dropFirst(4) }
        else if k.hasPrefix("M-") && k.count > 2 { meta = true; k = String(k.dropFirst(2)) }
        let esc: [UInt8] = [0x1B]
        let csi = "\u{1B}["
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
        case "C-SPC", "C-@": out = [0x00]
        case "C-[": out = esc
        case "C-\\": out = [0x1C]
        case "C-]": out = [0x1D]
        case "C-^": out = [0x1E]
        case "C-_", "C-/": out = [0x1F]
        default:
            if k.hasPrefix("C-"), k.count == 3, let c = k.last, c.isASCII, c.isLetter {
                out = [UInt8(c.lowercased().utf8.first! & 0x1F)]
            } else if !k.hasPrefix("C-") && !isNamedKey(k) {
                out = s(k)
            }
        }
        guard let o = out else { return nil }
        if meta { return esc + o }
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
