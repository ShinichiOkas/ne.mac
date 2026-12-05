import Foundation

// M-x grep（人にも Coding agent にも）。走らせて結果を *grep* に出し、C-x ` / RET で結果の場所へ飛ぶ（compile の仕組みを使う）。
// どのコマンドを走らせるかは grep-command（既定は macOS にある grep）。ripgrep などを使うかは環境次第なので JS（Resources/scripts/grep.js）が決める。
// S-29: pattern を渡す呼び出しも非同期の子プロセスで走らせ、走っている間も打鍵・タイマー・描画・再入を止めず、C-g で取り消せる。

/// 実行中の非同期 grep（pattern 付き・S-29）
final class AsyncGrepRun {
    let process: Process
    let pipe: Pipe
    let command: String
    let dir: String
    let limit: Int
    let timeoutSeconds: Int
    let rerun: (Editor) throws -> Void
    let completion: (Result<Value, Error>) -> Void

    private let lock = NSLock()
    private var outputData = Data()
    var timer: Timer?
    var finished = false
    var timedOut = false
    var cancelled = false

    init(process: Process, pipe: Pipe, command: String, dir: String, limit: Int, timeoutSeconds: Int,
         rerun: @escaping (Editor) throws -> Void, completion: @escaping (Result<Value, Error>) -> Void) {
        self.process = process
        self.pipe = pipe
        self.command = command
        self.dir = dir
        self.limit = limit
        self.timeoutSeconds = timeoutSeconds
        self.rerun = rerun
        self.completion = completion
    }

    func appendOutput(_ d: Data) {
        guard !d.isEmpty else { return }
        lock.lock()
        outputData.append(d)
        lock.unlock()
    }

    func snapshotOutput() -> Data {
        lock.lock()
        let copy = outputData
        lock.unlock()
        return copy
    }

    func abortOnDeinit() {
        timer?.invalidate()
        timer = nil
        if process.isRunning { process.terminate() }
    }
}

extension Editor {
    static let grepBufferName = "*grep*"
    static let defaultGrepCommand = "grep -rnHI --exclude-dir=.git -e"

    /// シェルに渡せるように引用する
    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// 待機中の pattern 付き grep をすべて取り消す（C-g・keyboard-quit から呼ぶ。S-29）
    func cancelPendingAsyncGreps() {
        let runs = activeAsyncGreps
        guard !runs.isEmpty else { return }
        for r in runs {
            guard !r.finished else { continue }
            r.cancelled = true
            if r.process.isRunning { r.process.terminate() }
            finalizeAsyncGrep(r, status: -1)
        }
    }

    /// pattern 付き grep を非同期の子プロセスで開始する（S-29）
    func startAsyncGrep(args a: Args, completion: @escaping (Result<Value, Error>) -> Void) {
        let dir = a["directory"]?.stringValue.map { expandPath($0) } ?? workingBuffer.defaultDirectory
        let base = stringOption("grep-command") ?? Editor.defaultGrepCommand
        let command: String
        if let c = a["command"]?.stringValue { command = c }
        else if let p = a["pattern"]?.stringValue { command = base + " " + Editor.shellQuote(p) + " ." }
        else { completion(.failure(EditorError("pattern か command が要ります"))); return }

        let limit = max(1, a["limit"]?.intValue ?? 200)
        let timeout = shellTimeout
        let secs = Int(timeout)
        let rerun: (Editor) throws -> Void = { e in
            try e.runInCompilationBuffer(command, in: dir, bufferName: Editor.grepBufferName, mode: "grep-mode", label: "Grep") { e in
                _ = try e.call("grep", ["command": .string(command), "directory": .string(dir)])
            }
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-l", "-c", command]
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "dumb"
        env["LANG"] = env["LANG"] ?? "ja_JP.UTF-8"
        env.removeValue(forKey: "NEM_SNAPSHOT"); env.removeValue(forKey: "NEM_SCRIPT")
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice

        let run = AsyncGrepRun(process: p, pipe: pipe, command: command, dir: dir, limit: limit,
                               timeoutSeconds: secs, rerun: rerun, completion: completion)
        let group = DispatchGroup()
        var exitStatus: Int32 = 0
        group.enter()
        p.terminationHandler = { proc in
            exitStatus = proc.terminationStatus
            group.leave()
        }
        do {
            try p.run()
        } catch {
            group.leave()
            completion(.failure(EditorError("シェルを起動できません: \(error.localizedDescription)")))
            return
        }
        // パイプ出力を EOF まで専用タスクで読み切り、プロセス終了と両方の完了後に main で確定する（取りこぼし・競合を防止）
        group.enter()
        let reader = pipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            while true {
                let d = reader.availableData
                if d.isEmpty { break }
                run.appendOutput(d)
            }
            group.leave()
        }
        group.notify(queue: .main) { [weak self] in
            guard let self, !run.finished else { return }
            self.finalizeAsyncGrep(run, status: exitStatus)
        }
        let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
            guard let self, !run.finished else { return }
            run.timedOut = true
            if run.process.isRunning { run.process.terminate() }
            // terminate で即座に終わらない場合に備えて 2 秒後に強制確定
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, !run.finished else { return }
                self.finalizeAsyncGrep(run, status: -1)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        run.timer = timer
        activeAsyncGreps.append(run)
    }

