import Foundation

public struct Command {
    public let name: String
    public let doc: String
    public let implemented: Bool
    public let run: (Editor) -> Void
}

/// コマンドの中で起きた利用者向けの誤り（"Beginning of buffer" など）
public struct EditorError: Error {
    public let message: String
    public init(_ m: String) { message = m }
}

/// エディタ全体の状態（Emacs の frame ＋ グローバル状態）。表示側に依存しない。
public final class Editor {
    public private(set) var buffers: [Buffer] = []
    public internal(set) var layout: Layout
    public internal(set) var selectedWindow: Window

    // ミニバッファ
    public let minibufferBuffer = Buffer(name: " *Minibuf*")
    public let minibufferWindow: Window
    public internal(set) var minibufferPrompt: String?
    /// 入力を伏せ字で表示する（API キーなど）
    public internal(set) var minibufferSecret = false
    var minibufferCallback: ((String) -> Void)?
    var minibufferReturnWindow: Window?
    public var minibufferActive: Bool { minibufferPrompt != nil }

    /// エコー領域の文言
    public internal(set) var echo: String = ""

    public let globalMap = Keymap()
    public let minibufferMap = Keymap()
    public internal(set) var commands: [String: Command] = [:]

    var pendingKeys: [String] = []
    public internal(set) var lastCommand: String?
    public internal(set) var thisCommand: String?
    /// self-insert-command が挿入する文字列
    var pendingInsert: String = ""

    public internal(set) var killRing: [String] = []
    var lastClipboardRead: String?

    public internal(set) var isearch: ISearchState?
    var lastSearch = ""

    // 表示・環境側から差し込む口
    public var quitHandler: (() -> Void)?
    public var beepHandler: (() -> Void)?
    public var clipboardWrite: ((String) -> Void)?
    public var clipboardRead: (() -> String?)?
    /// 拡張言語の式を評価して結果の文字列を返す（M-:）
    public var evalHandler: ((String) -> String)?
    /// 文章を LLM に渡し、応答を返す（M-x llm・M-x siri）。
    /// 第 1 引数は提供元の名前（nil なら利用者が選んだもの。"apple" は端末内モデル）。
    /// 第 3 引数は表示用の提供元名を返す。完了は main スレッドで呼ぶこと。
    public var assistantHandler: ((String?, String, @escaping (Result<String, Error>) -> Void) -> Void)?
    /// 表示用: 提供元の名前（nil なら選ばれているもの）→ "anthropic:claude-opus-5-5" など
    public var assistantLabel: ((String?) -> String)?
    /// 非同期の処理が終わったときに再描画を頼む口
    public var redisplayHandler: (() -> Void)?

    public init() {
        let scratch = Buffer(name: "*scratch*",
                             text: "// ne — macOS ネイティブの Emacs 系エディタ\n// M-x でコマンド、M-: で JavaScript を評価します。\n\n")
        scratch.modified = false
        scratch.undoList.removeAll()
        buffers = [scratch]
        let w = Window(buffer: scratch)
        w.goto(scratch.count)
        layout = .leaf(w)
        selectedWindow = w
        minibufferWindow = Window(buffer: minibufferBuffer)
        registerBuiltinCommands()
        installDefaultKeymap()
    }

    public var currentBuffer: Buffer { selectedWindow.buffer }
    public var point: Int {
        get { selectedWindow.point.position }
        set { selectedWindow.goto(newValue) }
    }

    // MARK: - バッファ管理

    public func buffer(named name: String) -> Buffer? { buffers.first { $0.name == name } }

    /// 同名があれば <2> などを付けて一意にする
    public func uniqueBufferName(_ base: String) -> String {
        if buffer(named: base) == nil { return base }
        var i = 2
        while buffer(named: "\(base)<\(i)>") != nil { i += 1 }
        return "\(base)<\(i)>"
    }

    @discardableResult
    public func createBuffer(_ name: String, text: String = "") -> Buffer {
        let b = Buffer(name: uniqueBufferName(name), text: text)
        b.modified = false
        b.undoList.removeAll()
        buffers.append(b)
        return b
    }

    public func switchTo(_ b: Buffer) {
        // 最近使ったものを末尾へ（C-x b の既定に使う）
        buffers.removeAll { $0 === b }
        buffers.append(b)
        selectedWindow.show(b)
    }

