import Foundation

// AD-3: 外から起動中の nem のコマンドを呼ぶ口（MCP サーバー nem-mcp がこれにつなぐ）。
// ~/.nem/nem.sock（自分のユーザーだけが読み書きできる Unix ソケット）で、1 行 1 つの JSON を受けて返す:
//   → {"id": 1, "command": "buffer-lines", "args": {"start": 1}}      ← {"id": 1, "ok": true, "result": ...}
//   → {"id": 2, "method": "tools"}                                    ← {"id": 2, "ok": true, "result": [ツールの宣言]}
// 既定は読むだけ（remoteReadCommands）。書き換えるコマンドは remote-allow-write が t のときだけ。

public final class RemoteServer {
    /// 既定で外から呼べる（読むだけの）コマンド
    public static let readCommands: Set<String> = [
        "buffer-list", "buffer-info", "buffer-lines", "search-lines", "buffer-substring", "buffer-name", "point", "region",
        "window-list", "frame-list", "current-message", "mode-info", "describe-command", "get-option", "list-options",
        "project-info", "dired-list", "kbd-macro-contents", "ai-status", "pwd", "terminal-screen", "minibuffer-history",
        "completing-read-candidates", "describe-coding-system", "sleep-for", "buffer-string",
    ]
    /// 書き換えを許しても外からは呼ばせないもの（終了・秘密）
    public static let neverCommands: Set<String> = ["save-buffers-kill-terminal", "llm-set-api-key", "ui-key-event", "ui-mouse-event"]

