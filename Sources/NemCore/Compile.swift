import Foundation

// M-x compile（Survival Card の Compiling）。今風に、プロジェクトの種類からビルドのコマンドを決める。
// 仕組み（根を探す・裏で走らせる・エラーの行を読む）は Swift、目印とコマンドの表は JS（AD-5）。

/// プロジェクトの種類（JS の nem.defineProjectType で登録する）
public struct ProjectType {
    public let name: String
    /// 根にある目印（"Package.swift"・"*.xcodeproj" のように * を使える）
    public let markers: [String]
    /// 根を受け取ってコマンドを返す（nil ならこの種類ではない）
    public let command: (String) throws -> String?

    public init(name: String, markers: [String], command: @escaping (String) throws -> String?) {
        self.name = name; self.markers = markers; self.command = command
    }
}

/// 走っているコンパイル
final class CompilationRun {
    let process: Process
    let command: String
    let directory: String
    /// 出力を出すバッファ（*compilation*・*grep*）と、知らせに使う名前（Compilation・Grep）
    let bufferName: String
    let label: String
    let started = Date()
    var pending = Data()
    init(process: Process, command: String, directory: String, bufferName: String, label: String) {
        self.process = process; self.command = command; self.directory = directory
        self.bufferName = bufferName; self.label = label
    }
}

extension Editor {
    static let compilationBufferName = "*compilation*"

    /// 出力から場所の行を拾う正規表現。AD-5（出力の読み方は JS）により、同梱の JS が設定項目で宣言する。
    /// compile と grep は出力の形を別々に決めるので、受ける側も別の設定にする:
    /// `compilation-error-regexp`（project-types.js）と `grep-result-regexp`（grep.js）。どちらも組 1 ファイル・2 行・3 桁〈任意〉。
    /// 宣言が無い・空・読めなければ nil（場所の行は無い）
    public var errorLineRegex: NSRegularExpression? { outputLineRegex("compilation-error-regexp") }
    public var grepLineRegex: NSRegularExpression? { outputLineRegex("grep-result-regexp") }

    func outputLineRegex(_ name: String) -> NSRegularExpression? {
        guard let p = option(name).stringValue, !p.isEmpty else { return nil }
        if let c = outputLineCache[name], c.pattern == p { return c.regex }
        let re = try? NSRegularExpression(pattern: p, options: [.anchorsMatchLines])
        outputLineCache[name] = (p, re)
        return re
    }

    /// バッファの出力を読む正規表現（grep-mode とその子は grep 用、ほかは compile 用）
    func outputLineRegex(for b: Buffer) -> NSRegularExpression? {
        modeChain(b.majorMode).contains { $0.name == "grep-mode" } ? grepLineRegex : errorLineRegex
    }

    // MARK: - プロジェクト

    /// dir から上へたどり、目印のある最初のディレクトリと種類を返す
    public func findProject(from dir: String) -> (root: String, type: ProjectType)? {
        let fm = FileManager.default
        var d = (dir as NSString).standardizingPath
        while true {
            let names = (try? fm.contentsOfDirectory(atPath: d)) ?? []
            for t in projectTypes {
                let hit = t.markers.contains { m in
                    if m.contains("*") {
                        let parts = m.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                        return names.contains { $0.hasPrefix(parts[0]) && $0.hasSuffix(parts.count > 1 ? parts[1] : "") }
                    }
                    return names.contains(m)
                }
                if hit, (try? t.command(d)) != nil { return (d, t) }
            }
            if d == "/" || d.isEmpty { return nil }
            d = (d as NSString).deletingLastPathComponent
        }
    }

    public func defineProjectType(_ t: ProjectType) {
        // 同じ名前は同じ位置で置き換える（探す順を変えない）。新しい名前は最後に
        if let i = projectTypes.firstIndex(where: { $0.name == t.name }) { projectTypes[i] = t } else { projectTypes.append(t) }
    }

    /// 既定のコマンドと走らせる場所（覚えたもの → 種類の既定 → make）
    func compileDefaults() -> (command: String, directory: String) {
        let dir = workingBuffer.defaultDirectory
        guard let p = findProject(from: dir) else { return (compileCommands[dir] ?? "make", dir) }
        let cmd = compileCommands[p.root] ?? ((try? p.type.command(p.root)) ?? nil) ?? "make"
        return (cmd, p.root)
    }

    // MARK: - 走らせる