    /// 直前に使っていた（今表示していない）バッファ
    public func otherBuffer() -> Buffer? {
        let shown = Set(layout.windows.map { ObjectIdentifier($0.buffer) })
        return buffers.reversed().first { !shown.contains(ObjectIdentifier($0)) }
            ?? buffers.reversed().first { $0 !== currentBuffer }
    }

    public func killBuffer(_ b: Buffer) {
        buffers.removeAll { $0 === b }
        if buffers.isEmpty { buffers.append(createBufferDetached("*scratch*")) }
        for w in layout.windows where w.buffer === b {
            w.show(otherBufferFor(excluding: b))
        }
    }

    private func createBufferDetached(_ name: String) -> Buffer {
        let b = Buffer(name: name)
        b.modified = false
        return b
    }

    private func otherBufferFor(excluding b: Buffer) -> Buffer {
        buffers.reversed().first { $0 !== b } ?? buffers[0]
    }

    /// ファイルを開く（既に開いていればそのバッファ）
    public func findFile(_ path: String) throws -> Buffer {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        if let b = buffers.first(where: { $0.fileURL == url }) { return b }
        var text = ""
        var exists = false
        if FileManager.default.fileExists(atPath: url.path) {
            exists = true
            do {
                text = try String(contentsOf: url, encoding: .utf8)
            } catch {
                throw EditorError("Cannot read \(url.path): UTF-8 以外の文字コードは未実装")
            }
        }
        let b = createBuffer(url.lastPathComponent, text: text)
        b.fileURL = url
        if !exists { message("(New file)") }
        return b
    }

    public func save(_ b: Buffer) throws {
        guard let url = b.fileURL else { throw EditorError("Buffer has no file") }
        try b.string.write(to: url, atomically: true, encoding: .utf8)
        b.modified = false
        message("Wrote \(url.path)")
    }

    // MARK: - 窓

    public func splitWindow(sideBySide: Bool) {
        let w = selectedWindow
        guard w !== minibufferWindow else { return }
        let n = Window(buffer: w.buffer)
        n.goto(w.point.position)
        n.visibleLines = w.visibleLines
        layout = layout.replacing(w, with: sideBySide ? .sideBySide([.leaf(w), .leaf(n)])
                                                       : .stacked([.leaf(w), .leaf(n)]))
    }

    public func deleteWindow(_ w: Window) throws {
        guard let l = layout.removing(w) else { throw EditorError("Attempt to delete minibuffer or sole ordinary window") }
        let ws = layout.windows
        let idx = ws.firstIndex { $0 === w } ?? 0
        layout = l
        if selectedWindow === w {
            let rest = layout.windows
            selectedWindow = rest[min(idx, rest.count - 1)]
        }
    }

    public func deleteOtherWindows() {
        let w = selectedWindow === minibufferWindow ? (minibufferReturnWindow ?? layout.windows[0]) : selectedWindow
        layout = .leaf(w)
        if !minibufferActive { selectedWindow = w }
    }

    public func selectWindow(_ w: Window) {
        if minibufferActive && selectedWindow === minibufferWindow && w !== minibufferWindow {
            minibufferReturnWindow = w
        }
        selectedWindow = w
    }

    public func otherWindow(_ n: Int = 1) {
        var ws = layout.windows
        if minibufferActive { ws.append(minibufferWindow) }
        guard let i = ws.firstIndex(where: { $0 === selectedWindow }) else { return }
        selectedWindow = ws[((i + n) % ws.count + ws.count) % ws.count]
    }

    // MARK: - 文言

    public func message(_ s: String) { echo = s }

    func notImplemented(_ name: String) {
        message("未実装: \(name)")
        beepHandler?()
    }

    // MARK: - コマンド

    public func defineCommand(_ name: String, doc: String = "", implemented: Bool = true,
                              _ run: @escaping (Editor) -> Void) {
        commands[name] = Command(name: name, doc: doc, implemented: implemented, run: run)
    }

    /// 骨格だけ用意して「未実装」と答えるコマンド
    func defineUnimplemented(_ name: String, doc: String = "") {
        defineCommand(name, doc: doc, implemented: false) { $0.notImplemented(name) }
    }