    private func finalizeAsyncGrep(_ run: AsyncGrepRun, status: Int32) {
        guard !run.finished else { return }
        run.finished = true
        run.timer?.invalidate()
        run.timer = nil
        activeAsyncGreps.removeAll { $0 === run }

        // *grep* で走っている command だけの grep があれば止めて置き換える（features.md §3）
        if let existing = compilations[Editor.grepBufferName] {
            if existing.process.isRunning { existing.process.terminate() }
            compilations[Editor.grepBufferName] = nil
        }

        let output = FileCoding.decodeOutput(run.snapshotOutput())
        let b = buffer(named: Editor.grepBufferName) ?? createBuffer(Editor.grepBufferName)
        if b.majorMode != "grep-mode" { try? setMajorMode(b, "grep-mode") }
        b.defaultDirectory = run.dir
        b.revertHandler = run.rerun
        b.readOnly = true
        let head = "-*- grep; directory: \((run.dir as NSString).abbreviatingWithTildeInPath) -*-\n\n\(run.command)\n"
        // BSD grep が出す先頭の "./" を省いて OS 間でパス表記を揃える
        let cleanedOutput = output.components(separatedBy: "\n").map { line in
            line.hasPrefix("./") ? String(line.dropFirst(2)) : line
        }.joined(separator: "\n")
        b.setText(head + cleanedOutput + (cleanedOutput.hasSuffix("\n") || cleanedOutput.isEmpty ? "" : "\n"))
        let headLines = head.filter { $0 == "\n" }.count
        let hits = compilationErrors(in: b).filter { $0.line >= headLines }.map { b.lineText($0.line) }
        let secs = run.timeoutSeconds

        if run.cancelled {
            b.withInhibitReadOnly {
                b.insert("\nGrep interrupted\n", at: b.count)
            }
            b.modified = false
            errorBufferName = Editor.grepBufferName
            compilationErrorLine = nil
            redisplayHandler?()
            run.completion(.failure(EditorError("grep: 取り消されました")))
            return
        }

        let missingHint = (status != 0 && hits.isEmpty) ? Editor.missingCommandHint(for: run.command, in: run.dir) : nil
        let isFailure = !run.timedOut && (status > 1 || (status != 0 && missingHint != nil))
        let how = run.timedOut ? "interrupted (timed out after \(secs) s)" :
            hits.isEmpty ? (!isFailure ? "finished with no matches found" : "exited abnormally with code \(status)")
                         : "finished with \(hits.count) match\(hits.count == 1 ? "" : "es") found"
        b.withInhibitReadOnly {
            b.insert("\nGrep \(how)\n", at: b.count)
            if let hint = missingHint { b.insert(hint + "\n", at: b.count) }
        }
        b.modified = false
        errorBufferName = Editor.grepBufferName
        compilationErrorLine = nil
        redisplayHandler?()

        let cut = run.timedOut ? "\n（時間切れ: \(secs) 秒で止めました。途中までの結果。shell-command-timeout で延ばせます）" : ""
        if run.timedOut {
            message("Grep timed out（\(secs) 秒で止めました）")
        } else if isFailure {
            let prefix = missingHint.map { $0 + "\n" } ?? ""
            run.completion(.failure(EditorError("\(prefix)grep が失敗しました（終了コード \(status)）: \(output.prefix(300))")))
            return
        }
        if hits.isEmpty {
            run.completion(.success(.string("（見つかりません）" + cut)))
        } else {
            let res = hits.prefix(run.limit).joined(separator: "\n")
                + (hits.count > run.limit ? "\n…ほか \(hits.count - run.limit) 件" : "")
                + "\n（\(hits.count) 件）" + cut
            run.completion(.success(.string(res)))
        }
    }

