import Foundation
import Security
import NemCore

/// LLM の提供元。すべてネイティブ（URLSession で HTTP を直接呼ぶ。外部 SDK は使わない）。
public enum LLMProvider: String, CaseIterable {
    case apple, ollama, anthropic, openai, gemini, grok

    /// 別名を含めて提供元の名前を解く（"local-os" → .apple。S-14）
    public static func parse(_ name: String) -> LLMProvider? {
        let lower = name.trimmingCharacters(in: .whitespaces).lowercased()
        if lower == "local-os" { return .apple }
        return LLMProvider(rawValue: lower)
    }

    /// 既定のモデル。AD-5（モデルの使い分けは JS）により、同梱の ai-presets.js が設定項目 `llm-default-models`
    /// （提供元 → モデル）で宣言する。宣言が無い・載っていなければ空（ollama は最初のモデル）。`M-x llm-set-model` で変えられる。
    public var defaultModel: String { LLMSettings.defaultModelLookup?(rawValue) ?? "" }

    /// API キーの環境変数（キーチェーンに無いときに使う）
    public var envKeys: [String] {
        switch self {
        case .anthropic: return ["ANTHROPIC_API_KEY"]
        case .openai: return ["OPENAI_API_KEY"]
        case .gemini: return ["GEMINI_API_KEY", "GOOGLE_API_KEY"]
        case .grok: return ["XAI_API_KEY"]
        case .apple, .ollama: return []
        }
    }

    public var needsKey: Bool { !envKeys.isEmpty }
}

public struct LLMError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

/// 設定（~/.nem/llm.json。既存 UserDefaults から引き継ぐ・S-02）と API キー（キーチェーン）
public enum LLMSettings {
    /// 設定の置き場（後方互換・初回引き継ぎ用）
    public static var defaults = UserDefaults.standard
    /// JSON 保存先（アプリが ~/.nem/llm.json を与える。nil かつ memoryOnly == false なら defaults を使う）
    public static var storageFileURL: URL?
    /// テスト隔離用: true のときはメモリ上の辞書だけを使い、ファイルも UserDefaults も触らない
    public static var memoryOnly = false
    private static var memoryStore: [String: String] = [:]

    public static func resetMemoryStore() { memoryStore = [:] }