    /// 名前でコマンドを実行する
    public func run(_ name: String) {
        guard let c = commands[name] else {
            message("\(name) は定義されていません")
            beepHandler?()
            return
        }
        thisCommand = name
        let b = currentBuffer
        // 連続する文字入力・削除は 1 つの取り消し単位にまとめる（Emacs の amalgamating）
        let amalgamating = ["self-insert-command", "delete-char", "delete-backward-char"]
        if !(amalgamating.contains(name) && lastCommand == name) {
            b.undoBoundary()
        }
        c.run(self)
        // 編集したら領域の強調をやめる（transient-mark-mode）
        if ["self-insert-command", "newline", "delete-char", "delete-backward-char", "yank",
            "kill-line", "kill-word", "backward-kill-word", "undo", "open-line"].contains(name) {
            b.markActive = false
        }
        if name != "keyboard-quit" && name != "universal-argument" {
            lastCommand = name
        }
        thisCommand = nil
    }

    /// コマンドの中から誤りを報告する
    public func signal(_ e: EditorError) {
        message(e.message)
        beepHandler?()
    }

    // MARK: - 入力

    /// 修飾つきのキー・特殊キー（"C-f", "RET" など）を 1 つ処理する
    public func handleKey(_ rawKey: String) {
        var key = rawKey
        if pendingKeys.isEmpty && !minibufferActive { echo = "" }

        if isearch != nil {
            if isearchHandle(key) { return }
        }

        // ESC は Meta の前置き
        if key == "ESC" && pendingKeys.last != "ESC" {
            pendingKeys.append("ESC")
            echo = (pendingKeys.dropLast().map { $0 + " " }.joined()) + "ESC-"
            return
        }
        if pendingKeys.last == "ESC" && key != "ESC" && !key.hasPrefix("M-") {
            pendingKeys.removeLast()
            key = "M-" + key
        }
        pendingKeys.append(key)

        let inMinibuffer = minibufferActive && selectedWindow === minibufferWindow
        let binding = (inMinibuffer ? minibufferMap.lookup(sequence: pendingKeys) : nil)
            ?? globalMap.lookup(sequence: pendingKeys)

        switch binding {
        case .prefix?:
            echo = pendingKeys.joined(separator: " ") + "-"
        case .command(let name)?:
            pendingKeys.removeAll()
            if !minibufferActive || inMinibuffer { if echo.hasSuffix("-") { echo = "" } }
            run(name)
        case nil:
            let seq = pendingKeys.joined(separator: " ")
            pendingKeys.removeAll()
            if seq.count == 1 {
                insertText(seq)
            } else if seq == "C-g" {
                run("keyboard-quit")
            } else {
                message("\(seq) is undefined")
                beepHandler?()
            }
        }
    }

    /// IME・通常の文字入力
    public func insertText(_ s: String) {
        if !pendingKeys.isEmpty {
            // 前置きの途中に文字が来たらキーとして扱う
            if s.count == 1 { handleKey(s); return }
            pendingKeys.removeAll()
        }
        if isearch != nil {
            isearchAppend(s)
            return
        }
        if !minibufferActive { echo = "" }
        pendingInsert = s
        run("self-insert-command")
        pendingInsert = ""
    }

    /// 「C-x C-f」のような列を順に流す（台本・テスト用）
    public func feedKeys(_ sequence: String) {
        for k in Keymap.parse(sequence) { handleKey(k) }
    }

    // MARK: - ミニバッファ

    public func readString(_ prompt: String, initial: String = "", secret: Bool = false,
                           _ done: @escaping (String) -> Void) {
        guard !minibufferActive else {
            signal(EditorError("Command attempted to use minibuffer while in minibuffer"))
            return
        }
        minibufferBuffer.setText(initial)
        minibufferBuffer.modified = false
        minibufferPrompt = prompt
        minibufferSecret = secret
        minibufferCallback = done
        minibufferReturnWindow = selectedWindow
        selectedWindow = minibufferWindow
        minibufferWindow.goto(minibufferBuffer.count)
        echo = ""
    }

    func exitMinibuffer(abort: Bool) {
        guard minibufferActive else { return }
        let text = minibufferBuffer.string
        let cb = minibufferCallback
        minibufferPrompt = nil
        minibufferSecret = false
        minibufferCallback = nil
        let ret = minibufferReturnWindow ?? layout.windows[0]
        selectedWindow = layout.contains(ret) ? ret : layout.windows[0]
        minibufferReturnWindow = nil
        if abort { message("Quit") } else { cb?(text) }
    }
}
