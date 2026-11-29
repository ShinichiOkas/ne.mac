import Foundation

/// フレーム（Emacs の frame = macOS の窓 1 つ）。窓の並びと選んでいる窓をフレームごとに持つ（C-x 5）
public final class Frame {
    private static var nextID = 1
    public let id: Int
    public internal(set) var layout: Layout
    public internal(set) var selectedWindow: Window

    init(window: Window) {
        id = Frame.nextID
        Frame.nextID += 1
        layout = .leaf(window)
        selectedWindow = window
    }
}

extension Editor {
    /// すべてのフレームのすべての窓（バッファを閉じる・端末の大きさ・出力を追うなどに使う）
    public var allWindows: [Window] { frames.flatMap { $0.layout.windows } }

    public func frame(of w: Window) -> Frame? { frames.first { $0.layout.contains(w) } }

    /// フレームを選ぶ（表示側が窓に焦点が移ったときに呼ぶ）。別のフレームのミニバッファは閉じる
    public func selectFrame(_ f: Frame) {
        guard f !== currentFrame, frames.contains(where: { $0 === f }) else { return }
        if minibufferActive, minibufferFrame !== f { exitMinibuffer(abort: true) }
        if isearch != nil { isearchExit() }
        pendingKeys.removeAll()
        currentFrame = f
    }

    /// 新しいフレームを作って選ぶ（buffer を出す。省略でいまのバッファ）
    @discardableResult
    public func makeFrame(showing b: Buffer? = nil) -> Frame {
        let buf = b ?? workingBuffer
        let w = Window(buffer: buf)
        w.goto(buf === currentBuffer ? point : buf.point.position)
        if minibufferActive { exitMinibuffer(abort: true) }
        let f = Frame(window: w)
        frames.append(f)
        currentFrame = f
        frameCreated?(f)
        return f
    }

    public func deleteFrame(_ f: Frame) throws {
        guard frames.count > 1 else { throw EditorError("Attempt to delete the sole visible or iconified frame") }
        if minibufferActive && minibufferFrame === f { exitMinibuffer(abort: true) }
        let i = frames.firstIndex { $0 === f } ?? 0
        frames.removeAll { $0 === f }
        if currentFrame === f { currentFrame = frames[min(i, frames.count - 1)] }
        frameDeleted?(f)
        frameRaised?(currentFrame)
    }

    func registerFrameCommands() {
        define("make-frame", doc: "新しいフレーム（macOS の窓）を作り、いまのバッファを出す（C-x 5 2）", returns: "フレームの数") { e, _ in
            e.makeFrame(); return .int(e.frames.count)
        }
        define("delete-frame", doc: "いまのフレームを閉じる（C-x 5 0）") { e, _ in
            try e.deleteFrame(e.currentFrame); return .null
        }
        define("delete-other-frames", doc: "いまのフレームだけを残す（C-x 5 1）") { e, _ in
            for f in e.frames where f !== e.currentFrame { try e.deleteFrame(f) }
            return .null
        }
        define("other-frame", doc: "count 個先のフレームへ（C-x 5 o）", params: [Param.count]) { e, a in
            guard e.frames.count > 1, let i = e.frames.firstIndex(where: { $0 === e.currentFrame }) else { return .null }
            let n = e.frames.count
            e.selectFrame(e.frames[((i + a.count) % n + n) % n])
            e.frameRaised?(e.currentFrame)
            return .null
        }
        let path = Param("path", .string, "ファイルのパス（~ 可）")
        define("find-file-other-frame", doc: "ファイルを新しいフレームで開く（C-x 5 f）", params: [path], returns: "バッファ名",
               interactive: ask("path", { _ in "Find file in other frame: " }, initial: { $0.defaultDirectory() },
                                completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory) })) { e, a in
            var isDir: ObjCBool = false
            let p = e.expandPath(a.string("path"))
            if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                e.makeFrame(); return .string(try e.dired(p).name)
            }
            let b = try e.findFile(p)
            e.makeFrame(showing: b)
            return .string(b.name)
        }
        define("switch-to-buffer-other-frame", doc: "バッファを新しいフレームで出す（C-x 5 b）",
               params: [Param("name", .string, "バッファ名")], returns: "バッファ名",
               interactive: { e, _, proceed in
                   let def = e.otherBuffer()?.name ?? "*scratch*"
                   e.readString("Switch to buffer in other frame (default \(def)): ", completion: .buffers(e)) { n in
                       proceed(["name": .string(n.isEmpty ? def : n)])
                   }
               }) { e, a in
            let n = a.string("name")
            let b = e.buffer(named: n) ?? e.createBuffer(n)
            e.makeFrame(showing: b)
            return .string(b.name)
        }
        define("dired-other-frame", doc: "Dired を新しいフレームで開く（C-x 5 d）", params: [Param("directory", .string, "ディレクトリ")],
               returns: "バッファ名",
               interactive: ask("directory", { _ in "Dired in other frame (directory): " }, initial: { $0.defaultDirectory() },
                                completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory, directoriesOnly: true) })) { e, a in
            e.makeFrame()
            return .string(try e.dired(a.string("directory")).name)
        }
        define("frame-list", doc: "フレームの一覧を返す", returns: "[{id, buffer, windows, selected}]", recordable: false) { e, _ in
            .list(e.frames.map { f in
                .object(["id": .int(f.id), "buffer": .string(f.selectedWindow === e.minibufferWindow ? (e.minibufferReturnWindow?.buffer.name ?? "") : f.selectedWindow.buffer.name),
                         "windows": .int(f.layout.windows.count), "selected": .bool(f === e.currentFrame)])
            })
        }
        for (k, c) in [("C-x 5 2", "make-frame"), ("C-x 5 0", "delete-frame"), ("C-x 5 1", "delete-other-frames"),
                       ("C-x 5 o", "other-frame"), ("C-x 5 f", "find-file-other-frame"), ("C-x 5 C-f", "find-file-other-frame"),
                       ("C-x 5 b", "switch-to-buffer-other-frame"), ("C-x 5 d", "dired-other-frame")] {
            globalMap.bind(k, c)
        }
    }
}