    private static func readStore() -> [String: String] {
        if memoryOnly { return memoryStore }
        guard let url = storageFileURL else {
            var out: [String: String] = [:]
            if let p = defaults.string(forKey: "llm.provider") { out["llm.provider"] = p }
            if let h = defaults.string(forKey: "llm.ollama.host") { out["llm.ollama.host"] = h }
            for p in LLMProvider.allCases {
                if let m = defaults.string(forKey: "llm.model.\(p.rawValue)") { out["llm.model.\(p.rawValue)"] = m }
            }
            return out
        }
        if let d = try? Data(contentsOf: url),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
            return j
        }
        // 初回移行: llm.json がまだ無ければ UserDefaults から引き継ぐ
        var migrated: [String: String] = [:]
        if let p = defaults.string(forKey: "llm.provider") { migrated["llm.provider"] = p }
        if let h = defaults.string(forKey: "llm.ollama.host") { migrated["llm.ollama.host"] = h }
        for p in LLMProvider.allCases {
            if let m = defaults.string(forKey: "llm.model.\(p.rawValue)") { migrated["llm.model.\(p.rawValue)"] = m }
        }
        if !migrated.isEmpty { writeStore(migrated) }
        return migrated
    }

    private static func writeStore(_ dict: [String: String]) {
        if memoryOnly { memoryStore = dict; return }
        guard let url = storageFileURL else {
            for k in ["llm.provider", "llm.ollama.host"] + LLMProvider.allCases.map({ "llm.model.\($0.rawValue)" }) {
                if let v = dict[k] { defaults.set(v, forKey: k) } else { defaults.removeObject(forKey: k) }
            }
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// 鍵を引く口の差し替え（検証用。与えるとキーチェーンも環境変数も見ない）
    public static var keyOverride: ((LLMProvider) -> String?)?
    /// 提供元の名前 → 既定のモデル（Assistant.install がエディタの設定項目 llm-default-models から引く口を入れる）
    public static var defaultModelLookup: ((String) -> String?)?
    static let keychainService = "app.nem.mac.llm"

    public static var provider: LLMProvider {
        get { readStore()["llm.provider"].flatMap(LLMProvider.parse) ?? .apple }
        set {
            var d = readStore()
            d["llm.provider"] = newValue.rawValue
            writeStore(d)
        }
    }

    public static func model(for p: LLMProvider) -> String {
        readStore()["llm.model.\(p.rawValue)"] ?? p.defaultModel
    }

    public static func setModel(_ m: String, for p: LLMProvider) {
        var d = readStore()
        if m.isEmpty { d.removeValue(forKey: "llm.model.\(p.rawValue)") }
        else { d["llm.model.\(p.rawValue)"] = m }
        writeStore(d)
    }

    public static var ollamaHost: String {
        readStore()["llm.ollama.host"] ?? ProcessInfo.processInfo.environment["OLLAMA_HOST"].map {
            $0.hasPrefix("http") ? $0 : "http://\($0)"
        } ?? "http://localhost:11434"
    }

    // MARK: キーチェーン

    /// 名前を ne から nem に変える前のキーチェーンのサービス名（見つけたら新しい名前へ写す）
    static let oldKeychainService = "app.ne.mac.llm"

    public static func apiKey(for p: LLMProvider) -> String? {
        if let o = keyOverride { return o(p) }
        if let k = keychainRead(keychainService, p) { return k }
        if let k = keychainRead(oldKeychainService, p) { setAPIKey(k, for: p); return k }
        let env = ProcessInfo.processInfo.environment
        return p.envKeys.lazy.compactMap { env[$0] }.first { !$0.isEmpty }
    }

    static func keychainRead(_ service: String, _ p: LLMProvider) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: p.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
           let d = out as? Data, let k = String(data: d, encoding: .utf8), !k.isEmpty {
            return k
        }
        return nil
    }

    @discardableResult
    public static func setAPIKey(_ key: String, for p: LLMProvider) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: p.rawValue,
        ]
        SecItemDelete(base as CFDictionary)
        if key.isEmpty { return true }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "nem LLM API key (\(p.rawValue))"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// 各社の API を呼ぶ
