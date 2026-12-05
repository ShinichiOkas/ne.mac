import Foundation
import NemCore

// AI のツールコール（AD-1・AD-2: AI のツールは nem のコマンドそのもの）。
// M-x ai でやってほしいことを渡すと、LLM がコマンドを呼びながら進め、経過を *AI* に流す。
// 提供元ごとのツールコールの形（Ollama・Anthropic・OpenAI・Grok）を同じ往復の仕組みで扱う。

/// エージェントの 1 回の走り
public final class AIAgent {
    public enum Event {
        case text(String)
        case toolCall(name: String, args: [String: Value])
        case toolResult(name: String, result: String, isError: Bool)
        case done(String)
        case failed(String)
    }

    unowned let editor: Editor
    public let provider: LLMProvider
    public let model: String
    let system: String
    let tools: [Command]
    let maxSteps: Int
    /// HTTP の代わりに使う送り口（検証用。nil なら LLMClient.send）
    var transport: ((URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void)?
    public var onEvent: ((Event) -> Void)?
    public private(set) var steps = 0
    public private(set) var finished = false
    private var stopped = false
    /// 提供元の形のままの会話の履歴
    private var messages: [[String: Any]] = []

    init(editor: Editor, provider: LLMProvider, model: String, system: String, task: String, tools: [Command], maxSteps: Int) {
        self.editor = editor; self.provider = provider; self.model = model; self.system = system
        self.tools = tools; self.maxSteps = maxSteps
        switch provider {
        case .ollama, .openai, .grok:
            messages = [["role": "system", "content": system], ["role": "user", "content": task]]
        default:
            messages = [["role": "user", "content": task]]
        }
    }

    public func start() { step() }

    public func stop() {
        guard !finished else { return }
        stopped = true
        finish(.failed("止めました"))
    }

    private func finish(_ e: Event) {
        guard !finished else { return }
        finished = true
        onEvent?(e)
    }

    // MARK: - 往復

    private func step() {
        guard !stopped, !finished else { return }
        guard steps < maxSteps else { finish(.failed("手数の上限（ai-max-steps = \(maxSteps)）に達しました")); return }
        steps += 1
        let req: URLRequest
        do { req = try request() } catch { finish(.failed("\(error)")); return }
        let send = transport ?? LLMClient.send
        send(req) { [weak self] r in
            DispatchQueue.main.async {
                guard let self, !self.stopped, !self.finished else { return }
                switch r {
                case .failure(let e): self.finish(.failed("\(e)"))
                case .success(let j): self.handle(j)
                }
            }
        }
    }

    /// ツールの結果の文字列（nem-mcp と同じ: 文字列はそのまま・null は ok・一番外の真偽も true/false・ほかは JSON。2026-11-30 に直した）
    public static func resultText(_ v: Value) -> String {
        switch v {
        case .string(let s): return s
        case .null: return "ok"
        case .bool(let b): return b ? "true" : "false"
        default: return v.jsonString
        }
    }

    /// ツールの宣言（コマンドの宣言から作る）
    func toolSchemas() -> [[String: Any]] {
        tools.map { c in
            guard case .object(let o) = editor.schema(c), let name = o["name"]?.stringValue,
                  let desc = o["description"]?.stringValue, let schema = o["input_schema"]?.any as? [String: Any] else { return [:] }
            switch provider {
            case .anthropic: return ["name": name, "description": desc, "input_schema": schema]
            default: return ["type": "function", "function": ["name": name, "description": desc, "parameters": schema]]
            }
        }
    }

    func request() throws -> URLRequest {
        let key = LLMSettings.apiKey(for: provider) ?? ""
        var req: URLRequest
        var body: [String: Any]
        switch provider {
        case .ollama:
            req = URLRequest(url: URL(string: LLMSettings.ollamaHost + "/api/chat")!)
            body = ["model": model, "stream": false, "messages": messages, "tools": toolSchemas()]
        case .anthropic:
            req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            body = ["model": model, "max_tokens": 16000, "system": system, "messages": messages, "tools": toolSchemas()]
        case .openai, .grok:
            let base = provider == .openai ? "https://api.openai.com/v1" : "https://api.x.ai/v1"
            req = URLRequest(url: URL(string: base + "/chat/completions")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = ["model": model, "messages": messages, "tools": toolSchemas()]
        case .gemini, .apple:
            throw LLMError("未実装: \(provider.rawValue) のツールコール（M-x llm-select-provider で ollama・anthropic・openai・grok を選ぶ）")
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// 応答を読み、ツールを呼んで次へ。ツールの呼び出しが無ければ終わる
    private func handle(_ j: [String: Any]) {
        var calls: [(id: String, name: String, args: [String: Any])] = []
        var text = ""
        switch provider {
        case .ollama:
            let m = j["message"] as? [String: Any] ?? [:]
            text = m["content"] as? String ?? ""
            for (i, c) in ((m["tool_calls"] as? [[String: Any]]) ?? []).enumerated() {
                let f = c["function"] as? [String: Any] ?? [:]
                var args = f["arguments"] as? [String: Any] ?? [:]
                if let s = f["arguments"] as? String, let d = s.data(using: .utf8),
                   let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { args = o }
                calls.append((c["id"] as? String ?? "call_\(steps)_\(i)", f["name"] as? String ?? "", args))
            }
            messages.append(m.isEmpty ? ["role": "assistant", "content": text] : m)
        case .anthropic:
            if j["stop_reason"] as? String == "refusal" { finish(.failed("応答が拒否されました")); return }
            let blocks = j["content"] as? [[String: Any]] ?? []
            for b in blocks {
                if b["type"] as? String == "text" { text += b["text"] as? String ?? "" }
                if b["type"] as? String == "tool_use" {
                    calls.append((b["id"] as? String ?? "", b["name"] as? String ?? "", b["input"] as? [String: Any] ?? [:]))
                }
            }
            messages.append(["role": "assistant", "content": blocks])
        case .openai, .grok:
            let m = ((j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]) ?? [:]
            text = m["content"] as? String ?? ""
            for c in (m["tool_calls"] as? [[String: Any]]) ?? [] {
                let f = c["function"] as? [String: Any] ?? [:]
                let s = f["arguments"] as? String ?? "{}"
                let args = (s.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
                calls.append((c["id"] as? String ?? "", f["name"] as? String ?? "", args))
            }
            messages.append(m)
        default: break
        }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onEvent?(.text(text)) }
        if calls.isEmpty { finish(.done(text)); return }

        runCalls(calls[...], results: [])
    }

    /// ツールを順に呼ぶ。sleep-for は nem を止めずに、時間が来てから次へ（待つあいだもタイマーが動くように）
    private func runCalls(_ calls: ArraySlice<(id: String, name: String, args: [String: Any])>, results: [[String: Any]]) {
        guard !stopped, !finished else { return }
        guard let c = calls.first else {
            if provider == .anthropic { messages.append(["role": "user", "content": results]) }
            step(); return
        }
        var results = results
        var args: [String: Value] = [:]
        let parsed = Value(any: c.args)
        if case .object(let o)? = parsed { args = o }
        onEvent?(.toolCall(name: c.name, args: args))
        func record(_ out0: String, _ isError: Bool) {
            var out = out0
            if out.count > 8000 { out = String(out.prefix(8000)) + "…（\(out.count) 文字のうち 8000 文字）" }
            onEvent?(.toolResult(name: c.name, result: out, isError: isError))
            switch provider {
            case .anthropic: results.append(["type": "tool_result", "tool_use_id": c.id, "content": out, "is_error": isError])
            case .ollama: messages.append(["role": "tool", "content": out, "tool_name": c.name])
            default: messages.append(["role": "tool", "tool_call_id": c.id, "content": out])
            }
        }
        // 読めない引数（整数でない数など）を黙って {} にせず、モデルに言い直させる
        if parsed == nil {
            record("ERROR: 引数が読めません（数は整数だけ）: \(c.args)", true)
            runCalls(calls.dropFirst(), results: results); return
        }
        // 外の口と同じく never（終了・秘密・UI の合成）は AI のツールからも呼ばせない。call-command の中の名前にも当てる（2026-11-30 に直した）
        let target = c.name == "call-command" ? (args["name"]?.stringValue ?? "") : c.name
        if RemoteServer.neverCommands.contains(target) {
            record("ERROR: \(target) は AI のツールからは呼べません", true)
            runCalls(calls.dropFirst(), results: results); return
        }
        if !tools.contains(where: { $0.name == c.name }) {
            record("ERROR: \(c.name) はツールにありません（call-command で名前を指定して呼べます）", true)
            runCalls(calls.dropFirst(), results: results); return
        }
        if c.name == "sleep-for" {
            let s = Double(max(0, min(10, args["seconds"]?.intValue ?? 1)))
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
                guard let self else { return }
                record("ok", false)
                self.runCalls(calls.dropFirst(), results: results)
            }
            return
        }
        editor.callAsync(c.name, args) { [weak self] result in
            guard let self, !self.stopped, !self.finished else { return }
            switch result {
            case .success(let v):
                record(AIAgent.resultText(v), false)
            case .failure(let error):
                record("ERROR: \((error as? EditorError)?.message ?? "\(error)")", true)
            }
            self.runCalls(calls.dropFirst(), results: results)
        }
    }
}

// MARK: - コマンド（M-x ai）

extension Assistant {
    static var agent: AIAgent?

    static func installAgent(on editor: Editor) {
        try? editor.defineOption(Option("ai-max-steps", .int, default: .int(40), doc: "M-x ai が LLM と往復する回数の上限", group: "ai"))
        try? editor.defineOption(Option("ai-preset", .string, default: .string("default"),
                                        doc: "M-x ai の組（指示とツール。nem.defineAIPreset で定義。同梱は Resources/scripts/ai-presets.js）", group: "ai"))

        editor.define("ai", doc: "AI にやってほしいことを渡し、nem のコマンドをツールとして呼びながら進めてもらう（経過は *AI*。C-g か M-x ai-stop で止める）",
                      params: [Param("task", .string, "やってほしいこと"),
                               Param("provider", .string, "提供元（ollama・anthropic・openai・grok。省略で選んでいるもの）", default: .null),
                               Param("model", .string, "モデル（省略で提供元の既定）", default: .null),
                               Param("preset", .string, "組（指示とツール。省略で ai-preset）", default: .null)],
                      returns: "始めたか", recordable: false,
                      interactive: { e, _, proceed in
                          e.readString("AI task: ", history: "ai") { proceed(["task": .string($0)]) }
                      }) { e, a in
            try startAgent(e, task: a.string("task"), provider: a["provider"]?.stringValue, model: a["model"]?.stringValue,
                           preset: a["preset"]?.stringValue)
            return .bool(true)
        }
        // C-g でも止める
        // nem.generate の走っているものも全部取り消す（生成の最中でないときは何も止まらない）
        editor.keyboardQuitHandler = { [weak editor] in
            if let ag = agent, !ag.finished { ag.stop() }
            _ = editor?.generateCancel?(nil)
        }
        editor.define("ai-stop", doc: "走っている M-x ai を止める", recordable: false) { e, _ in
            guard let ag = agent, !ag.finished else { throw EditorError("走っている AI はありません") }
            ag.stop(); return .null
        }
        editor.define("ai-status", doc: "M-x ai の状態を返す", returns: "{running, steps, provider, model}", recordable: false) { _, _ in
            guard let ag = agent else { return .object(["running": .bool(false)]) }
            return .object(["running": .bool(!ag.finished), "steps": .int(ag.steps),
                            "provider": .string(ag.provider.rawValue), "model": .string(ag.model)])
        }
    }

    /// エージェントを始める（検証では transport で HTTP を差し替える）
    @discardableResult
    public static func startAgent(_ e: Editor, task: String, provider: String? = nil, model: String? = nil, preset: String? = nil,
                                  transport: ((URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> Void)? = nil) throws -> AIAgent {
        if let ag = agent, !ag.finished { throw EditorError("AI が走っています（M-x ai-stop で止める）") }
        guard !task.trimmingCharacters(in: .whitespaces).isEmpty else { throw EditorError("やってほしいことが空です") }
        let p = try provider.map { n -> LLMProvider in
            guard let x = LLMProvider(rawValue: n) else { throw EditorError("提供元が読めません: \(n)") }
            return x
        } ?? LLMSettings.provider
        if p == .apple || p == .gemini {
            throw EditorError("未実装: \(p.rawValue) のツールコール（M-x llm-select-provider で ollama・anthropic・openai・grok を選ぶ）")
        }
        if transport == nil && p.needsKey && LLMSettings.apiKey(for: p) == nil {
            throw EditorError("API キーが未設定です（M-x llm-set-api-key）")
        }
        let m = model ?? LLMSettings.model(for: p)
        if m.isEmpty { throw EditorError(LLMClient.noModelMessage(p)) }
        let ps = try e.aiPreset(preset)
        let tools = ps.tools.compactMap { e.commands[$0] }.filter { $0.implemented && !RemoteServer.neverCommands.contains($0.name) }
        let system = try ps.system(e)
        let ag = AIAgent(editor: e, provider: p, model: m, system: system, task: task, tools: tools,
                         maxSteps: e.intOption("ai-max-steps") ?? 40)
        ag.transport = transport
        let log = AILog(editor: e)
        log.begin(task: task, label: "\(p.rawValue):\(m)・組 \(ps.name)", tools: tools.count)
        ag.onEvent = { ev in
            log.add(ev)
            switch ev {
            case .done: e.notificationHandler?("nem: AI", "AI の作業が完了しました")
            case .failed(let msg): e.notificationHandler?("nem: AI", "AI が終了しました: \(msg)")
            default: break
            }
            e.redisplayHandler?()
        }
        agent = ag
        e.message("AI: \(p.rawValue):\(m) で始めました（C-g で止める）")
        ag.start()
        return ag
    }
}

/// 経過を *AI* に流す（Markdown で。読み取り専用）
final class AILog {
    unowned let editor: Editor
    let buffer: Buffer
    var calls = 0

    init(editor: Editor) {
        self.editor = editor
        buffer = editor.buffer(named: "*AI*") ?? editor.createBuffer("*AI*")
        if editor.majorModes["markdown-mode"] != nil, buffer.majorMode != "markdown-mode" { try? editor.setMajorMode(buffer, "markdown-mode") }
        buffer.readOnly = true
        if !editor.allWindows.contains(where: { $0.buffer === buffer }) { editor.showInOtherWindow(buffer) }
    }

    func append(_ s: String) {
        let follow = editor.allWindows.filter { $0.buffer === buffer && $0.point.position >= buffer.count - 1 }
        buffer.withInhibitReadOnly { buffer.insert(s, at: buffer.count) }
        buffer.modified = false
        for w in follow { w.goto(buffer.count) }
    }

    func begin(task: String, label: String, tools: Int) {
        let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
        append("\n# AI（\(label)・ツール \(tools) 個）\(df.string(from: Date()))\n\n> \(task.replacingOccurrences(of: "\n", with: "\n> "))\n\n")
    }

    func add(_ ev: AIAgent.Event) {
        switch ev {
        case .text(let t): append(t.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n")
        case .toolCall(let n, let args):
            calls += 1
            var shown = Value.object(args).jsonString
            if shown.count > 600 { shown = String(shown.prefix(600)) + "…" }
            append("### \(calls). `\(n)`\n\n```json\n\(shown)\n```\n\n")
        case .toolResult(_, let r, let isError):
            var shown = r
            if shown.count > 1200 { shown = String(shown.prefix(1200)) + "…" }
            append((isError ? "**失敗**: " : "→ ") + "\n```\n\(shown)\n```\n\n")
        case .done:
            append("---\n**完了**（ツールの呼び出し \(calls) 回）\n")
            editor.message("AI: 完了しました（*AI* に経過）")
        case .failed(let why):
            append("---\n**止まりました**: \(why)\n")
            editor.message("AI: \(why)")
        }
    }
}
