import AppKit
import NECore
import NEScript
import NEAssist

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let editor = Editor()
    lazy var scripting = Scripting(editor: editor)
    var window: NSWindow!
    var view: FrameView!
    private var pendingFiles: [OpenRequest] = []
    private var launched = false

    /// 検証用: NE_SNAPSHOT=出力.png NE_SCRIPT=台本.js で、台本を流して画面を書き出し終了する
    private let env = ProcessInfo.processInfo.environment
    private var snapshotMode: Bool { env["NE_SNAPSHOT"] != nil }

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMenu()

        view = FrameView(editor: editor)
        let size: NSSize = {
            if let s = env["NE_SIZE"]?.split(separator: "x"), s.count == 2,
               let w = Double(s[0]), let h = Double(s[1]) { return NSSize(width: w, height: h) }
            return NSSize(width: 900, height: 700)
        }()
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.contentView = view
        window.delegate = self
        window.center()
        window.setFrameAutosaveName(snapshotMode ? "" : "ne.main")
        window.makeFirstResponder(view)
        view.onChange = { [unowned self] in self.updateTitle() }

        editor.quitHandler = { NSApp.terminate(nil) }
        Assistant.install(on: editor)
        editor.redisplayHandler = { [unowned self] in self.view.refresh() }
        editor.terminalColors = { [unowned self] in
            func rgb(_ c: NSColor) -> (UInt8, UInt8, UInt8) {
                var out = (UInt8(0), UInt8(0), UInt8(0))
                self.view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    let s = c.usingColorSpace(.sRGB) ?? c
                    out = (UInt8(s.redComponent * 255), UInt8(s.greenComponent * 255), UInt8(s.blueComponent * 255))
                }
                return out
            }
            return (rgb(.textColor), rgb(.textBackgroundColor))
        }
        editor.beepHandler = { [unowned self] in if !self.snapshotMode { NSSound.beep() } }
        editor.clipboardWrite = { s in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s, forType: .string)
        }
        editor.clipboardRead = { NSPasteboard.general.string(forType: .string) }

        if snapshotMode {
            // 検証用: キーボードの事象を合成して表示側（keyDown）へ流す。characters に IME 越しの文字（全角など）を与えられる
            editor.define("ui-key-event", doc: "（検証用）キーの事象を合成して keyDown に流す",
                          params: [Param("key_code", .int, "仮想キーコード"), Param("characters", .string, "事象の文字")],
                          recordable: false) { [unowned self] _, a in
                let c = a.string("characters")
                if let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: self.window.windowNumber, context: nil, characters: c,
                                             charactersIgnoringModifiers: c, isARepeat: false,
                                             keyCode: UInt16(a["key_code"]?.intValue ?? 0)) {
                    self.view.keyDown(with: ev)
                }
                return .null
            }
        }
        // 設定の読み込み順: 既定値 → ~/.ne/custom.json（customize が書く）→ ~/.ne/init.js（手書き。後から上書き）
        editor.optionChanged = { [unowned self] name in
            if name == "font-size" || name == "font-family" { self.view.applyFontOptions() }
            self.view.refresh()
        }
        if !snapshotMode {
            let custom = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ne/custom.json")
            editor.customFile = custom
            let bad = editor.loadCustomOptions(from: custom)
            if !bad.isEmpty { editor.message("custom.json: 型の合わない値を飛ばしました: \(bad.joined(separator: ", "))") }
        }
        view.applyFontOptions()

        // 同梱のモード（JS）→ custom.json の値は登録された時点で効く → init.js
        if let dir = Scripting.bundledModesDirectory { scripting.loadDirectory(dir) }
        if !scripting.loadErrors.isEmpty { editor.message("モードの読み込みで誤り: \(scripting.loadErrors.joined(separator: " / "))") }
        if !snapshotMode {
            let initURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ne/init.js")
            scripting.load(initURL)
        }

        // コマンドラインで渡されたファイル（+行 で行を指定。-NSxxx などのフラグは飛ばす）
        let args = Editor.openRequests(fromArguments: Array(CommandLine.arguments.dropFirst()),
                                       cwd: FileManager.default.currentDirectoryPath)
        pendingFiles.append(contentsOf: args)
        launched = true
        openPending()

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        view.refresh()

        if snapshotMode { runSnapshot() }
    }

    /// Finder・open コマンド・URL スキーム（nemac://open?path=…&line=…）から開く。無いファイルは新しいバッファ
    func application(_ application: NSApplication, open urls: [URL]) {
        pendingFiles.append(contentsOf: urls.compactMap(Editor.openRequest(from:)))
        if launched { openPending(); view.refresh() }
    }

    private func openPending() {
        for r in pendingFiles {
            do { try editor.open(r) } catch { editor.message("\((error as? EditorError)?.message ?? "\(error)")") }
        }
        pendingFiles.removeAll()
    }

    private func updateTitle() {
        let w = editor.selectedWindow === editor.minibufferWindow ? editor.layout.windows[0] : editor.selectedWindow
        let b = w.buffer
        window.title = b.name
        window.representedURL = b.fileURL
        window.isDocumentEdited = b.modified && b.fileURL != nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        editor.run("save-buffers-kill-terminal")
        view.refresh()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // 他のアプリへ移るときは、M-x のために切り替えた入力ソースを元に戻す
    func applicationWillResignActive(_ note: Notification) {
        if view?.controlsInputSource == true { InputSource.sync(wantsASCII: false) }
    }

    func applicationDidBecomeActive(_ note: Notification) { view?.refresh() }

    func applicationWillTerminate(_ note: Notification) {
        if view?.controlsInputSource == true { InputSource.sync(wantsASCII: false) }
    }

    // MARK: - 検証用の撮影

    private func runSnapshot() {
        if let path = env["NE_SCRIPT"] {
            if !scripting.load(URL(fileURLWithPath: path)) {
                FileHandle.standardError.write("cannot read script \(path)\n".data(using: .utf8)!)
            }
        }
        view.refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["NE_WAIT"] ?? "") ?? 0.3)) { [self] in
            view.display()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let out = URL(fileURLWithPath: env["NE_SNAPSHOT"]!)
            try? rep.representation(using: .png, properties: [:])?.write(to: out)
            // 台本の検査に使えるよう、状態も出す
            print("echo: \(editor.echo)")
            print("buffer: \(editor.currentBuffer.name) point: \(editor.point) windows: \(editor.layout.windows.count)")
            exit(0)
        }
    }

    // MARK: - メニュー

    @objc func runCommand(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        editor.run(name)
        view.refresh()
    }

    private func buildMenu() {
        let main = NSMenu()
        func item(_ title: String, _ cmd: String, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: #selector(runCommand(_:)), keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.representedObject = cmd
            i.target = self
            return i
        }
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem()
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            top.submenu = m
            main.addItem(top)
        }
        let quit = NSMenuItem(title: "ne を終了", action: #selector(runCommand(_:)), keyEquivalent: "q")
        quit.representedObject = "save-buffers-kill-terminal"
        quit.target = self
        submenu("ne", [
            NSMenuItem(title: "ne について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
            .separator(),
            item("設定…", "customize", ","),
            .separator(),
            NSMenuItem(title: "ne を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            .separator(),
            quit,
        ])
        submenu("ファイル", [
            item("開く…", "find-file", "o"),
            item("保存", "save-buffer", "s"),
            item("別名で保存…", "write-file", "s", [.command, .shift]),
            .separator(),
            item("バッファを閉じる", "kill-buffer", "w"),
        ])
        submenu("編集", [
            item("取り消す", "undo", "z"),
            .separator(),
            item("カット", "kill-region", "x"),
            item("コピー", "kill-ring-save", "c"),
            item("ペースト", "yank", "v"),
            item("すべてを選択", "mark-whole-buffer", "a"),
            .separator(),
            item("検索", "isearch-forward", "f"),
        ])
        submenu("ウインドウ", [
            item("上下に分割", "split-window-below", "2"),
            item("左右に分割", "split-window-right", "3"),
            item("次の窓", "other-window", "`"),
            item("この窓を閉じる", "delete-window", "0"),
            item("他の窓を閉じる", "delete-other-windows", "1"),
            .separator(),
            NSMenuItem(title: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
        ])
        NSApp.mainMenu = main
    }
}
