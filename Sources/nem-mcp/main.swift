import Foundation

// nem-mcp: 起動中の nem を MCP のツールとして見せる（AD-3）。標準入出力の JSON-RPC（1 行 1 メッセージ）。
// nem が開いている ~/.nem/nem.sock（NEM_SOCKET で変えられる）につなぎ、nem が許しているコマンドをそのままツールにする。
// 既定は読むだけ。書き換えも許すなら nem で M-x set-option remote-allow-write t。

let socketPath = ProcessInfo.processInfo.environment["NEM_SOCKET"]
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nem/nem.sock").path

struct NEError: Error { let message: String }

/// nem に 1 件送って 1 件受ける
func askNE(_ req: [String: Any]) throws -> [String: Any] {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw NEError(message: "ソケットを作れません") }
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(socketPath.utf8)
    withUnsafeMutableBytes(of: &addr.sun_path) { p in
        for (i, b) in bytes.enumerated() where i < p.count - 1 { p[i] = b }
        p[min(bytes.count, p.count - 1)] = 0
    }
    let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard r == 0 else { throw NEError(message: "nem が起動していないか、外からの口が閉じています（\(socketPath)）") }
    var tv = timeval(tv_sec: 60, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var out = try JSONSerialization.data(withJSONObject: req)
    out.append(0x0A)
    _ = out.withUnsafeBytes { write(fd, $0.baseAddress, out.count) }
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 65536)
    while !data.contains(0x0A) {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        data.append(contentsOf: buf[0..<n])
    }
    guard let nl = data.firstIndex(of: 0x0A), let o = try JSONSerialization.jsonObject(with: data[..<nl]) as? [String: Any] else {
        throw NEError(message: "nem から応答がありません")
    }
    return o
}

/// MCP のツール名に使えない文字（[A-Za-z0-9_-] 以外）を読み替える（c++-mode → cplusplus-mode）。呼ばれたら元に戻す
var toolNames: [String: String] = [:]   // MCP での名前 → nem のコマンド名
func mcpName(_ n: String) -> String {
    var out = ""
    for ch in n {
        if ch == "+" { out += "plus" }
        else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") { out.append(ch) }
        else { out += "_" }
    }
    return String(out.prefix(64))
}

func send(_ o: [String: Any]) {
    guard var d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) else { return }
    d.append(0x0A)
    FileHandle.standardOutput.write(d)
}

func text(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if v == nil || v is NSNull { return "ok" }
    // 真偽は数（1/0）ではなく true/false（NSNumber の真偽を JSON の断片として書く）
    if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
    if JSONSerialization.isValidJSONObject(v!), let d = try? JSONSerialization.data(withJSONObject: v!, options: [.sortedKeys, .withoutEscapingSlashes]) {
        return String(decoding: d, as: UTF8.self)
    }
    return "\(v!)"
}

let instructions = """
These tools are the commands of "nem", an Emacs-like editor the user has open on macOS. \
They act on the user's live editor state (buffers, windows). Read large buffers partially with \
buffer-lines {start, count, buffer} and search-lines {regexp, buffer}; buffer-list shows open buffers. \
Write commands appear only when the user allowed them (M-x set-option remote-allow-write t in nem).
"""

while let line = readLine(strippingNewline: true) {
    guard let d = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
    let method = msg["method"] as? String ?? ""
    guard let id = msg["id"] else { continue }   // 通知には答えない
    let params = msg["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        send(["jsonrpc": "2.0", "id": id, "result": [
            "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "nem", "version": "0.1.0"],
            "instructions": instructions,
        ]])
    case "ping":
        send(["jsonrpc": "2.0", "id": id, "result": [:]])
    case "tools/list":
        do {
            let r = try askNE(["id": 1, "method": "tools"])
            toolNames = [:]
            let tools = (r["result"] as? [[String: Any]] ?? []).map { t -> [String: Any] in
                let n = t["name"] as? String ?? ""
                let m = mcpName(n)
                toolNames[m] = n
                return ["name": m, "description": t["description"] ?? "", "inputSchema": t["input_schema"] ?? ["type": "object"]]
            }
            send(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
        } catch let e as NEError {
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": e.message]])
        } catch {
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": "\(error)"]])
        }
    case "tools/call":
        let name = toolNames[params["name"] as? String ?? ""] ?? (params["name"] as? String ?? "")
        let args = params["arguments"] as? [String: Any] ?? [:]
        do {
            let r = try askNE(["id": 1, "command": name, "args": args])
            let ok = r["ok"] as? Bool ?? false
            send(["jsonrpc": "2.0", "id": id, "result": [
                "content": [["type": "text", "text": ok ? text(r["result"]) : (r["error"] as? String ?? "失敗しました")]],
                "isError": !ok,
            ]])
        } catch let e as NEError {
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": e.message]], "isError": true]])
        } catch {
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": "\(error)"]], "isError": true]])
        }
    default:
        send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
    }
}
