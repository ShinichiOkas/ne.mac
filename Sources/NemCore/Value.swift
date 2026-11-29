import Foundation

/// コマンドの引数・戻り値の値。JSON と同じ形（ツールコール・JS・マクロでそのまま運べる）。
public enum Value: Equatable, CustomStringConvertible {
    case null
    case bool(Bool)
    case int(Int)
    case string(String)
    case list([Value])
    case object([String: Value])

    public var description: String {
        switch self {
        case .null: return "nil"
        case .bool(let b): return b ? "t" : "nil"
        case .int(let i): return String(i)
        case .string(let s): return s
        case .list, .object: return jsonString
        }
    }

    public var intValue: Int? { if case .int(let i) = self { return i }; return nil }
    public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    public var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }

    /// JSONSerialization・JavaScriptCore が受け取る形
    public var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .int(let i): return i
        case .string(let s): return s
        case .list(let l): return l.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }

    /// JSON・JS から来た値を変換する（変換できないものは nil）
    public init?(any v: Any?) {
        switch v {
        case nil, is NSNull: self = .null
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) }
            else if n.doubleValue == Double(n.intValue) { self = .int(n.intValue) }
            else { return nil }
        case let s as String: self = .string(s)
        case let l as [Any]:
            var out: [Value] = []
            for x in l { guard let y = Value(any: x) else { return nil }; out.append(y) }
            self = .list(out)
        case let o as [String: Any]:
            var out: [String: Value] = [:]
            for (k, x) in o { guard let y = Value(any: x) else { return nil }; out[k] = y }
            self = .object(out)
        default: return nil
        }
    }

    public var jsonString: String {
        let a = any
        if JSONSerialization.isValidJSONObject(a),
           let d = try? JSONSerialization.data(withJSONObject: a, options: [.sortedKeys, .withoutEscapingSlashes]) {
            return String(decoding: d, as: UTF8.self)
        }
        switch self {
        case .string(let s):
            let d = try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])
            return d.map { String(String(decoding: $0, as: UTF8.self).dropFirst().dropLast()) } ?? "\"\(s)\""
        default: return description
        }
    }
}

extension Value: ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral,
                 ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(integerLiteral v: Int) { self = .int(v) }
    public init(stringLiteral v: String) { self = .string(v) }
    public init(booleanLiteral v: Bool) { self = .bool(v) }
    public init(nilLiteral: ()) { self = .null }
    public init(arrayLiteral e: Value...) { self = .list(e) }
    public init(dictionaryLiteral e: (String, Value)...) { self = .object(Dictionary(uniqueKeysWithValues: e)) }
}

/// 引数の型（JSON Schema の type に対応）
public enum ValueType: String {
    case int = "integer", string, bool = "boolean", list = "array", object, any

    func accepts(_ v: Value) -> Bool {
        switch (self, v) {
        case (.any, _), (.int, .int), (.string, .string), (.bool, .bool), (.list, .list), (.object, .object): return true
        default: return false
        }
    }
}

/// 引数の宣言
public struct Param {
    public let name: String
    public let type: ValueType
    public let doc: String
    /// 省略時の値。nil なら必須
    public let defaultValue: Value?

    public init(_ name: String, _ type: ValueType, _ doc: String, default d: Value? = nil) {
        self.name = name; self.type = type; self.doc = doc; defaultValue = d
    }

    public var required: Bool { defaultValue == nil }

    /// 繰り返し回数（C-u の前置引数が入る）
    public static let count = Param("count", .int, "繰り返し回数。負なら逆向き（C-u の前置引数）", default: 1)
}

/// 呼び出しの引数（型を確かめた後のもの）
public struct Args {
    public var values: [String: Value]
    public init(_ v: [String: Value] = [:]) { values = v }
    public subscript(_ k: String) -> Value? { values[k] }
    public func int(_ k: String) -> Int { values[k]?.intValue ?? 0 }
    public func string(_ k: String) -> String { values[k]?.stringValue ?? "" }
    public func bool(_ k: String) -> Bool { values[k]?.boolValue ?? false }
    public var count: Int { values["count"]?.intValue ?? 1 }
}

/// 1 回のコマンド呼び出し。キーボードマクロの記録の単位であり、LLM のツールコールの単位でもある（AD-2）
public struct Invocation: Equatable, CustomStringConvertible {
    public let name: String
    public let args: [String: Value]
    public init(_ name: String, _ args: [String: Value] = [:]) { self.name = name; self.args = args }
    public var description: String { args.isEmpty ? name : "\(name) \(Value.object(args).jsonString)" }
}
