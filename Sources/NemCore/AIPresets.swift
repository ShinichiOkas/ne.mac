import Foundation

/// AI の組（AD-5: プロンプトの雛形・ツールの選び方は JS で定義する）。M-x ai は選んだ組の指示とツールで走る
public struct AIPreset {
    public let name: String
    public let doc: String
    /// AI に直接渡すコマンド
    public let tools: [String]
    /// 指示（いまのディレクトリなどを受けて作る）
    public let system: (Editor) throws -> String

    public init(name: String, doc: String, tools: [String], system: @escaping (Editor) throws -> String) {
        self.name = name; self.doc = doc; self.tools = tools; self.system = system
    }

    /// JS が無いときの最小限の組（同梱の ai-presets.js がふつうは "default" を上書きする）
    public static let fallback = AIPreset(
        name: "default", doc: "最小限（ai-presets.js が読めないとき）",
        tools: ["find-file", "save-buffer", "buffer-lines", "search-lines", "apply-patch", "replace-text", "insert",
                "erase-buffer", "shell-command", "load-file", "call-command"],
        system: { e in
            "You are an agent inside the nem editor. Act only through the tools (editor commands). " +
            "Read files partially with buffer-lines/search-lines and edit with apply-patch or replace-text. " +
            "Current directory: \(e.workingBuffer.defaultDirectory). Reply with a short Japanese summary when done."
        })
}

extension Editor {
    public func defineAIPreset(_ p: AIPreset) { aiPresets[p.name] = p }

    public func aiPreset(_ name: String?) throws -> AIPreset {
        let n = name ?? stringOption("ai-preset") ?? "default"
        if let p = aiPresets[n] { return p }
        if n == "default" { return .fallback }
        throw EditorError("AI の組がありません: \(n)（\(aiPresets.keys.sorted().joined(separator: "・"))）")
    }
}