    func registerGrep() {
        try? defineOption(Option("grep-command", .string, default: .string(Editor.defaultGrepCommand),
                                 doc: "M-x grep が走らせるコマンド（後ろに探す語と場所が付く。ripgrep なら rg -n --no-heading --color=never -e）",
                                 group: "grep"))
        let mode = MajorMode(name: "grep-mode", lighter: "Grep", doc: "M-x grep の結果。RET・C-c C-c で場所へ、n / p で次・前の結果、g でもう一度",
                             parent: "compilation-mode")
        // 色付けの規則は同梱の grep.js が nem.setModeSyntax で宣言する（AD-5）
        var syn = SyntaxRules(); syn.numbers = false
        mode.syntax = syn
        try? defineMajorMode(mode)

        define("grep", doc: "ファイルの中を探して結果を *grep* に出す（C-x ` で次の結果へ）。pattern を渡すと待って結果の行（ファイル:行:本文）を返す（AI・MCP 向け）",
               params: [Param("pattern", .string, "探す語（grep-command の書き方。既定の grep なら基本正規表現）", default: .null),
                        Param("directory", .string, "探す場所（省略でいまのディレクトリ）", default: .null),
                        Param("command", .string, "走らせるコマンドの全体（省略で grep-command ＋ pattern ＋ .）", default: .null),
                        Param("limit", .int, "返す行の数の上限（pattern を渡したとき）", default: .int(200))],
               returns: "pattern を渡したとき: 結果の行と件数",
               interactive: { e, _, proceed in
                   let base = (e.stringOption("grep-command") ?? Editor.defaultGrepCommand) + " "
                   e.readString("Run grep (like this): ", initial: base, history: "grep") { s in
                       proceed(["command": .string(s.hasSuffix(" .") || s.contains(" -- ") ? s : s + " .")])
                   }
               }) { e, a in
            let dir = a["directory"]?.stringValue.map { e.expandPath($0) } ?? e.workingBuffer.defaultDirectory
            let base = e.stringOption("grep-command") ?? Editor.defaultGrepCommand
            let command: String
            if let c = a["command"]?.stringValue { command = c }
            else if let p = a["pattern"]?.stringValue { command = base + " " + Editor.shellQuote(p) + " ." }
            else { throw EditorError("pattern か command が要ります") }
            let rerun: (Editor) throws -> Void = { e in
                try e.runInCompilationBuffer(command, in: dir, bufferName: Editor.grepBufferName, mode: "grep-mode", label: "Grep") { e in
                    _ = try e.call("grep", ["command": .string(command), "directory": .string(dir)])
                }
            }
            // 対話（M-x grep）・command だけ: 裏で走らせて *grep* に流す
            guard a["pattern"] != nil else { try rerun(e); return .null }
            // 同期呼び出し（JS の nem.call・call-command 等）: 非同期の子プロセスを走らせ、主ループを回しながら待つ（S-29）
            var done: Result<Value, Error>?
            e.startAsyncGrep(args: a) { res in done = res }
            e.waitingForSyncGrep += 1
            defer { e.waitingForSyncGrep -= 1 }
            while done == nil {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
            return try done!.get()
        }
    }
}
