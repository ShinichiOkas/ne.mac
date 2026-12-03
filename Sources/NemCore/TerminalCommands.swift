import Foundation

extension Editor {
    func requireTerminal() throws -> TerminalSession {
        guard let t = currentBuffer.terminal else { throw EditorError("端末のバッファではありません: \(currentBuffer.name)") }
        return t
    }

    /// 端末を開く。command は引数の列（各要素をシェルの引用で囲んで並べる）、commandLine はシェルのコマンド行（そのまま -c に渡す）。
    /// どちらも nil ならログインシェル
    @discardableResult
    public func openTerminal(command: [String]? = nil, commandLine: String? = nil, name: String = "*terminal*") throws -> Buffer {
        let w = selectedWindow === minibufferWindow ? (minibufferReturnWindow ?? layout.windows[0]) : selectedWindow
        let cwd = workingBuffer.defaultDirectory
        let b = createBuffer(name)
        b.readOnly = true
        let t = TerminalSession(editor: self, buffer: b, rows: max(2, w.visibleLines), cols: max(10, w.visibleColumns))
        if let colors = terminalColors?() {
            t.emulator.defaultForegroundRGB = colors.fg
            t.emulator.defaultBackgroundRGB = colors.bg
        }
        b.terminal = t
        switchTo(b)
        let line = commandLine ?? command.map { $0.map(Editor.shellQuote).joined(separator: " ") }
        do { try t.start(commandLine: line, cwd: cwd) }
        catch { killBuffer(b); throw error }
        return b
    }

    /// 端末を表示している窓の大きさに、端末の大きさを合わせる（描画のたびに呼ぶ）。合わせ直したら true
    @discardableResult
    public func syncTerminalSizes() -> Bool {
        var changed = false
        var seen = Set<ObjectIdentifier>()
        let ws = [selectedWindow] + allWindows
        for w in ws where w !== minibufferWindow {
            guard let t = w.buffer.terminal, t.running, !seen.contains(ObjectIdentifier(t)) else { continue }
            seen.insert(ObjectIdentifier(t))
            if t.emulator.rows != w.visibleLines || t.emulator.cols != w.visibleColumns {
                t.resize(rows: w.visibleLines, cols: w.visibleColumns)
                changed = true
            }
        }
        return changed
    }

