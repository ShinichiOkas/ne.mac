import Foundation

// シェルのコマンド（Survival Card の Shells: M-!・M-|・C-u M-|）

public struct ShellResult {
    public let status: Int32
    public let output: String
    public let timedOut: Bool
}

extension Editor {
    /// $SHELL -l -c command を directory（省略でいまのバッファのディレクトリ）で走らせ、標準出力と標準エラーをまとめて返す（終わるまで待つ）
    public func runShell(_ command: String, input: String? = nil, timeout: TimeInterval = 30, directory: String? = nil) throws -> ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-l", "-c", command]
        p.currentDirectoryURL = URL(fileURLWithPath: directory ?? workingBuffer.defaultDirectory)
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "dumb"
        env["LANG"] = env["LANG"] ?? "ja_JP.UTF-8"
        env.removeValue(forKey: "NEM_SNAPSHOT"); env.removeValue(forKey: "NEM_SCRIPT")
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        let inPipe = Pipe()
        p.standardInput = input == nil ? FileHandle.nullDevice : inPipe
        do { try p.run() } catch { throw EditorError("シェルを起動できません: \(error.localizedDescription)") }

        // 出力は別の糸で読み切る（大きな出力でパイプが詰まらないように）
        var data = Data()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if let input {
            let h = inPipe.fileHandleForWriting
            DispatchQueue.global().async {
                try? h.write(contentsOf: Data(input.utf8))
                try? h.close()
            }
        }
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            _ = done.wait(timeout: .now() + 2)
        }
        p.waitUntilExit()
        let text = FileCoding.decodeOutput(data)
        return ShellResult(status: p.terminationStatus, output: text, timedOut: timedOut)
    }

    /// 出力を見せる（1 行ならエコー領域、それより長ければ *Shell Command Output*）
    func showShellOutput(_ r: ShellResult) {
        var text = r.output
        if text.hasSuffix("\n") { text.removeLast() }
        let failed = r.status != 0 ? "(Shell command failed with code \(r.status))" : ""
        if r.timedOut { message("Shell command timed out（\(Int(shellTimeout)) 秒で止めました）"); }
        if text.isEmpty {
            if !r.timedOut { message(failed.isEmpty ? "(Shell command succeeded with no output)" : failed + " and no output") }
            return
        }
        if !text.contains("\n") && text.count < 200 {
            if !r.timedOut { message(text + (failed.isEmpty ? "" : "  " + failed)) }
            return
        }
        let b = buffer(named: "*Shell Command Output*") ?? createBuffer("*Shell Command Output*")
        if b.majorMode != "special-mode" { try? setMajorMode(b, "special-mode") }
        b.setText(text + "\n")
        b.modified = false
        b.defaultDirectory = workingBuffer.defaultDirectory
        showInOtherWindow(b)
        if !r.timedOut { message(failed.isEmpty ? "" : failed) }
    }

    var shellTimeout: TimeInterval { TimeInterval(max(1, intOption("shell-command-timeout") ?? 30)) }

    func registerShellCommands() {
        try? defineOption(Option("shell-command-timeout", .int, default: .int(30),
                                 doc: "M-! と M-| がコマンドの終わりを待つ秒数（過ぎたら止める）", group: "shell"))
        let cmd = Param("command", .string, "シェルのコマンド（末尾が & なら端末のバッファで裏で走らせる）")
        func askCmd(_ prompt: @escaping (Editor) -> String, _ extra: @escaping (Int?) -> [String: Value]) -> Interactive {
            { e, prefix, proceed in
                e.readString(prompt(e), history: "shell-command") { s in
                    var a = extra(prefix); a["command"] = .string(s); proceed(a)
                }
            }
        }
        define("shell-command", doc: "シェルのコマンドを走らせて出力を見せる（M-!。insert が真ならポイントに入れる・C-u M-!）",
               params: [cmd, Param("insert", .bool, "出力をポイントに入れる", default: .bool(false))],
               returns: "{status, output, timedOut}（& のときは端末のバッファ名）",
               interactive: askCmd({ e in "Shell command: " }, { $0 != nil ? ["insert": .bool(true)] : [:] })) { e, a in
            var c = a.string("command").trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { throw EditorError("コマンドが空です") }
            if c.hasSuffix("&") {
                c = String(c.dropLast()).trimmingCharacters(in: .whitespaces)
                let b = try e.openTerminal(commandLine: c, name: "*Async Shell Command*")
                return .string(b.name)
            }
            let r = try e.runShell(c, timeout: e.shellTimeout)
            if a["insert"]?.boolValue ?? false {
                let p = e.point
                e.currentBuffer.insert(r.output, at: p)
                e.currentBuffer.mark = e.currentBuffer.makeMarker(p + r.output.count)
                e.point = p
                if r.status != 0 { e.message("(Shell command failed with code \(r.status))") }
            } else {
                e.showShellOutput(r)
            }
            return .object(["status": .int(Int(r.status)), "output": .string(r.output), "timedOut": .bool(r.timedOut)])
        }
        define("shell-command-on-region", doc: "領域を標準入力にしてシェルのコマンドを走らせる（M-|。replace が真なら領域を出力で置き換える・C-u M-|）",
               params: [cmd, Param("replace", .bool, "領域を出力で置き換える", default: .bool(false))],
               returns: "{status, output, timedOut}",
               interactive: askCmd({ _ in "Shell command on region: " }, { $0 != nil ? ["replace": .bool(true)] : [:] })) { e, a in
            guard let r0 = e.regionRange() else { throw EditorError("The mark is not set now, so there is no region") }
            let c = a.string("command").trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { throw EditorError("コマンドが空です") }
            let b = e.currentBuffer
            let r = try e.runShell(c, input: b.text(r0), timeout: e.shellTimeout)
            if a["replace"]?.boolValue ?? false {
                if b.readOnly { throw EditorError("Buffer is read-only: \(b.name)") }
                b.delete(r0)
                b.insert(r.output, at: r0.lowerBound)
                b.mark = b.makeMarker(r0.lowerBound)
                e.point = r0.lowerBound + r.output.count
                b.markActive = false
                if r.status != 0 { e.message("(Shell command failed with code \(r.status))") }
            } else {
                e.showShellOutput(r)
            }
            return .object(["status": .int(Int(r.status)), "output": .string(r.output), "timedOut": .bool(r.timedOut)])
        }
        globalMap.bind("M-!", "shell-command")
        globalMap.bind("M-|", "shell-command-on-region")
    }
}
