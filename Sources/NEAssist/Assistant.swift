import Foundation
import NECore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// M-x siri の中身。Siri には文章を渡して答えを受け取る公開 API が無いため、
/// Siri と同じ Apple Intelligence の端末内モデル（FoundationModels）を使う。
public enum Assistant {
    public struct Unavailable: Error, CustomStringConvertible {
        public let description: String
    }

    static let instructions = """
    あなたはテキストエディタに組み込まれたアシスタントです。利用者が渡したテキストに応答してください。
    応答は、エディタ上でそのテキストと置き換えられます。前置き・説明・引用符を付けず、置き換える本文だけを返してください。
    """

    /// 使えるかどうか（使えないときは理由）
    public static func availability() -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(let reason): return "Apple Intelligence が使えません（\(reason)）"
            }
        }
        #endif
        return "Apple Intelligence には macOS 26 以降が必要です"
    }

    /// prompt を渡して応答を得る。完了は main スレッドで呼ぶ。
    public static func respond(_ prompt: String, _ done: @escaping (Result<String, Error>) -> Void) {
        if let why = availability() {
            done(.failure(Unavailable(description: why)))
            return
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            Task {
                let result: Result<String, Error>
                do {
                    let session = LanguageModelSession(instructions: instructions)
                    let r = try await session.respond(to: prompt)
                    result = .success(r.content.trimmingCharacters(in: .whitespacesAndNewlines))
                } catch {
                    result = .failure(error)
                }
                DispatchQueue.main.async { done(result) }
            }
        }
        #endif
    }

    public static func install(on editor: Editor) {
        editor.assistantHandler = { prompt, done in respond(prompt, done) }
    }
}