    func registerTerminalCommands() {
        define("terminal", doc: "バッファの中で端末を開く（command を省くとログインシェル）",
               params: [Param("command", .string, "実行するコマンド（例: claude）", default: .null)],
               returns: "バッファ名", interactive: { _, _, proceed in proceed([:]) }) { e, a in
            let cmd = a["command"]?.stringValue
            let b = try e.openTerminal(commandLine: cmd, name: cmd.map { "*\($0)*" } ?? "*terminal*")
            return .string(b.name)
        }
        define("terminal-send-key", doc: "端末へキーを送る（Emacs の表記: RET、C-c、<up>、M-f など）",
               params: [Param("key", .string, "キー")]) { e, a in
            let t = try e.requireTerminal()
            guard let bytes = TerminalSession.bytes(forKey: a.string("key"), appCursor: t.emulator.appCursorKeys) else {
                throw EditorError("端末へ送れないキー: \(a.string("key"))")
            }
            t.send(bytes); return .null
        }
        define("terminal-send-string", doc: "端末へ文字列をそのまま送る（打鍵と同じ）",
               params: [Param("text", .string, "送る文字列")]) { e, a in
            try e.requireTerminal().send(a.string("text")); return .null
        }
        define("terminal-paste", doc: "端末へ貼り付ける（相手が対応していれば bracketed paste で囲む）",
               params: [Param("text", .string, "貼る文字列（省略でクリップボード）", default: .null)]) { e, a in
            let t = try e.requireTerminal()
            guard let s = a["text"]?.stringValue ?? e.clipboardRead?() ?? e.killRing.last else {
                throw EditorError("貼る文字列がありません")
            }
            t.paste(s); return .null
        }
        define("terminal-interrupt", doc: "端末へ C-c を送る（C-c C-c）") { e, _ in
            try e.requireTerminal().send([0x03]); return .null
        }
        define("terminal-copy-mode", doc: "エディタ操作の状態にする（読み取り専用で移動・検索・コピー。C-c C-k で戻る）") { e, _ in
            let t = try e.requireTerminal()
            t.charMode = false
            e.message("端末: エディタ操作（C-c C-k で端末へ戻る）"); return .null
        }
        define("terminal-char-mode", doc: "キーを端末へ送る状態に戻す") { e, _ in
            let t = try e.requireTerminal()
            guard t.running else { throw EditorError("プロセスは終了しています") }
            t.charMode = true
            e.currentBuffer.mark = nil
            e.currentBuffer.markActive = false
            t.project()
            e.message(""); return .null
        }
        define("terminal-screen", doc: "端末の画面を読む",
               returns: "{lines, cursor: {row, col}, rows, cols, title, alt_screen, running}", recordable: false) { e, _ in
            let t = try e.requireTerminal()
            let em = t.emulator
            return .object([
                "lines": .list(em.screenLines.map { .string($0) }),
                "cursor": .object(["row": .int(em.cursorRow), "col": .int(em.cursorCol)]),
                "rows": .int(em.rows), "cols": .int(em.cols),
                "title": .string(em.title), "alt_screen": .bool(em.usingAltScreen), "running": .bool(t.running),
            ])
        }

        define("terminal-mouse", doc: "端末の中のアプリへマウスの事象を送る（アプリがマウスを求めているときだけ。求めていなければ false）。窓の事象（char モードの端末でキーマップ terminal-char に割り当ての無いマウスの事象）はこのコマンドを呼び、window・position・start を持ち物から引数に解決して渡す。そのときはアプリが求めていなければ、ホイール（代替画面は矢印・本画面は窓のスクロール）・クリック（窓を選ぶだけ）・ドラッグ（copy モードに入って領域にする）の表示側の振る舞いをする。戻り値はアプリへ送ったか",
               params: [Param("event", .string, "press・release・drag・move・wheel-up・wheel-down"),
                        Param("col", .int, "桁（0 始まり）"), Param("row", .int, "画面の行（0 始まり）"),
                        Param("button", .int, "0 左・1 中・2 右", default: .int(0)),
                        Param("modifiers", .string, "shift・meta・control を空白で区切って", default: .string("")),
                        Param("window", .int, "事象の窓の番号（窓の事象だけ。外の口は省く）", default: .null),
                        Param("position", .int, "押した・動いた位置（本文の位置。窓の事象だけ。window と一緒に渡すと窓の事象として扱う）", default: .null),
                        Param("start", .int, "引き始めの位置（押した位置。ドラッグが copy モードの領域の始まりになる。窓の事象だけ）", default: .null)],
               returns: "送ったか", recordable: false) { e, a in
            let winArg = a["window"]?.intValue
            let targetWin: Window? = (winArg != nil) ? try e.resolveMouseWindow(winArg) : nil
            let t: TerminalSession
            if let w = targetWin {
                guard let term = w.buffer.terminal else { throw EditorError("端末のバッファではありません: \(w.buffer.name)") }
                t = term
            } else {
                t = try e.requireTerminal()
            }
            guard let ev = TerminalMouseEvent(rawValue: a.string("event")) else { throw EditorError("event が読めません: \(a.string("event"))") }
            let m = a["modifiers"]?.stringValue ?? ""
            if let bytes = t.emulator.mouseBytes(ev, button: a["button"]?.intValue ?? 0, col: a.int("col"), row: a.int("row"),
                                                 shift: m.contains("shift"), meta: m.contains("meta"), control: m.contains("control")) {
                t.send(bytes)
                return .bool(true)
            }
            // 窓の事象でアプリがマウスを求めていないときのフォールバック
            if let w = targetWin, w !== e.minibufferWindow {
                switch ev {
                case .wheelUp, .wheelDown:
                    let up = (ev == .wheelUp)
                    if t.emulator.usingAltScreen {
                        let key = up ? "<up>" : "<down>"
                        if let bytes = TerminalSession.bytes(forKey: key, appCursor: t.emulator.appCursorKeys) {
                            for _ in 0..<3 { t.send(bytes) }
                        }
                    } else {
                        e.scrollWindow(w, byRows: up ? -3 : 3)
                    }
                case .press:
                    e.selectWindow(w)
                case .drag:
                    if let start = a["start"]?.intValue, let pos = a["position"]?.intValue, start != pos {
                        t.charMode = false
                        e.selectWindow(w)
                        w.buffer.mark = w.buffer.makeMarker(w.buffer.clamp(start))
                        w.buffer.markActive = true
                        w.goto(pos)
                        e.message("端末: エディタ操作（C-c C-k で端末へ戻る）")
                    }
                default:
                    break
                }
            }
            return .bool(false)
        }
    }
}
