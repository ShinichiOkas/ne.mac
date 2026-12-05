import Foundation
import NemCore

// nem.generate（js-api §3.11）: JS から LLM を 1 回呼ぶ。ツールは実行しない（往復のループは JS が書く）。
//   検査の 1〜5（鍵の順・型・messages の形）は JS の包み（NemScript の generate の口）。ここは 6 以降（設定・提供元・上限・鍵・送信）と、
//   取り消し・記録（*Generate*）・応答の持ち帰り。通信・鍵・提供元ごとの形はコア（AD-5）。JS は鍵を読めないまま使える。
//   nem.win の src/features/ai/GenerateCommands.cpp・GenerateFormat.cpp と同じ規則・同じ文言（docs/spec/js-api.md §3.11）。

/// 提供元ごとの要求の本体と応答の読み取り（統一の messages ⇔ 提供元の形）
public enum GenerateFormat {
    static func list(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }
    static func str(_ o: [String: Any], _ k: String) -> String { o[k] as? String ?? "" }
    static func argsObject(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
    static func text(_ role: String, _ content: String) -> [String: Any] { ["role": role, "content": content] }

    /// 要求の本体（提案 §2.2 の対応表・§4 の例）
    public static func body(_ p: LLMProvider, model: String, system: String, messages: [[String: Any]],
                            tools: [[String: Any]], maxTokens: Int?) -> [String: Any] {
        var body: [String: Any] = [:]
        switch p {
        case .ollama:
            var out: [[String: Any]] = []
            if !system.isEmpty { out.append(text("system", system)) }
            for m in messages {
                let role = str(m, "role")
                let calls = list(m["toolCalls"])
                if role == "tool" {
                    out.append(["role": "tool", "content": str(m, "content"), "tool_name": str(m, "name")])
                } else if role == "assistant" && !calls.isEmpty {
                    // id は送らない（ollama の応答に id は無い）
                    out.append(["role": "assistant", "content": str(m, "content"),
                                "tool_calls": calls.map { ["function": ["name": str($0, "name"), "arguments": argsObject($0["arguments"])]] }])
                } else {
                    out.append(text(role, str(m, "content")))
                }
            }
            body = ["model": model, "stream": false, "messages": out]
            if !tools.isEmpty { body["tools"] = tools }
            if let n = maxTokens { body["options"] = ["num_predict": n] }
        case .openai, .grok:
            var out: [[String: Any]] = []
            if !system.isEmpty { out.append(text("system", system)) }
            for m in messages {
                let role = str(m, "role")
                let calls = list(m["toolCalls"])
                if role == "tool" {
                    out.append(["role": "tool", "tool_call_id": str(m, "toolCallId"), "content": str(m, "content")])
                } else if role == "assistant" && !calls.isEmpty {
                    // arguments は JSON の文字列
                    out.append(["role": "assistant", "content": str(m, "content"),
                                "tool_calls": calls.map { c -> [String: Any] in
                                    ["id": str(c, "id"), "type": "function",
                                     "function": ["name": str(c, "name"), "arguments": jsonText(argsObject(c["arguments"]))]]
                                }])
                } else {
                    out.append(text(role, str(m, "content")))
                }
            }
            body = ["model": model, "messages": out]
            if !tools.isEmpty { body["tools"] = tools }
            if let n = maxTokens { body[p == .openai ? "max_completion_tokens" : "max_tokens"] = n }
        case .anthropic:
            var out: [[String: Any]] = []
            var i = 0
            while i < messages.count {
                let m = messages[i]
                let role = str(m, "role")
                let calls = list(m["toolCalls"])
                if role == "tool" {
                    // 連続する tool は 1 つの user 発言（tool_result のブロックの列）にまとめる
                    var blocks: [[String: Any]] = []
                    while i < messages.count && str(messages[i], "role") == "tool" {
                        let t = messages[i]
                        blocks.append(["type": "tool_result", "tool_use_id": str(t, "toolCallId"), "content": str(t, "content"),
                                       "is_error": (t["isError"] as? Bool) ?? false])
                        i += 1
                    }
                    out.append(["role": "user", "content": blocks])
                    continue
                } else if role == "assistant" && !calls.isEmpty {
                    var blocks: [[String: Any]] = []
                    if !str(m, "content").isEmpty { blocks.append(["type": "text", "text": str(m, "content")]) }
                    for c in calls {
                        blocks.append(["type": "tool_use", "id": str(c, "id"), "name": str(c, "name"), "input": argsObject(c["arguments"])])
                    }
                    out.append(["role": "assistant", "content": blocks])
                } else {
                    out.append(text(role, str(m, "content")))
                }
                i += 1
            }
            body = ["model": model, "max_tokens": maxTokens ?? 16000, "messages": out]
            if !system.isEmpty { body["system"] = system }
            if !tools.isEmpty { body["tools"] = tools }
        case .gemini:   // 文章だけ（ai.md §8: ツールは未決）
            body["contents"] = messages.map { m -> [String: Any] in
                ["role": str(m, "role") == "assistant" ? "model" : "user", "parts": [["text": str(m, "content")]]]
            }
            if !system.isEmpty { body["systemInstruction"] = ["parts": [["text": system]]] }
            if let n = maxTokens { body["generationConfig"] = ["maxOutputTokens": n] }
        case .apple:
            break
        }
        return body
    }

    /// 提供元の HTTP の要求（鍵はヘッダだけ。本体に入れない）
    public static func request(_ p: LLMProvider, model: String, key: String, body: [String: Any]) throws -> URLRequest {
        var req: URLRequest
        switch p {
        case .ollama:
            req = URLRequest(url: URL(string: LLMSettings.ollamaHost + "/api/chat")!)
        case .anthropic:
            req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")   // anthropic-beta・fallbacks は付けない（ai.md §5.2 と同じ）
        case .openai, .grok:
            let base = p == .openai ? "https://api.openai.com/v1" : "https://api.x.ai/v1"
            req = URLRequest(url: URL(string: base + "/chat/completions")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .gemini:
            let m = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent")!)
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .apple:
            throw LLMError("apple は HTTP を使わない")
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    static func intOf(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.intValue
    }

    /// 応答を {text, toolCalls, stopReason, provider, model, usage?} にする（JSON の文字列。鍵の順は nem.win と同じ）。
    /// serial は ollama の id（call_<serial>_<i>）の番号
    public static func parse(_ p: LLMProvider, _ j: [String: Any], model: String, serial: Int) -> Result<String, LLMError> {
        var text = ""
        var calls: [(id: String, name: String, args: [String: Any])] = []
        var reason = ""
        var inTok: Int?, outTok: Int?
        func parseArgs(_ a: Any?) -> [String: Any] {   // 文字列なら JSON として読む（読めなければ {}）
            if let o = a as? [String: Any] { return o }
            if let s = a as? String, let d = (s.isEmpty ? "{}" : s).data(using: .utf8),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { return o }
            return [:]
        }
        switch p {
        case .ollama:
            if let m = j["message"] as? [String: Any] {
                text = str(m, "content")
                for (i, c) in list(m["tool_calls"]).enumerated() {
                    let f = c["function"] as? [String: Any]
                    // ollama の応答に id は無い。本体が作る（call_<通し番号>_<番号>）
                    calls.append(("call_\(serial)_\(i)", f.map { str($0, "name") } ?? "", parseArgs(f?["arguments"])))
                }
            }
            reason = str(j, "done_reason")
            inTok = intOf(j["prompt_eval_count"]); outTok = intOf(j["eval_count"])
        case .anthropic:
            reason = str(j, "stop_reason")
            if reason == "refusal" {
                let why = (j["stop_details"] as? [String: Any]).map { str($0, "explanation") } ?? ""
                return .failure(LLMError("応答が拒否されました \(why)"))
            }
            for b in list(j["content"]) {
                switch str(b, "type") {
                case "text": text += str(b, "text")
                case "tool_use": calls.append((str(b, "id"), str(b, "name"), parseArgs(b["input"])))
                default: break
                }
            }
            if let u = j["usage"] as? [String: Any] { inTok = intOf(u["input_tokens"]); outTok = intOf(u["output_tokens"]) }
        case .openai, .grok:
            if let c0 = list(j["choices"]).first {
                reason = str(c0, "finish_reason")
                if let m = c0["message"] as? [String: Any] {
                    text = str(m, "content")
                    for c in list(m["tool_calls"]) {
                        let f = c["function"] as? [String: Any]
                        calls.append((str(c, "id"), f.map { str($0, "name") } ?? "", parseArgs(f?["arguments"])))
                    }
                }
            }
            if let u = j["usage"] as? [String: Any] { inTok = intOf(u["prompt_tokens"]); outTok = intOf(u["completion_tokens"]) }
        case .gemini:
            if let c0 = list(j["candidates"]).first {
                reason = str(c0, "finishReason")
                if let ct = c0["content"] as? [String: Any] { for x in list(ct["parts"]) { text += str(x, "text") } }
            }
            if let u = j["usageMetadata"] as? [String: Any] { inTok = intOf(u["promptTokenCount"]); outTok = intOf(u["candidatesTokenCount"]) }
        case .apple:
            text = str(j, "text")
        }
        if text.isEmpty && calls.isEmpty { return .failure(LLMError("応答に本文がありません")) }

        // toolCalls が 1 つでもあれば tool_use（提供元の欄より先）。なければ提供元の印を 3 つに寄せる
        let stop: String
        if !calls.isEmpty { stop = "tool_use" } else {
            switch p {
            case .ollama: stop = reason == "length" ? "max_tokens" : "end"
            case .anthropic:
                stop = reason == "max_tokens" ? "max_tokens" : (reason == "end_turn" || reason == "stop_sequence" || reason.isEmpty) ? "end" : "other"
            case .openai, .grok: stop = reason == "length" ? "max_tokens" : (reason == "stop" || reason.isEmpty) ? "end" : "other"
            case .gemini: stop = reason == "MAX_TOKENS" ? "max_tokens" : (reason == "STOP" || reason.isEmpty) ? "end" : "other"
            case .apple: stop = "end"
            }
        }
        let callsText = "[" + calls.map { c in
            "{\"id\":\(jsonText(c.id)),\"name\":\(jsonText(c.name)),\"arguments\":\(jsonText(c.args))}"
        }.joined(separator: ",") + "]"
        var out = "{\"text\":\(jsonText(text)),\"toolCalls\":\(callsText),\"stopReason\":\(jsonText(stop)),"
        out += "\"provider\":\(jsonText(p.rawValue)),\"model\":\(jsonText(model))"
        if inTok != nil || outTok != nil { out += ",\"usage\":{\"inputTokens\":\(inTok ?? 0),\"outputTokens\":\(outTok ?? 0)}" }
        return .success(out + "}")
    }

    /// 値の JSON の文字列（文字列・数・オブジェクト。小数はそのまま）
    public static func jsonText(_ v: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }
}

/// 走っている nem.generate の表・取り消し・記録。エディタに 1 つ（Assistant.install が作る）
public final class Generate {
    /// 同時に走らせる数（エディタ全体。M-x ai とは別。提案 §2.6 の推奨）
    public static let maxConcurrent = 4
    /// HTTP の代わりに使う送り口（検証用: 台本の偽の提供元）。戻り値は取り消しの関数
    public static var transport: ((URLRequest, @escaping (Result<[String: Any], Error>) -> Void) -> (() -> Void))?

    final class Job {
        let id: Int
        let provider: LLMProvider
        var model: String
        var label: String
        let tag: String?
        let done: (Bool, String) -> Void
        let system: String
        let messages: [[String: Any]]
        let tools: [[String: Any]]
        let maxTokens: Int?
        var active = true
        var cancelHTTP: (() -> Void)?
        init(id: Int, provider: LLMProvider, model: String, label: String, tag: String?, done: @escaping (Bool, String) -> Void,
             system: String, messages: [[String: Any]], tools: [[String: Any]], maxTokens: Int?) {
            self.id = id; self.provider = provider; self.model = model; self.label = label; self.tag = tag; self.done = done
            self.system = system; self.messages = messages; self.tools = tools; self.maxTokens = maxTokens
        }
    }

    unowned let editor: Editor
    private var active: [Int: Job] = [:]
    private var nextId = 0
    private var serial = 0   // 応答の通し番号（ollama の id call_<n>_<i> の n）

    init(editor: Editor) { self.editor = editor }

    static func label(_ p: LLMProvider, _ model: String) -> String {
        if p == .apple { return "Siri" }
        return model.isEmpty ? p.rawValue : "\(p.rawValue):\(model)"
    }

    // MARK: 検査の 6〜10 と送信（11）

    /// 検査に当たれば EditorError を投げる（JS の包みが Promise の棄却にする）。通れば送り、完了は main で done(ok, JSON の文字列)
    public func start(_ requestJSON: String, _ done: @escaping (Bool, String) -> Void) throws {
        guard let d = requestJSON.data(using: .utf8), let req = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            throw EditorError("generate: 引数はオブジェクトで渡す")
        }
        // 6. 設定
        if editor.options["js-generate"] != nil && !editor.boolOption("js-generate") {
            throw EditorError("generate: 設定 js-generate が nil です（M-x set-option js-generate t）")
        }
        // 7. 提供元
        var p = LLMSettings.provider
        if let name = req["provider"] as? String, !name.isEmpty {
            guard let pp = LLMProvider(rawValue: name) else { throw EditorError("\(name): 知らない提供元") }
            p = pp
        }
        let messages = GenerateFormat.list(req["messages"])
        let toolNames = req["tools"] as? [Any] ?? []
        var toolsInvolved = !toolNames.isEmpty
        for m in messages {
            if GenerateFormat.str(m, "role") == "tool" { toolsInvolved = true }
            if !GenerateFormat.list(m["toolCalls"]).isEmpty { toolsInvolved = true }
        }
        // 8. 提供元の制限（gemini・apple）
        if (p == .gemini || p == .apple) && toolsInvolved {
            throw EditorError("未実装: \(p.rawValue) のツールコール（M-x llm-select-provider で ollama・anthropic・openai・grok を選ぶ）")
        }
        if p == .apple && (messages.count != 1 || GenerateFormat.str(messages[0], "role") != "user") {
            throw EditorError("Siri: apple は 1 回きりの文章の生成だけです（messages は user の発言 1 つ）")
        }
        var model = req["model"] as? String ?? ""
        if model.isEmpty { model = LLMSettings.model(for: p) }
        let label = Generate.label(p, model)
        // 9. 同時の上限（待たせず棄却する）
        if active.count >= Generate.maxConcurrent {
            throw EditorError("\(label): 同時に走らせられる生成は \(Generate.maxConcurrent) 件までです")
        }
        // 10. 鍵 → モデル
        if p.needsKey && LLMSettings.apiKey(for: p) == nil {
            throw EditorError("\(label): API キーが未設定です（M-x llm-set-api-key、または環境変数 \(p.envKeys.joined(separator: "/"))）")
        }
        if model.isEmpty && p != .ollama {
            throw EditorError("\(label): \(LLMClient.noModelMessage(p))")
        }
        nextId += 1
        let job = Job(id: nextId, provider: p, model: model, label: label, tag: req["tag"] as? String, done: done,
                      system: req["system"] as? String ?? "", messages: messages,
                      tools: toolDefinitions(p, toolNames), maxTokens: GenerateFormat.intOf(req["maxTokens"]))
        active[job.id] = job

        // 11. 送る（呼び出しの中で。ollama でモデルが空のときだけ /api/tags を先に問い合わせる）
        if p == .ollama && model.isEmpty {
            var r = URLRequest(url: URL(string: LLMSettings.ollamaHost + "/api/tags")!)
            r.httpMethod = "GET"
            job.cancelHTTP = sendHTTP(r) { [weak self] res in self?.onModels(job, res) }
            return
        }
        send(job)
    }

    // MARK: 取り消し

    /// tag の付いた（nil なら全部の）走っている生成を取り消し、件数を返す。棄却は後で（main の列で）届く
    @discardableResult
    public func cancel(_ tag: String?) -> Int {
        let hit = active.values.filter { $0.active && (tag == nil || $0.tag == tag) }.sorted { $0.id < $1.id }
        for j in hit {
            j.active = false
            active[j.id] = nil
            j.cancelHTTP?()   // 止めたあとの完了は捨てる（job.active が偽）
            DispatchQueue.main.async { [weak self] in self?.finish(j, "取り消されました", cancelled: true) }
        }
        return hit.count
    }

    // MARK: 中

    /// tools（コマンド名）: 登録簿にあって実装済みで never でないものだけ。無い名前は黙って落とす（ai.md §5.1 手順 8）
    func toolDefinitions(_ p: LLMProvider, _ names: [Any]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var seen = Set<String>()
        for case let n as String in names {
            guard !seen.contains(n), !RemoteServer.neverCommands.contains(n), let c = editor.commands[n], c.implemented else { continue }
            seen.insert(n)
            guard case .object(let o) = editor.schema(c), let desc = o["description"]?.stringValue,
                  let schema = o["input_schema"]?.any as? [String: Any] else { continue }
            switch p {
            case .anthropic: out.append(["name": n, "description": desc, "input_schema": schema])
            default: out.append(["type": "function", "function": ["name": n, "description": desc, "parameters": schema]])
            }
        }
        return out
    }

    /// HTTP を送る（検証では transport）。完了は main。戻り値は取り消し
    func sendHTTP(_ req: URLRequest, _ done: @escaping (Result<[String: Any], Error>) -> Void) -> () -> Void {
        let main: (Result<[String: Any], Error>) -> Void = { r in DispatchQueue.main.async { done(r) } }
        if let t = Generate.transport { return t(req, main) }
        let task = LLMClient.session.dataTask(with: req) { data, resp, err in
            if let err { main(.failure(LLMError("通信できません: \(err.localizedDescription)"))); return }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            guard (200..<300).contains(status), let obj else {
                main(.failure(LLMError("HTTP \(status): \(LLMClient.errorMessage(obj, data))"))); return
            }
            main(.success(obj))
        }
        task.resume()
        return { task.cancel() }
    }

    func onModels(_ job: Job, _ r: Result<[String: Any], Error>) {
        guard job.active else { return }
        switch r {
        case .failure(let e): finish(job, "\(job.label): \(e)", cancelled: false)
        case .success(let j):
            let items = (j["models"] as? [[String: Any]]) ?? []
            guard let first = items.compactMap({ ($0["name"] ?? $0["model"]) as? String }).first else {
                finish(job, "\(job.label): Ollama にモデルがありません（ollama pull で入れる）", cancelled: false); return
            }
            job.model = first
            job.label = Generate.label(job.provider, first)
            send(job)
        }
    }

    func send(_ job: Job) {
        guard job.active else { return }
        let chars = job.system.unicodeScalars.count + job.messages.reduce(0) { $0 + GenerateFormat.str($1, "content").unicodeScalars.count }
        // 送るたびに必ず見せる（呼び出しの中で）
        editor.message("generate: \(job.label) に送信（\(chars) 文字）")
        var line = "\(Generate.now()) \(job.label) 送信 \(chars) 文字"
        if let t = job.tag { line += " [tag=\(t)]" }
        if job.provider == .ollama, let h = URL(string: LLMSettings.ollamaHost)?.host,
           !["localhost", "127.0.0.1", "::1", "[::1]"].contains(h) {
            line += " 宛先=\(h)"   // 外へ出る ollama だけ接続先のホスト名を添える
        }
        appendLog(line + "\n")
        if job.provider == .apple {
            let prompt = GenerateFormat.str(job.messages[0], "content")
            Assistant.respond(prompt, instructions: job.system) { [weak self] r in
                DispatchQueue.main.async { self?.onResponse(job, r.map { ["text": $0] }) }   // 使えないときも後で届ける
            }
            return
        }
        let key = job.provider.needsKey ? (LLMSettings.apiKey(for: job.provider) ?? "") : ""
        let body = GenerateFormat.body(job.provider, model: job.model, system: job.system, messages: job.messages,
                                       tools: job.tools, maxTokens: job.maxTokens)
        do {
            let req = try GenerateFormat.request(job.provider, model: job.model, key: key, body: body)
            job.cancelHTTP = sendHTTP(req) { [weak self] r in self?.onResponse(job, r) }
        } catch {
            finish(job, "\(job.label): \(error)", cancelled: false)
        }
    }

    func onResponse(_ job: Job, _ r: Result<[String: Any], Error>) {
        guard job.active else { return }   // 取り消し済み（棄却は取り消しの側が作った）
        switch r {
        case .failure(let e):
            let why = (e as? Assistant.Unavailable)?.description ?? "\(e)"
            finish(job, "\(job.label): \(why)", cancelled: false)
        case .success(let j):
            serial += 1
            switch GenerateFormat.parse(job.provider, j, model: job.model, serial: serial) {
            case .failure(let e): finish(job, "\(job.label): \(e)", cancelled: false)
            case .success(let text):
                job.active = false
                active[job.id] = nil
                var usage = "in=- out=-"
                if let d = text.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                   let u = o["usage"] as? [String: Any] {
                    usage = "in=\(GenerateFormat.intOf(u["inputTokens"]) ?? 0) out=\(GenerateFormat.intOf(u["outputTokens"]) ?? 0)"
                }
                appendLog("\(Generate.now()) \(job.label) 完了 \(usage)\n")
                deliver(job, true, text)
            }
        }
    }

    /// 失敗・取り消しの終わり（記録と棄却）
    func finish(_ job: Job, _ message: String, cancelled: Bool) {
        if job.active { job.active = false; active[job.id] = nil }
        appendLog("\(Generate.now()) \(job.label)" + (cancelled ? " 取り消し" : " 失敗: \(message)") + "\n")
        var payload = "{\"message\":\(GenerateFormat.jsonText(cancelled ? "\(job.label): \(message)" : message))"
        if cancelled { payload += ",\"cancelled\":true" }
        deliver(job, false, payload + "}")
    }

    func deliver(_ job: Job, _ ok: Bool, _ payload: String) {
        job.done(ok, payload)
        editor.redisplayHandler?()
    }

    static func now() -> String {
        let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
        return df.string(from: Date())
    }

    /// *Generate*（送信の記録。読み取り専用）
    func appendLog(_ s: String) {
        let b: Buffer
        if let x = editor.buffer(named: "*Generate*") { b = x } else {
            b = editor.createBuffer("*Generate*")
            b.readOnly = true
        }
        let follow = editor.allWindows.filter { $0.buffer === b && $0.point.position >= b.count }
        b.withInhibitReadOnly { b.insert(s, at: b.count) }
        b.modified = false
        for w in follow { w.goto(b.count) }
    }
}

extension Assistant {
    /// nem.generate の口をエディタに入れる（install から呼ぶ）
    static func installGenerate(on editor: Editor) {
        let g = Generate(editor: editor)
        editor.generateStart = { json, done in try g.start(json, done) }
        editor.generateCancel = { tag in g.cancel(tag) }
    }
}

/// 偽の提供元（検証用。台本と selftest が Generate.transport に差し込む。外へは何も送らない）。
/// nem.win の tests/generate/fake/fake_provider.py と同じ規則: 返事は {"/<ホスト><パス>": [返事, …]}。
/// 返事 = {"body": {…提供元の形…}, "status": 200, "delay": 秒, "hold": true}。hold は返さない（取り消し・上限の確かめ用）。
/// パスごとに順に 1 つずつ使い、尽きたら 500。/api/tags は返事に無ければ fake-model 1 つを返す。
public final class FakeLLM {
    public struct Request { public let path: String; public let method: String; public let headers: [String]; public let body: [String: Any]? }
    public var replies: [String: [[String: Any]]]
    public private(set) var requests: [Request] = []

    public init(replies: [String: [[String: Any]]]) { self.replies = replies }

    public func transport(_ req: URLRequest, _ done: @escaping (Result<[String: Any], Error>) -> Void) -> () -> Void {
        let url = req.url!
        let path = "/" + (url.host ?? "") + url.path
        let body = req.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        requests.append(Request(path: path, method: req.httpMethod ?? "GET",
                                headers: (req.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() }.sorted(), body: body))
        var r: [String: Any]?
        if var q = replies[path], !q.isEmpty { r = q.removeFirst(); replies[path] = q }
        guard let r else {
            if req.httpMethod == "GET" { done(.success(["models": [["name": "fake-model"]]])) }
            else { done(.failure(LLMError("HTTP 500: 台本の返事がありません"))) }
            return {}
        }
        if r["hold"] as? Bool == true { return {} }
        let status = r["status"] as? Int ?? 200
        let obj = r["body"] as? [String: Any] ?? [:]
        let result: Result<[String: Any], Error> = (200..<300).contains(status) ? .success(obj)
            : .failure(LLMError("HTTP \(status): \(LLMClient.errorMessage(obj, nil))"))
        var cancelled = false
        let delay = (r["delay"] as? Double) ?? (r["delay"] as? Int).map(Double.init) ?? 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if !cancelled { done(result) } }
        return { cancelled = true }
    }
}
