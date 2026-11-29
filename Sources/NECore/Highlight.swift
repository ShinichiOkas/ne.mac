import Foundation

/// 色付けの規則（段 3 で中身を作る）
public struct SyntaxRules {
    public init() {}
}

extension Buffer {
    /// モードが変わった（色付けを最初からやり直す）
    func syntaxChanged() {}
}

extension SyntaxRules {
    public init(json: [String: Any]) throws { self.init() }
}
