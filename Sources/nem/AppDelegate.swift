import AppKit
import UserNotifications
import NemCore
import NemScript
import NemAssist

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let editor = Editor()
    lazy var scripting = Scripting(editor: editor)
    /// フレームごとの macOS の窓とビュー（C-x 5）
    private var frameWindows: [ObjectIdentifier: (window: NSWindow, view: FrameView)] = [:]
    /// いまのフレームの窓とビュー
    var window: NSWindow! { frameWindows[ObjectIdentifier(editor.currentFrame)]?.window ?? frameWindows.values.first?.window }
    var view: FrameView! { frameWindows[ObjectIdentifier(editor.currentFrame)]?.view ?? frameWindows.values.first?.view }
    var allViews: [FrameView] { frameWindows.values.map(\.view) }
    /// プレビューの窓（バッファごと）
    private var previews: [ObjectIdentifier: PreviewWindow] = [:]
    /// 外からコマンドを受ける口（AD-3。nem-mcp がつなぐ）
    private var remote: RemoteServer?
    private var pendingFiles: [OpenRequest] = []
    private var launched = false
    /// 終了を確かめ終えた（save-buffers-kill-terminal が quitHandler を呼んだ）。applicationShouldTerminate で二度問わない
    private var quitConfirmed = false

    /// 検証用: NEM_SNAPSHOT=出力.png NEM_SCRIPT=台本.js で、台本を流して画面を書き出し終了する
    private let env = ProcessInfo.processInfo.environment
    private var snapshotMode: Bool { env["NEM_SNAPSHOT"] != nil }
    /// -q・--no-init-file（files-state.md §1.3）: custom.json・user package・init.js を読まずに起動する（Emacs と同じ名前）
    private var quickStart: Bool { CommandLine.arguments.dropFirst().contains { $0 == "-q" || $0 == "--no-init-file" } }
    /// 状態の置き場（~/.nem。検証用に環境変数 NEM_HOME で別の場所にできる。nem.win と同じ名前）
    private var nemDirectory: URL {
        env["NEM_HOME"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nem")
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        // .app でなく起動したとき（swift run nem など）も Dock にアイコンを出す（アイコンは scripts/make-icon.swift で作る）
        if Bundle.main.url(forResource: "AppIcon", withExtension: "icns") == nil {
            let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.icns")
            if let img = NSImage(contentsOf: src) { NSApp.applicationIconImage = img }
        }
        buildMenu()

        openWindow(for: editor.currentFrame, first: true)
        editor.frameCreated = { [unowned self] f in
            self.openWindow(for: f, first: false)
            self.refreshAll()
        }
        editor.frameDeleted = { [unowned self] f in
            guard let fw = self.frameWindows.removeValue(forKey: ObjectIdentifier(f)) else { return }
            fw.window.delegate = nil
            fw.window.close()
        }
        editor.frameRaised = { [unowned self] f in
            self.frameWindows[ObjectIdentifier(f)]?.window.makeKeyAndOrderFront(nil)
            self.refreshAll()
        }

        editor.quitHandler = { [unowned self] in self.quitConfirmed = true; NSApp.terminate(nil) }
        Assistant.install(on: editor)
        editor.redisplayHandler = { [unowned self] in self.refreshAll() }
        editor.previewHandler = { [unowned self] b in
            if let p = self.previews[ObjectIdentifier(b)] {
                p.window.orderFront(nil); p.update(force: true); return
            }
            let p = PreviewWindow(editor: self.editor, buffer: b, beside: self.window)
            p.onClose = { [unowned self] in self.previews[ObjectIdentifier(b)] = nil }
            self.previews[ObjectIdentifier(b)] = p
        }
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
        editor.inputMethodList = { InputSource.listNames() }
        editor.inputMethodCurrent = { InputSource.currentName() }
        editor.inputMethodSelect = { name in InputSource.select(name: name) }
        editor.shareHandler = { [unowned self] text in
            guard let v = self.view else { return }
            let picker = NSSharingServicePicker(items: [text])
            picker.show(relativeTo: CGRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1), of: v, preferredEdge: .minY)
        }
        editor.dragRegionHandler = { [unowned self] text in
            self.view?.beginExternalTextDrag(text)
        }
        editor.notificationHandler = { [unowned self] title, body in
            guard !self.snapshotMode, !NSApp.isActive else { return }
            NSApp.requestUserAttention(.informationalRequest)
            // UNUserNotificationCenter は .app バンドル起動時のみ安全に利用できる
            guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return }
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                center.add(req)
            }
        }
        // S-28: JS 実行中に 100ms ごとにキュー内の C-g を確認して中断できるようにする
        scripting.checkInterruptHandler = {
            guard let ev = NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: false) else { return false }
            let flags = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .control && ev.charactersIgnoringModifiers?.lowercased() == "g" {
                _ = NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true)
                return true
            }
            return false
        }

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
            // 検証用: マウスの事象を合成する（x・y はビューの座標。上が 0）
            editor.define("ui-mouse-event", doc: "（検証用）マウスの事象を合成して流す",
                          params: [Param("kind", .string, "down・drag・up"), Param("x", .int, "x"), Param("y", .int, "y"),
                                   Param("clicks", .int, "押した回数", default: .int(1))],
                          recordable: false) { [unowned self] _, a in
                let v = self.view!
                let p = v.convert(NSPoint(x: a.int("x"), y: a.int("y")), to: nil)
                let type: NSEvent.EventType = ["down": .leftMouseDown, "drag": .leftMouseDragged, "up": .leftMouseUp][a.string("kind")] ?? .leftMouseDown
                if let ev = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0,
                                               windowNumber: self.window.windowNumber, context: nil, eventNumber: 0,
                                               clickCount: a["clicks"]?.intValue ?? 1, pressure: 1) {
                    switch type {
                    case .leftMouseDown: v.mouseDown(with: ev)
                    case .leftMouseDragged: v.mouseDragged(with: ev)
                    default: v.mouseUp(with: ev)
                    }
                }
                return .null
            }
        }
        if !snapshotMode && env["NEM_HOME"] == nil { migrateFromOldName() }
        // 設定の読み込み順: 既定値 → ~/.nem/custom.json（customize が書く）→ ~/.nem/init.js（手書き。後から上書き）
        editor.optionChanged = { [unowned self] name in
            if name == "font-size" || name == "font-family" { self.allViews.forEach { $0.applyFontOptions() } }
            self.refreshAll()
        }
        // 起動時の知らせ（読めなかったもの・型の合わない値・JS の誤り）は、最後に 1 つにまとめて出す
        var notices: [String] = []
        if !snapshotMode {
            let custom = nemDirectory.appendingPathComponent("custom.json")
            editor.customFile = custom
            editor.stateDirectory = custom.deletingLastPathComponent()
            LLMSettings.storageFileURL = custom.deletingLastPathComponent().appendingPathComponent("llm.json")
            var badState = editor.loadPersistentState()
            if quickStart {
                // -q は custom.json を読まず、書かない（読まなかった中身を既定値で上書きしない）
                editor.customFileRefusal = "-q で起動しているので custom.json に保存しません"
            } else {
                let bad = editor.loadCustomOptions(from: custom)
                // 読めない custom.json は上書きせず、読めなかったものに並べる（S-30）
                if editor.unreadableCustomFile != nil { badState.append("custom.json") }
                if !bad.isEmpty { notices.append("custom.json: 型の合わない値を飛ばしました: \(bad.joined(separator: ", "))") }
            }
            if !badState.isEmpty { notices.append("読めなかったもの: \(badState.joined(separator: ", "))") }
        }
        allViews.forEach { $0.applyFontOptions() }

        // 同梱の JS（built-in package）→ user package（user-scripts-directory）→ init.js。custom.json の値は登録された時点で効く
        // （型が合わなければ捨てる）。-q では user package を読まず（disabled で記録）、init.js も読まない
        let initURL = snapshotMode ? nil : nemDirectory.appendingPathComponent("init.js")
        let userScripts = snapshotMode ? nil
            : Packages.resolveScriptsDirectory(editor.option("user-scripts-directory").stringValue ?? "~/.nem/scripts", nemDirectory: nemDirectory)
        scripting.loadStartup(scripts: Scripting.bundledScriptsDirectory, userScripts: userScripts, initFile: initURL,
                              quick: quickStart, notices: notices)

        // 外からコマンドを受ける口（~/.nem/nem.sock。撮影・検証では NEM_SOCKET で場所を指定したときだけ）
        let sockPath = env["NEM_SOCKET"] ?? (snapshotMode ? nil : nemDirectory.appendingPathComponent("nem.sock").path)
        if let sockPath, editor.boolOption("remote-enabled") || env["NEM_SOCKET"] != nil {
            let r = RemoteServer(editor: editor, path: sockPath)
            do { try r.start(); remote = r } catch { editor.message("外からの口を開けません: \((error as? EditorError)?.message ?? "\(error)")") }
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

    /// フレームの macOS の窓を開く（最初の窓だけ位置を覚える。2 つ目からは重ねてずらす）
    private func openWindow(for f: Frame, first: Bool) {
        let v = FrameView(editor: editor, frame: f)
        let size: NSSize = {
            if let s = env["NEM_SIZE"]?.split(separator: "x"), s.count == 2,
               let w = Double(s[0]), let h = Double(s[1]) { return NSSize(width: w, height: h) }
            return window?.frame.size ?? NSSize(width: 900, height: 700)
        }()
        let prev = window
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.contentView = v
        w.delegate = self
        w.isReleasedWhenClosed = false
        if first {
            w.center()
            w.setFrameAutosaveName(snapshotMode ? "" : "nem.main")
        } else if let prev {
            w.setFrameTopLeftPoint(prev.cascadeTopLeft(from: NSPoint(x: prev.frame.minX, y: prev.frame.maxY)))
        }
        w.makeFirstResponder(v)
        v.onChange = { [unowned self, unowned v] in self.updateTitle(v) }
        frameWindows[ObjectIdentifier(f)] = (w, v)
        v.applyFontOptions()
        if !first { w.makeKeyAndOrderFront(nil) }
    }

    /// 名前を ne から nem に変える前の設定を引き継ぐ（初回だけ。元は消さない）
    ///   ~/.ne → ~/.nem（custom.json・init.js・マクロ・履歴など）／ UserDefaults（app.ne.mac → app.nem.mac の LLM の設定）
    private func migrateFromOldName() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let old = home.appendingPathComponent(".ne"), new = home.appendingPathComponent(".nem")
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path, isDirectory: &isDir), isDir.boolValue {
            try? fm.createDirectory(at: new, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] where !name.hasSuffix(".sock") {
                try? fm.copyItem(at: old.appendingPathComponent(name), to: new.appendingPathComponent(name))
            }
            // init.js などの中の ~/.ne/ も新しい場所に（ne. の口は別名で動くのでそのまま）
            for name in ["init.js"] {
                let f = new.appendingPathComponent(name)
                if let s = try? String(contentsOf: f, encoding: .utf8), s.contains("~/.ne/") {
                    try? s.replacingOccurrences(of: "~/.ne/", with: "~/.nem/").write(to: f, atomically: true, encoding: .utf8)
                }
            }
            editor.message("設定を ~/.ne から ~/.nem に写しました（~/.ne はそのまま残しています）")
        }
        let d = UserDefaults.standard
        if d.object(forKey: "llm.provider") == nil, let o = d.persistentDomain(forName: "app.ne.mac") {
            for (k, v) in o where k.hasPrefix("llm.") { d.set(v, forKey: k) }
        }
    }

    private func refreshAll() {
        allViews.forEach { $0.refresh() }
        // プレビューは中身が変われば追従。バッファを閉じたら窓も閉じる
        for (k, p) in previews {
            if editor.buffers.contains(where: { $0 === p.buffer }) { p.update() }
            else { previews[k] = nil; p.onClose = nil; p.window.close() }
        }
    }

    private func updateTitle(_ v: FrameView) {
        guard let w = frameWindows[ObjectIdentifier(v.neFrame)]?.window else { return }
        let sel = v.neFrame.selectedWindow === editor.minibufferWindow ? (editor.minibufferReturnWindow ?? v.neFrame.layout.windows[0]) : v.neFrame.selectedWindow
        let b = sel.buffer
        w.title = b.name
        w.representedURL = b.fileURL
        w.isDocumentEdited = b.modified && b.fileURL != nil
    }

    private func frame(of w: NSWindow) -> Frame? {
        editor.frames.first { frameWindows[ObjectIdentifier($0)]?.window === w }
    }

    /// 窓に焦点が移ったら、そのフレームを選ぶ（⌘` でも巡れる）
    func windowDidBecomeKey(_ note: Notification) {
        guard let w = note.object as? NSWindow, let f = frame(of: w) else { return }
        editor.selectFrame(f)
        refreshAll()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // フレームが複数なら、そのフレームだけを閉じる（窓は frameDeleted で閉じる）
        if editor.frames.count > 1, let f = frame(of: sender) {
            editor.endKeyInteractions()
            editor.run("delete-frame", args: ["frame": .int(f.id)])
            refreshAll()
            return false
        }
        // 検索・置換の最中でも、終了の問いへの答えが検索に入らないように、先に終えてから問う（S-17）
        editor.requestQuit()
        refreshAll()
        return false
    }

    /// OS からの終了の求め（ログアウト・システム終了・再起動・Dock の「終了」。S-18）。ファイルを持つ未保存のバッファがあれば
    /// 終了を取りやめ（macOS は「nem がログアウトを中断しました」と出す）、nem の中で save-buffers-kill-terminal の問いを出す。
    /// yes と答えれば quitHandler で終わる。強制の終了は止められない
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitConfirmed || editor.unsavedFileBuffers.isEmpty { return .terminateNow }
        if let w = window {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        editor.requestQuit()
        refreshAll()
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // 他のアプリへ移るときは、M-x のために切り替えた入力ソースを元に戻す
    func applicationWillResignActive(_ note: Notification) {
        if view?.controlsInputSource == true { InputSource.sync(wantsASCII: false) }
    }

    func applicationDidBecomeActive(_ note: Notification) { view?.refresh() }

    func applicationWillTerminate(_ note: Notification) {
        remote?.stop()
        if view?.controlsInputSource == true { InputSource.sync(wantsASCII: false) }
    }

    // MARK: - 検証用の撮影

    private func runSnapshot() {
        if let path = env["NEM_SCRIPT"] {
            if !scripting.load(URL(fileURLWithPath: path)) {
                FileHandle.standardError.write("cannot read script \(path)\n".data(using: .utf8)!)
            }
        }
        // 検証用: NEM_QUIT=close（閉じるボタン）・terminate（OS からの終了の求め）。台本の後に一度だけ送り、答えを出す。
        // 終了するときは quitHandler が NSApp.terminate を呼ぶ（撮影は exit で終わるので、ここでは印を出して続ける）
        if let q = env["NEM_QUIT"] {
            editor.quitHandler = { print("quit: confirmed") }
            if q == "close" { print("windowShouldClose: \(windowShouldClose(window))") }
            if q == "terminate" { print("applicationShouldTerminate: \(applicationShouldTerminate(NSApp) == .terminateCancel ? "cancel" : "now")") }
        }
        view.refresh()
        // IME の未確定の文字（NEM_MARKED=文字）。変換中の文節は全体
        if let m = env["NEM_MARKED"] {
            view.setMarkedText(m, selectedRange: NSRange(location: 0, length: (m as NSString).length),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        // NEM_APPEARANCE=dark で暗い外観
        if env["NEM_APPEARANCE"] == "dark" { NSApp.appearance = NSAppearance(named: .darkAqua) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["NEM_WAIT"] ?? "") ?? 0.3)) { [self] in
            view.display()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            // 撮った後でクリックする（NEM_CLICK="x,y;x,y"。ビューの座標・左上が原点）。当たった位置を出す
            for pair in (env["NEM_CLICK"] ?? "").split(separator: ";") {
                let xy = pair.split(separator: ",").compactMap { Double($0) }
                guard xy.count == 2, let w = view.window,
                      let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(NSPoint(x: xy[0], y: xy[1]), to: nil),
                                                  modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                view.mouseDown(with: ev)
                view.display()
                let b = editor.currentBuffer
                let l = b.line(of: editor.point)
                print("click \(pair) → line \(l + 1) index \(editor.point - b.lineStart(l)) char \(b.char(at: editor.point).map { String($0).debugDescription } ?? "EOF")")
            }
            if let n = env["NEM_TIMING"].flatMap({ Int($0) }), n > 0 {
                let t0 = Date()
                for _ in 0..<n { view.cacheDisplay(in: view.bounds, to: rep) }
                print(String(format: "draw: 平均 %.2f ms（%d 回）", Date().timeIntervalSince(t0) * 1000 / Double(n), n))
            }
            let out = URL(fileURLWithPath: env["NEM_SNAPSHOT"]!)
            try? rep.representation(using: .png, properties: [:])?.write(to: out)
            // プレビューの窓も撮る（NEM_PREVIEW_SNAPSHOT=出力.png）
            if let pp = env["NEM_PREVIEW_SNAPSHOT"], let p = previews.values.first {
                print("preview: \(p.buffer.name)")
                p.snapshot(to: URL(fileURLWithPath: pp)) { [self] in
                    print("echo: \(editor.echo)")
                    exit(0)
                }
                return
            }
            // 台本の検査に使えるよう、状態も出す
            print("echo: \(editor.echo)")
            print("buffer: \(editor.currentBuffer.name) point: \(editor.point) windows: \(editor.layout.windows.count)\(editor.frames.count > 1 ? " frames: \(editor.frames.count) nswindows: \(NSApp.windows.filter(\.isVisible).count)" : "")")
            exit(0)
        }
    }

    // MARK: - メニュー

    @objc func runCommand(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        if name == "save-buffers-kill-terminal" { editor.requestQuit(); refreshAll(); return }  // 検索の最中でも問いに答えられるように（S-17）
        editor.run(name)
        refreshAll()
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
        let quit = NSMenuItem(title: "nem を終了", action: #selector(runCommand(_:)), keyEquivalent: "q")
        quit.representedObject = "save-buffers-kill-terminal"
        quit.target = self
        submenu("nem", [
            NSMenuItem(title: "nem について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
            .separator(),
            item("設定…", "customize", ","),
            .separator(),
            NSMenuItem(title: "nem を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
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
            item("選択範囲を共有…", "share-region", ""),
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