    public func compile(_ command: String, in directory: String) throws {
        if compileCommands[directory] != command {
            compileCommands[directory] = command
            writeState(.object(compileCommands.mapValues { .string($0) }), to: compileCommandsFile)
        }
        try runInCompilationBuffer(command, in: directory, bufferName: Editor.compilationBufferName,
                                   mode: "compilation-mode", label: "Compilation") { e in _ = try e.call("recompile") }
    }

    /// コマンドを裏で走らせ、出力を名前のバッファ（compilation-mode の仲間）に出す。結果の行から C-x ` で飛べる
    func runInCompilationBuffer(_ command: String, in directory: String, bufferName: String, mode: String, label: String,
                                revert: @escaping (Editor) throws -> Void) throws {
        if let r = compilations[bufferName], r.process.isRunning { r.process.terminate() }
        let b = buffer(named: bufferName) ?? createBuffer(bufferName)
        b.defaultDirectory = directory
        b.revertHandler = revert   // g で同じものをもう一度
        if majorModes[mode] != nil, b.majorMode != mode { try? setMajorMode(b, mode) }
        b.readOnly = true
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        b.setText("-*- \(mode.replacingOccurrences(of: "-mode", with: "")); directory: \((directory as NSString).abbreviatingWithTildeInPath) -*-\n\(label) started at \(df.string(from: Date()))\n\n\(command)\n")
        b.modified = false
        compilationErrorLine = nil
        errorBufferName = bufferName
        if !layout.windows.contains(where: { $0.buffer === b }) { showInOtherWindow(b) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-l", "-c", command]
        p.currentDirectoryURL = URL(fileURLWithPath: directory)
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "dumb"; env["NO_COLOR"] = "1"; env["CLICOLOR"] = "0"
        env.removeValue(forKey: "NEM_SNAPSHOT"); env.removeValue(forKey: "NEM_SCRIPT")
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        let run = CompilationRun(process: p, command: command, directory: directory, bufferName: bufferName, label: label)
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            DispatchQueue.main.async { self?.compilationOutput(run, d) }
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = (try? pipe.fileHandleForReading.readToEnd()) ?? nil
                self?.compilationOutput(run, rest ?? Data())
                self?.compilationFinished(run, proc.terminationStatus, proc.terminationReason == .uncaughtSignal)
            }
        }
        do { try p.run() } catch { throw EditorError("シェルを起動できません: \(error.localizedDescription)") }
        compilations[bufferName] = run
        message("\(label == "Compilation" ? "Compiling" : label): \(command)")
    }

    /// 出力を *compilation* の末尾に足す（行が揃った分だけ。色の制御文字は除く）
    func compilationOutput(_ run: CompilationRun, _ d: Data) {
        guard compilations[run.bufferName] === run, let b = buffer(named: run.bufferName) else { return }
        run.pending.append(d)
        let flushAll = d.isEmpty
        guard let cut = flushAll ? run.pending.indices.last.map({ $0 + 1 }) : run.pending.lastIndex(of: 0x0A).map({ $0 + 1 }) else { return }
        let chunk = run.pending.prefix(upTo: cut)
        run.pending.removeSubrange(..<cut)
        // shell-command と同じ読み方（UTF-8 → CP932。2026-11-29 に揃えた）。区切りは改行なので、CP932 の 2 バイト文字は割れない
        let s = FileCoding.decodeOutput(Data(chunk))
            .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        let follow = allWindows.filter { $0.buffer === b && $0.point.position == b.count }
        b.withInhibitReadOnly { b.insert(s, at: b.count) }
        b.modified = false
        for w in follow { w.goto(b.count) }
        redisplayHandler?()
    }

    func compilationFinished(_ run: CompilationRun, _ status: Int32, _ killed: Bool) {
        guard compilations[run.bufferName] === run, let b = buffer(named: run.bufferName) else { return }
        let secs = String(format: "%.1f", Date().timeIntervalSince(run.started))
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let how = killed ? "interrupt" : status == 0 ? "finished" : "exited abnormally with code \(status)"
        let errs = compilationErrors(in: b).count
        compilations[run.bufferName] = nil
        if run.label == "Grep" {
            // grep は 1 件も無いと終了コード 1（ただし先頭のコマンドが無ければ失敗扱い・external-tools.md §3）
            let missingHint = (!killed && status != 0 && errs == 0) ? Editor.missingCommandHint(for: run.command, in: b.defaultDirectory) : nil
            let isFailure = !killed && (status > 1 || (status != 0 && missingHint != nil))
            let how = killed ? "interrupted" : errs > 0 ? "finished with \(errs) match\(errs == 1 ? "" : "es") found" : !isFailure ? "finished with no matches found" : "exited abnormally with code \(status)"
            b.withInhibitReadOnly {
                b.insert("\nGrep \(how) at \(df.string(from: Date()))\n", at: b.count)
                if let hint = missingHint { b.insert(hint + "\n", at: b.count) }
            }
            b.modified = false
            let baseMsg = errs > 0 ? "Grep: \(errs) 件（C-x ` で次へ）" : "Grep: 見つかりません"
            message(missingHint.map { "\(baseMsg)\n\($0)" } ?? baseMsg)
            if !killed { notificationHandler?("nem: Grep", baseMsg) }
            redisplayHandler?(); return
        }
        let compHint = (!killed && status != 0) ? Editor.missingCommandHint(for: run.command, in: b.defaultDirectory) : nil
        b.withInhibitReadOnly {
            b.insert("\nCompilation \(how) at \(df.string(from: Date())), duration \(secs) s\n", at: b.count)
            if let hint = compHint { b.insert(hint + "\n", at: b.count) }
        }
        b.modified = false
        let baseComp = "Compilation \(killed ? "interrupted" : status == 0 ? "finished" : "exited abnormally")\(errs > 0 ? "（エラー・警告 \(errs) 件。C-x ` で次へ）" : "")"
        message(compHint.map { "\(baseComp)\n\($0)" } ?? baseComp)
        if !killed { notificationHandler?("nem: Compilation", baseComp) }
        redisplayHandler?()
    }

    // MARK: - エラーの行

    struct CompileError { let line: Int; let file: String; let row: Int; let col: Int }

    /// *compilation* の line 行目がエラーの行なら、その場所（ファイルがあるものだけ）
    func compilationError(in b: Buffer, line: Int) -> CompileError? {
        let t = b.lineText(line)
        let ns = t as NSString
        guard let re = outputLineRegex(for: b), let m = re.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        // 利用者の正規表現は組の数が足りない・組が当たらないことがある（無い組を読むと例外で落ちる）
        guard re.numberOfCaptureGroups >= 2, m.range(at: 1).location != NSNotFound, m.range(at: 2).location != NSNotFound else { return nil }
        let f = ns.substring(with: m.range(at: 1))
        let path = f.hasPrefix("/") ? f : (b.defaultDirectory as NSString).appendingPathComponent(f)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        let row = Int(ns.substring(with: m.range(at: 2))) ?? 1
        let col = re.numberOfCaptureGroups >= 3 && m.range(at: 3).location != NSNotFound ? (Int(ns.substring(with: m.range(at: 3))) ?? 1) : 1
        return CompileError(line: line, file: (path as NSString).standardizingPath, row: row, col: col)
    }

    func compilationErrors(in b: Buffer) -> [CompileError] {
        (0..<b.lineCount).compactMap { compilationError(in: b, line: $0) }
    }

    /// エラーの場所を開く（ソースは compilation の窓とは別の窓に）
    func visitError(_ err: CompileError, _ b: Buffer) throws {
        compilationErrorLine = err.line
        for w in layout.windows where w.buffer === b {
            w.goto(b.lineStart(err.line))
            w.recenterRequested = false
        }
        let src = try findFile(err.file)
        // ソースを出す窓: いまの窓が *compilation* なら別の窓（無ければ分ける）
        if selectedWindow.buffer === b {
            if let other = layout.windows.first(where: { $0.buffer !== b }) {
                selectedWindow = other
            } else {
                splitWindow(sideBySide: false)
                selectedWindow = layout.windows.last { $0 !== selectedWindow } ?? selectedWindow
            }
        }
        switchTo(src)
        let l = max(0, err.row - 1)
        point = min(src.lineEnd(l), src.lineStart(l) + max(0, err.col - 1))
        message(b.lineText(err.line))
    }

    /// 次（前）のエラーへ（C-x `・M-g n・M-g p）
    func nextError(_ d: Int) throws {
        guard let b = buffer(named: errorBufferName) else { throw EditorError("No compilation or grep buffer") }
        var l = compilationErrorLine ?? (d > 0 ? -1 : b.lineCount)
        while true {
            l += d
            guard l >= 0 && l < b.lineCount else { throw EditorError(d > 0 ? "Moved past last error" : "Moved back before first error") }
            if let err = compilationError(in: b, line: l) { try visitError(err, b); return }
        }
    }

    // MARK: - コマンド

    func registerCompileCommands() {
        let mode = MajorMode(name: "compilation-mode", lighter: "Compilation", doc: "M-x compile の出力。RET・C-c C-c でエラーの場所へ、g で再実行、C-c C-k で止める",
                             parent: "special-mode")
        // 色付けの規則は同梱の project-types.js が nem.setModeSyntax で宣言する（AD-5）
        var syn = SyntaxRules(); syn.numbers = false
        mode.syntax = syn
        try? defineMajorMode(mode)

        define("compile", doc: "プロジェクトのビルドのコマンドを裏で走らせ、出力を *compilation* に出す（既定はプロジェクトの種類から決める）",
               params: [Param("command", .string, "コマンド（省略でプロジェクトの既定）", default: .null),
                        Param("directory", .string, "走らせる場所（省略でプロジェクトの根）", default: .null)],
               returns: "{command, directory}",
               interactive: { e, _, proceed in
                   let d = e.compileDefaults()
                   e.readString("Compile command: ", initial: d.command, history: "compile") { s in
                       proceed(["command": .string(s), "directory": .string(d.directory)])
                   }
               }) { e, a in
            let d = e.compileDefaults()
            let cmd = a["command"]?.stringValue ?? d.command
            let dir = a["directory"]?.stringValue.map { e.expandPath($0) } ?? d.directory
            try e.compile(cmd, in: dir)
            return .object(["command": .string(cmd), "directory": .string(dir)])
        }
        define("recompile", doc: "最後のコンパイルをもう一度（*compilation* で g）") { e, _ in
            if e.currentBuffer.name == Editor.grepBufferName, let rev = e.currentBuffer.revertHandler {
                try rev(e); return .null
            }
            guard let b = e.buffer(named: Editor.compilationBufferName), let cmd = e.compileCommands[b.defaultDirectory] else {
                throw EditorError("まだ M-x compile を走らせていません")
            }
            try e.compile(cmd, in: b.defaultDirectory); return .null
        }
        define("kill-compilation", doc: "走っているコンパイルを止める（C-c C-k）") { e, _ in
            let name = e.compilations[e.currentBuffer.name] != nil ? e.currentBuffer.name : Editor.compilationBufferName
            guard let r = e.compilations[name], r.process.isRunning else { throw EditorError("No compilation is running") }
            r.process.terminate(); return .null
        }
        define("next-error", doc: "次のエラーの場所へ（C-x `・M-g n）", params: [Param.count]) { e, a in
            for _ in 0..<max(1, abs(a.count)) { try e.nextError(a.count < 0 ? -1 : 1) }
            return .null
        }
        define("previous-error", doc: "前のエラーの場所へ（M-g p）", params: [Param.count]) { e, a in
            for _ in 0..<max(1, a.count) { try e.nextError(-1) }
            return .null
        }
        define("compile-goto-error", doc: "*compilation* でポイントの行のエラーの場所へ（RET・C-c C-c）") { e, _ in
            let b = e.currentBuffer
            guard e.modeChain(b.majorMode).contains(where: { $0.name == "compilation-mode" }) else { throw EditorError("*compilation*・*grep* の中で使います") }
            e.errorBufferName = b.name
            guard let err = e.compilationError(in: b, line: b.line(of: e.point)) else { throw EditorError("No error here") }
            try e.visitError(err, b); return .null
        }
        define("compilation-next-error", doc: "*compilation* の中で次のエラーの行へ移る（n）") { e, _ in
            let b = e.currentBuffer
            var l = b.line(of: e.point) + 1
            while l < b.lineCount && e.compilationError(in: b, line: l) == nil { l += 1 }
            guard l < b.lineCount else { throw EditorError("No more errors") }
            e.point = b.lineStart(l); return .null
        }
        define("compilation-previous-error", doc: "*compilation* の中で前のエラーの行へ移る（p）") { e, _ in
            let b = e.currentBuffer
            var l = b.line(of: e.point) - 1
            while l >= 0 && e.compilationError(in: b, line: l) == nil { l -= 1 }
            guard l >= 0 else { throw EditorError("No previous error") }
            e.point = b.lineStart(l); return .null
        }
        define("project-info", doc: "今のディレクトリのプロジェクト（根・種類・既定のコマンド）を返す",
               returns: "{root, type, command} か null", recordable: false) { e, _ in
            guard let p = e.findProject(from: e.workingBuffer.defaultDirectory) else { return .null }
            return .object(["root": .string(p.root), "type": .string(p.type.name),
                            "command": ((try? p.type.command(p.root)) ?? nil).map { .string($0) } ?? .null])
        }
    }
}