    unowned let editor: Editor
    public let path: String
    private var fd: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int32: (source: DispatchSourceRead, buffer: Data)] = [:]

    public init(editor: Editor, path: String) {
        self.editor = editor
        self.path = path
    }

    /// 外から呼んでよいか
    public func allowed(_ name: String) -> Bool {
        guard let c = editor.commands[name], c.implemented, !RemoteServer.neverCommands.contains(name) else { return false }
        return RemoteServer.readCommands.contains(name) || editor.boolOption("remote-allow-write")
    }

    // MARK: - 開く・閉じる

    public func start() throws {
        let dir = (path as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        // ほかの nem が生きて受けていれば奪わない（先に起動した方の口が見えなくなるため）。死んだ残りだけ消す
        if RemoteServer.isListening(path) { throw EditorError("ほかの nem が \(path) で受けています") }
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw EditorError("ソケットを作れません") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { close(fd); throw EditorError("ソケットのパスが長すぎます: \(path)") }
        withUnsafeMutableBytes(of: &addr.sun_path) { p in
            for (i, b) in bytes.enumerated() { p[i] = b }
            p[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }
        guard r == 0 else { close(fd); throw EditorError("ソケットを開けません: \(path)（\(String(cString: strerror(errno)))）") }
        chmod(path, 0o600)
        listen(fd, 8)
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in self?.accept() }
        s.resume()
        acceptSource = s
    }

    public func stop() {
        acceptSource?.cancel(); acceptSource = nil
        for (c, v) in clients { v.source.cancel(); close(c) }
        clients.removeAll()
        if fd >= 0 { close(fd); fd = -1 }
        unlink(path)
    }

    private func accept() {
        let c = Darwin.accept(fd, nil, nil)
        guard c >= 0 else { return }
        let s = DispatchSource.makeReadSource(fileDescriptor: c, queue: .main)
        s.setEventHandler { [weak self] in self?.read(c) }
        clients[c] = (s, Data())
        s.resume()
    }

    private func read(_ c: Int32) {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = Darwin.read(c, &buf, buf.count)
        guard n > 0 else { clients[c]?.source.cancel(); clients[c] = nil; close(c); return }
        clients[c]?.buffer.append(contentsOf: buf[0..<n])
        while let data = clients[c]?.buffer, let nl = data.firstIndex(of: 0x0A) {
            let line = data[data.startIndex..<nl]
            clients[c]?.buffer = Data(data[(nl + 1)...])
            let send: (Data) -> Void = { d in
                var reply = d
                reply.append(0x0A)
                _ = reply.withUnsafeBytes { Darwin.write(c, $0.baseAddress, reply.count) }
            }
            handleAsync(Data(line), send: send)
        }
    }

    /// そのパスのソケットに、いま受けている相手がいるか
    public static func isListening(_ path: String) -> Bool {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return false }
        withUnsafeMutableBytes(of: &addr.sun_path) { p in
            for (i, b) in bytes.enumerated() { p[i] = b }
            p[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, len) } } == 0
    }

    // MARK: - 1 件を処理する

    /// 1 行の要求を処理して、応答（JSON）を send で返す。非同期のコマンド（grep {pattern}・sleep-for）は主ループを止めずに完了で返す（S-29）
    public func handleAsync(_ line: Data, send: @escaping (Data) -> Void) {
        func reply(_ o: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes])) ?? Data("{\"ok\":false}".utf8)
        }
        guard let req = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            send(reply(["ok": false, "error": "JSON が読めません"])); return
        }
        let id = req["id"] ?? NSNull()
        if req["method"] as? String == "tools" {
            let list = editor.commands.values.filter { allowed($0.name) }.sorted { $0.name < $1.name }.map { editor.schema($0).any }
            send(reply(["id": id, "ok": true, "result": list,
                        "write": editor.boolOption("remote-allow-write")]))
            return
        }
        guard let name = req["command"] as? String else { send(reply(["id": id, "ok": false, "error": "command が要ります"])); return }
        guard editor.commands[name] != nil else { send(reply(["id": id, "ok": false, "error": "\(name) は定義されていません"])); return }
        guard allowed(name) else {
            send(reply(["id": id, "ok": false,
                        "error": "\(name) は外からは呼べません（読むだけのコマンドに限っています。書き換えを許すなら nem で M-x set-option remote-allow-write t）"]))
            return
        }
        var args: [String: Value] = [:]
        if let a = req["args"], !(a is NSNull) {
            guard case .object(let o)? = Value(any: a) else {
                send(reply(["id": id, "ok": false, "error": "\(name): args が読めません（オブジェクトで、数は整数だけ）"]))
                return
            }
            args = o
        }
        if name == "call-command" {
            let inner = args["name"]?.stringValue ?? ""
            guard allowed(inner) else {
                send(reply(["id": id, "ok": false, "error": "\(inner) は外からは呼べません"]))
                return
            }
        }
        editor.callAsync(name, args) { [weak self] result in
            switch result {
            case .success(let v):
                self?.editor.redisplayHandler?()
                send(reply(["id": id, "ok": true, "result": v.any]))
            case .failure(let error):
                send(reply(["id": id, "ok": false, "error": (error as? EditorError)?.message ?? "\(error)"]))
            }
        }
    }

    /// 1 行の要求を処理して、1 行の応答（JSON）を返す（同期版・台本/テスト用）
    public func handle(_ line: Data) -> Data {
        func reply(_ o: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes])) ?? Data("{\"ok\":false}".utf8)
        }
        guard let req = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            return reply(["ok": false, "error": "JSON が読めません"])
        }
        let id = req["id"] ?? NSNull()
        if req["method"] as? String == "tools" {
            let list = editor.commands.values.filter { allowed($0.name) }.sorted { $0.name < $1.name }.map { editor.schema($0).any }
            return reply(["id": id, "ok": true, "result": list,
                          "write": editor.boolOption("remote-allow-write")])
        }
        guard let name = req["command"] as? String else { return reply(["id": id, "ok": false, "error": "command が要ります"]) }
        guard editor.commands[name] != nil else { return reply(["id": id, "ok": false, "error": "\(name) は定義されていません"]) }
        guard allowed(name) else {
            return reply(["id": id, "ok": false,
                          "error": "\(name) は外からは呼べません（読むだけのコマンドに限っています。書き換えを許すなら nem で M-x set-option remote-allow-write t）"])
        }
        var args: [String: Value] = [:]
        if let a = req["args"], !(a is NSNull) {
            // 読めない値（整数でない数など）を黙って捨てない
            guard case .object(let o)? = Value(any: a) else {
                return reply(["id": id, "ok": false, "error": "\(name): args が読めません（オブジェクトで、数は整数だけ）"])
            }
            args = o
        }
        // call-command で包んでも、中のコマンドに同じ許可を当てる（never のものを通さない）
        if name == "call-command" {
            let inner = args["name"]?.stringValue ?? ""
            guard allowed(inner) else {
                return reply(["id": id, "ok": false, "error": "\(inner) は外からは呼べません"])
            }
        }
        do {
            let v = try editor.call(name, args)
            editor.redisplayHandler?()
            return reply(["id": id, "ok": true, "result": v.any])
        } catch {
            return reply(["id": id, "ok": false, "error": (error as? EditorError)?.message ?? "\(error)"])
        }
    }
}

extension Editor {
    func registerRemoteOptions() {
        try? defineOption(Option("remote-allow-write", .bool, default: .bool(false),
                                 doc: "外（nem-mcp・Claude Code など）から、バッファを書き換えるコマンドも呼べるようにする（nil なら読むだけ）", group: "remote"))
        try? defineOption(Option("remote-enabled", .bool, default: .bool(true),
                                 doc: "起動時に状態の置き場の nem.sock を開いて外からのコマンドを受ける（変えたら nem を起動し直す）", group: "remote"))
    }
}
