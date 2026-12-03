import Foundation

// 外部ツールの状態画面（customize-external-tools）と依存不足時の原因案内（docs/spec/external-tools.md・S-15・S-16）

extension Editor {
    /// コマンド行の先頭の語を取り出す（環境変数代入 VAR=VAL は飛ばす。内部コマンドや変数展開は nil）
    static func firstCommandWord(of commandLine: String) -> String? {
        let builtins: Set<String> = [
            "echo", "cd", "pwd", "export", "set", "unset", "true", "false", "test", "[",
            "if", "for", "while", "case", "printf", "read", "eval", "exec", "exit", "source", "."
        ]
        let tokens = commandLine.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        for tok in tokens {
            if tok.contains("=") && !tok.hasPrefix("/") && !tok.hasPrefix(".") && !tok.hasPrefix("=") {
                continue
            }
            if tok.contains("$") || tok.contains("`") { return nil }
            let clean = tok.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if clean.isEmpty || builtins.contains(clean) { return nil }
            return clean
        }
        return nil
    }

    /// 実行ファイル名を dir → PATH の順で探す
    static func resolveExecutable(_ name: String, in dir: String) -> String? {
        let fm = FileManager.default
        if name.contains("/") {
            let p = name.hasPrefix("/") ? name : (dir as NSString).appendingPathComponent(name)
            return fm.isExecutableFile(atPath: p) ? (p as NSString).standardizingPath : nil
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
        for entry in pathEnv.split(separator: ":") {
            let full = (String(entry) as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: full) { return full }
        }
        return nil
    }

    /// 失敗したコマンド行の先頭の語が見つからないなら案内文を返す（external-tools.md §3）
    static func missingCommandHint(for commandLine: String, in dir: String, includeCustomize: Bool = true) -> String? {
        guard let word = firstCommandWord(of: commandLine) else { return nil }
        if resolveExecutable(word, in: dir) != nil { return nil }
        return includeCustomize
            ? "\(word) が見つかりません。M-x customize-external-tools"
            : "\(word) が見つかりません（PATH）"
    }

    /// URL の利用者名・合言葉とクエリを伏せる（external-tools.md §2.4）
    static func sanitizeURL(_ raw: String) -> String {
        guard var comps = URLComponents(string: raw) else { return raw }
        if comps.user != nil || comps.password != nil {
            comps.user = nil
            comps.password = nil
        }
        comps.query = nil
        comps.fragment = nil
        return comps.string ?? raw
    }

    /// *Customize External Tools* を描画する（external-tools.md §1・§2）
    func renderExternalTools(_ b: Buffer, _ s: CustomizeState, keepLine: Int? = nil) {
        let dir = s.externalToolsDir ?? workingBuffer.defaultDirectory
        var text = ""
        var ids: [UInt32] = []
        var line = 0
        s.items = [:]
        s.navigableLines = []
        s.optionLines = [:]

        func put(_ str: String, _ face: String? = nil) {
            text += str
            let id = face.map { Faces.id($0) } ?? 0
            ids += Array(repeating: id, count: str.count)
        }
        func nl() { put("\n"); line += 1 }
        func stateFace(_ st: String) -> String {
            switch st {
            case "使える": return "string"
            case "一部使えない": return "warning"
            case "使えない": return "error"
            default: return "comment"
            }
        }
        func section(_ title: String, state: String) {
            nl()
            s.navigableLines.append(line)
            put("■ \(title)  ", "keyword")
            put("[\(state)]", stateFace(state))
            nl()
        }
        func optLine(_ optName: String) {
            guard let o = options[optName] else { return }
            let v = globalOptions[optName] ?? o.defaultValue
            let shown = o.type == .string ? v.jsonString : v.description
            let st = optionState(optName)
            s.navigableLines.append(line)
            s.optionLines[line] = optName
            put("    設定 \(optName): ", "function-name")
            put("\(shown)（\(st)）")
            nl()
        }
        func detail(_ label: String, _ value: String) {
            put("    \(label): \(value)", "comment")
            nl()
        }

        put("Customize", "keyword")
        put("  外部ツールの状態  g 調べ直す・n/p 次・前・RET 設定の行の項目を開く・q 閉じる", "comment"); nl()
        put("調べた場所: \((dir as NSString).abbreviatingWithTildeInPath)（grep と compile の既定は場所で変わる）", "comment"); nl()

        // 1. grep
        let grepCmd = stringOption("grep-command") ?? Editor.defaultGrepCommand
        let grepWord = Editor.firstCommandWord(of: grepCmd) ?? "grep"
        let grepPath = Editor.resolveExecutable(grepWord, in: dir)
        section("grep", state: grepPath != nil ? "使える" : "使えない")
        detail("使うコマンド", "grep・*grep* の g・AI と外の口の grep")
        optLine("grep-command")
        optLine("shell-command-timeout")
        detail("実行ファイル", grepPath ?? "\(grepWord) が見つかりません")

        // 2. shell
        let shellEnv = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let shellOk = FileManager.default.isExecutableFile(atPath: shellEnv)
        section("shell", state: shellOk ? "使える" : "使えない")
        detail("使うコマンド", "shell-command（M-!）・shell-command-on-region（M-|）")
        optLine("shell-command-timeout")
        detail("シェル", shellOk ? shellEnv : "\(shellEnv) が見つかりません")

        // 3. terminal
        section("terminal", state: shellOk ? "使える" : "使えない")
        detail("使うコマンド", "terminal・shell・shell-command の末尾 &・terminal-*")
        detail("疑似端末（PTY）", shellOk ? "利用可能（\(shellEnv)）" : "シェルが見つかりません")

        // 4. compile
        let comp = compileDefaults()
        let compWord = Editor.firstCommandWord(of: comp.command)
        let compPath = compWord.flatMap { Editor.resolveExecutable($0, in: comp.directory) }
        let compState = (compWord == nil || compPath != nil) ? "使える" : "使えない"
        section("compile", state: compState)
        detail("使うコマンド", "compile・recompile・next-error")
        detail("既定のコマンド", comp.command)
        if let cw = compWord { detail("先頭の道具", compPath ?? "\(cw) が見つかりません") }

        // 5. js-engine
        let jsOk = evalHandler != nil
        section("js-engine", state: jsOk ? "使える" : "使えない")
        detail("使うコマンド", "init.js・同梱の JS・eval-expression・load-file・preview-buffer")
        detail("JS エンジン", jsOk ? "JavaScriptCore（稼働中・パッケージ \(packages.count) 件）" : "未接続")

        // 6. llm
        let llmLabel = assistantLabel?(nil) ?? "未設定"
        section("llm", state: assistantHandler != nil ? "使える" : "未確認")
        detail("使うコマンド", "llm・ai・llm-select-provider・llm-set-model・llm-list-models")
        optLine("ai-preset")
        optLine("ai-max-steps")
        detail("選択中", llmLabel)

        // 7. ollama
        let ollamaHost = Editor.sanitizeURL(ProcessInfo.processInfo.environment["OLLAMA_HOST"] ?? "http://localhost:11434")
        let ollamaPath = Editor.resolveExecutable("ollama", in: dir)
        section("ollama", state: ollamaPath != nil ? "使える" : "未確認")
        detail("使うコマンド", "提供元を ollama にした llm・ai")
        detail("接続先", ollamaHost)
        detail("ollama コマンド", ollamaPath ?? "PATH に見つかりません")

        // 8. llm-keys
        let env = ProcessInfo.processInfo.environment
        let keyStatus = [
            ("anthropic", env["ANTHROPIC_API_KEY"]?.isEmpty == false),
            ("openai", env["OPENAI_API_KEY"]?.isEmpty == false),
            ("gemini", env["GEMINI_API_KEY"]?.isEmpty == false || env["GOOGLE_API_KEY"]?.isEmpty == false),
            ("grok", env["XAI_API_KEY"]?.isEmpty == false)
        ]
        let anyKey = keyStatus.contains { $0.1 }
        section("llm-keys", state: anyKey ? "使える" : "未確認")
        detail("使うコマンド", "llm-set-api-key・クラウド提供元の llm・ai")
        detail("環境変数", keyStatus.map { "\($0.0)=\($0.1 ? "設定あり" : "未設定/キーチェーン参照")" }.joined(separator: "・"))

        // 9. remote
        let remoteOn = boolOption("remote-enabled")
        let mcpPath = Editor.resolveExecutable("nem-mcp", in: dir)
        section("remote", state: remoteOn ? "使える" : "一部使えない")
        detail("使うコマンド", "外部操作の口（nem-mcp・nem-agent）")
        optLine("remote-enabled")
        optLine("remote-allow-write")
        detail("nem-mcp", mcpPath ?? "PATH に見つかりません")

        b.ownsStyles = true
        b.readOnly = true
        b.setText(text)
        b.setStyles(ids, at: 0)
        b.modified = false
        let target = keepLine ?? s.navigableLines.first ?? 0
        let pos = b.lineStart(min(target, max(0, b.lineCount - 1)))
        if b === currentBuffer { point = min(pos, b.count) }
        for w in allWindows where w.buffer === b { w.goto(pos) }
    }

    func openCustomizeExternalTools() {
        let dir = workingBuffer.defaultDirectory
        let name = "*Customize External Tools*"
        let b = buffer(named: name) ?? createBuffer(name)
        let s = CustomizeState(group: nil, only: nil, isExternalTools: true, externalToolsDir: dir)
        customizeStates[ObjectIdentifier(b)] = s
        if b.majorMode != "customize-mode" { try? setMajorMode(b, "customize-mode") }
        b.revertHandler = { [weak b] e in
            guard let b, let st = e.customizeStates[ObjectIdentifier(b)] else { return }
            e.renderExternalTools(b, st, keepLine: b.line(of: b === e.currentBuffer ? e.point : b.point.position))
        }
        switchTo(b)
        renderExternalTools(b, s)
    }
}