public enum LLMClient {
    public static var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 600
        return URLSession(configuration: c)
    }()

    /// 1 回の問い合わせ（system と user）。完了は main スレッドで呼ぶ。
    static func noModelMessage(_ p: LLMProvider) -> String {
        "モデルが決まっていません: \(p.rawValue)（M-x llm-set-model、または設定項目 llm-default-models）"
    }

    public static func complete(provider p: LLMProvider, model: String? = nil, system: String, prompt: String,
                                _ done: @escaping (Result<String, Error>) -> Void) {
        let finish: (Result<String, Error>) -> Void = { r in DispatchQueue.main.async { done(r) } }
        if p == .apple {
            Assistant.respond(prompt, instructions: system, done)
            return
        }
        let model = model ?? LLMSettings.model(for: p)
        if p.needsKey && LLMSettings.apiKey(for: p) == nil {
            finish(.failure(LLMError("API キーが未設定です（M-x llm-set-api-key、または環境変数 \(p.envKeys.joined(separator: "/"))）")))
            return
        }
        if p != .ollama && model.isEmpty {   // 空のモデル名で HTTP を送らない
            finish(.failure(LLMError(noModelMessage(p))))
            return
        }
        if p == .ollama && model.isEmpty {
            listModels(.ollama) { r in
                switch r {
                case .success(let ms) where !ms.isEmpty:
                    complete(provider: p, model: ms[0], system: system, prompt: prompt, done)
                case .success: finish(.failure(LLMError("Ollama にモデルがありません（ollama pull で入れる）")))
                case .failure(let e): finish(.failure(e))
                }
            }
            return
        }
        do {
            let req = try request(p, model: model, system: system, prompt: prompt)
            send(req) { r in finish(r.flatMap { json in Result { try parse(p, json) } }) }
        } catch {
            finish(.failure(error))
        }
    }

    static func request(_ p: LLMProvider, model: String, system: String, prompt: String) throws -> URLRequest {
        let key = LLMSettings.apiKey(for: p) ?? ""
        var body: [String: Any]
        var req: URLRequest
        switch p {
        case .anthropic:
            req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            // 拒否（stop_reason: refusal）時はサーバ側で別のモデルへ回す
            req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body = [
                "model": model,
                "max_tokens": 16000,
                "system": system,
                "messages": [["role": "user", "content": prompt]],
                "fallbacks": "default",
            ]
        case .openai, .grok:
            let base = p == .openai ? "https://api.openai.com/v1" : "https://api.x.ai/v1"
            req = URLRequest(url: URL(string: base + "/chat/completions")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = [
                "model": model,
                "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]],
            ]
        case .gemini:
            let m = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent")!)
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            body = [
                "systemInstruction": ["parts": [["text": system]]],
                "contents": [["role": "user", "parts": [["text": prompt]]]],
            ]
        case .ollama:
            req = URLRequest(url: URL(string: LLMSettings.ollamaHost + "/api/chat")!)
            body = [
                "model": model,
                "stream": false,
                "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]],
            ]
        case .apple:
            throw LLMError("apple は HTTP を使わない")
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    static func send(_ req: URLRequest, _ done: @escaping (Result<[String: Any], Error>) -> Void) {
        if let t = Generate.transport {
            _ = t(req, done)
            return
        }
        session.dataTask(with: req) { data, resp, err in
            if let err {
                let isOllama = req.url?.absoluteString.hasPrefix(LLMSettings.ollamaHost) == true
                let extra = isOllama ? "\nollama（\(LLMSettings.ollamaHost)）が動いているか確かめてください" : ""
                done(.failure(LLMError("通信できません: \(err.localizedDescription)\(extra)")))
                return
            }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            guard (200..<300).contains(status), let obj else {
                done(.failure(LLMError("HTTP \(status): \(errorMessage(obj, data))")))
                return
            }
            done(.success(obj))
        }.resume()
    }

    static func errorMessage(_ obj: [String: Any]?, _ data: Data?) -> String {
        if let e = obj?["error"] as? [String: Any], let m = e["message"] as? String { return m }
        if let m = obj?["error"] as? String { return m }
        return data.flatMap { String(data: $0.prefix(300), encoding: .utf8) } ?? "?"
    }

    public static func parse(_ p: LLMProvider, _ j: [String: Any]) throws -> String {
        let text: String?
        switch p {
        case .anthropic:
            if j["stop_reason"] as? String == "refusal" {
                let why = ((j["stop_details"] as? [String: Any])?["explanation"] as? String) ?? ""
                throw LLMError("応答が拒否されました \(why)")
            }
            text = (j["content"] as? [[String: Any]])?
                .filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined()
        case .openai, .grok:
            text = (((j["choices"] as? [[String: Any]])?.first)?["message"] as? [String: Any])?["content"] as? String
        case .gemini:
            let parts = ((((j["candidates"] as? [[String: Any]])?.first)?["content"] as? [String: Any])?["parts"] as? [[String: Any]])
            text = parts?.compactMap { $0["text"] as? String }.joined()
        case .ollama:
            text = (j["message"] as? [String: Any])?["content"] as? String
        case .apple:
            text = nil
        }
        guard let t = text, !t.isEmpty else { throw LLMError("応答に本文がありません") }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 提供元が出しているモデルの一覧
    public static func listModels(_ p: LLMProvider, _ done: @escaping (Result<[String], Error>) -> Void) {
        let finish: (Result<[String], Error>) -> Void = { r in DispatchQueue.main.async { done(r) } }
        let key = LLMSettings.apiKey(for: p) ?? ""
        var req: URLRequest
        switch p {
        case .apple: finish(.success(["system"])); return
        case .ollama: req = URLRequest(url: URL(string: LLMSettings.ollamaHost + "/api/tags")!)
        case .anthropic:
            req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        case .openai, .grok:
            req = URLRequest(url: URL(string: (p == .openai ? "https://api.openai.com/v1" : "https://api.x.ai/v1") + "/models")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .gemini:
            req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!)
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        }
        send(req) { r in
            finish(r.map { j in
                let items = (j["data"] ?? j["models"]) as? [[String: Any]] ?? []
                return items.compactMap { ($0["id"] ?? $0["name"]) as? String }
                    .map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
            })
        }
    }
}

extension Assistant {
    /// 提供元の表示名（"anthropic:claude-opus-5-5" など）
    public static func label(_ p: LLMProvider) -> String {
        switch p {
        case .apple: return "Siri"
        case .ollama:
            let m = LLMSettings.model(for: p)
            return m.isEmpty ? "ollama" : "ollama:\(m)"
        default: return "\(p.rawValue):\(LLMSettings.model(for: p))"
        }
    }

    /// エディタに LLM の口と設定コマンドを入れる
    public static func install(on editor: Editor) {
        installAgent(on: editor)
        installGenerate(on: editor)
        LLMSettings.defaultModelLookup = { [weak editor] name in
            guard case .object(let o)? = editor?.option("llm-default-models") else { return nil }
            return o[name]?.stringValue
        }
        editor.assistantHandler = { name, prompt, done in
            if let n = name, LLMProvider.parse(n) == nil {
                done(.failure(EditorError("知らない提供元"))); return
            }
            let p = name.flatMap(LLMProvider.parse) ?? LLMSettings.provider
            // AD-5（プロンプトの雛形は JS）: 指示は同梱の ai-presets.js が設定項目 llm-instructions で宣言する
            let system = editor.option("llm-instructions").stringValue ?? ""
            LLMClient.complete(provider: p, system: system, prompt: prompt, done)
        }
        editor.assistantLabel = { name in
            guard let n = name else { return label(LLMSettings.provider) }
            return LLMProvider.parse(n).map(label) ?? n  // 知らない名前はそのまま（誤りは assistantHandler が返す）
        }
        let providerNames = LLMProvider.allCases.map(\.rawValue)
        /// 提供元を尋ねる（TAB で補完。空なら今のもの）
        func readProvider(_ e: Editor, _ prompt: String, _ then: @escaping (LLMProvider) -> Void) {
            let cur = LLMSettings.provider.rawValue
            e.readString("\(prompt) (default \(cur)): ", completion: CompletionTable.list(providerNames, requireMatch: true),
                         history: "llm-provider") { s in
                let n = s.trimmingCharacters(in: .whitespaces).lowercased()
                guard let p = LLMProvider.parse(n.isEmpty ? cur : n) else {
                    e.signal(EditorError("知らない提供元: \(n)")); return
                }
                then(p)
            }
        }
        /// モデルを尋ねる（提供元に実際にあるモデルの一覧を取りに行き、TAB で補完。空なら今のもの）
        func readModel(_ e: Editor, _ p: LLMProvider, _ then: @escaping (String?) -> Void) {
            let cur = LLMSettings.model(for: p)
            func ask(_ models: [String], _ note: String) {
                // 一覧を待つあいだに別のミニバッファが開いていたら尋ねない
                guard !e.minibufferActive else { return }
                e.readString("Model for \(p.rawValue)\(note) (default \(cur.isEmpty ? "最初のモデル" : cur)): ",
                             completion: models.isEmpty ? nil : CompletionTable.list(models), history: "llm-model") { m in
                    let t = m.trimmingCharacters(in: .whitespaces)
                    then(t.isEmpty ? nil : t)  // 空なら今のまま（既定のモデルを明示の値として書き込まない）
                }
                e.redisplayHandler?()
            }
            e.message("\(p.rawValue) のモデルの一覧を取得中…")
            LLMClient.listModels(p) { r in
                switch r {
                case .success(let ms): ask(ms, ms.isEmpty ? "" : "・\(ms.count) 件から TAB で")
                case .failure(let err): e.message("一覧を取れません（\(err)）。名前を打ってください"); ask([], "")
                }
            }
        }
        func setModel(_ e: Editor, _ p: LLMProvider, _ m: String) {
            LLMSettings.setModel(m, for: p)
            let warn = p.needsKey && LLMSettings.apiKey(for: p) == nil ? " （API キー未設定: M-x llm-set-api-key）" : ""
            e.message("LLM: \(label(p))\(warn)")
        }
        editor.define("llm-select-provider", doc: "M-x llm・M-x ai で使う LLM の提供元を選び、続けてモデルを選ぶ（どちらも TAB で補完）",
                      params: [Param("provider", .string, "提供元（\(providerNames.joined(separator: "・"))）"),
                               Param("model", .string, "モデル（省略で今のもの）", default: .null)],
                      returns: "提供元とモデルの表示", recordable: false,
                      interactive: { e, _, proceed in
                          readProvider(e, "LLM provider") { p in
                              // 切り替えるのはモデルまで選び終えたとき（C-g でやめたら変えない）
                              readModel(e, p) { m in proceed(["provider": .string(p.rawValue), "model": m.map { .string($0) } ?? .null]) }
                          }
                      }) { e, a in
            guard let p = LLMProvider.parse(a.string("provider")) else { throw EditorError("知らない提供元: \(a.string("provider"))") }
            LLMSettings.provider = p
            if let m = a["model"]?.stringValue { setModel(e, p, m) }
            else {
                let warn = p.needsKey && LLMSettings.apiKey(for: p) == nil ? " （API キー未設定: M-x llm-set-api-key）" : ""
                e.message("LLM: \(label(p))\(warn)")
            }
            return .string(label(p))
        }
        editor.define("llm-set-model", doc: "選んでいる LLM のモデルを変える（提供元にあるモデルを TAB で補完）",
                      params: [Param("model", .string, "モデル（空で既定に戻す）")], returns: "提供元とモデルの表示", recordable: false,
                      interactive: { e, _, proceed in
                          readModel(e, LLMSettings.provider) { m in if let m { proceed(["model": .string(m)]) } else { e.message("モデルは今のまま") } }
                      }) { e, a in
            setModel(e, LLMSettings.provider, a.string("model").trimmingCharacters(in: .whitespaces))
            return .string(label(LLMSettings.provider))
        }
        editor.defineCommand("llm-set-api-key", doc: "API キーを OS の秘密情報の保管庫に保存する（提供元は TAB で補完）") { e in
            readProvider(e, "API key for") { p in
                guard p.needsKey else { e.message("\(p.rawValue) に API キーは要りません"); return }
                e.readString("API key for \(p.rawValue)（空で削除）: ", secret: true) { k in
                    let ok = LLMSettings.setAPIKey(k.trimmingCharacters(in: .whitespacesAndNewlines), for: p)
                    e.message(ok ? "\(p.rawValue) の API キーをキーチェーンに\(k.isEmpty ? "削除" : "保存")しました"
                                 : "キーチェーンに保存できませんでした")
                }
            }
        }
        editor.defineCommand("llm-list-models", doc: "選んでいる LLM のモデル一覧をバッファに出す") { e in
            let p = LLMSettings.provider
            e.message("\(p.rawValue) のモデルを取得中…")
            LLMClient.listModels(p) { r in
                switch r {
                case .success(let ms):
                    let b = e.buffer(named: "*LLM Models*") ?? e.createBuffer("*LLM Models*")
                    b.setText("# \(p.rawValue) のモデル（M-x llm-set-model で選ぶ）\n" + ms.joined(separator: "\n") + "\n")
                    b.modified = false
                    e.switchTo(b)
                    e.message("\(ms.count) 件")
                case .failure(let err):
                    e.signal(EditorError("\(p.rawValue): \(err)"))
                }
                e.redisplayHandler?()
            }
        }
    }
}
