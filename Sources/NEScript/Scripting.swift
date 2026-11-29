import Foundation
import JavaScriptCore
import NECore

/// 拡張言語 JavaScript の口。グローバルに `ne` オブジェクトを出す。
///
///   ne.message("hi")                 エコー領域に出す
///   ne.insert("text")                ポイントに挿入
///   ne.point() / ne.gotoChar(n)      ポイントの取得・移動
///   ne.bufferString() / ne.bufferName()
///   ne.defineCommand("name", fn)     コマンドを定義（M-x で呼べる）
///   ne.bindKey("C-c h", "name")      キーに割り当て
///   ne.call("name", {arg: 1})        コマンドを構造化して呼び、戻り値を返す（誤りは例外）
///   ne.commands()                    全コマンドのツール定義（name・description・input_schema）
///   ne.runCommand("name")            コマンドを対話で実行（足りない引数はミニバッファで尋ねる）
///   ne.keys("C-x 2")                 キー列を流す（台本・テスト用）
///   ne.findFile(path)                ファイルを開く
///   ne.defineOption({name, type, default, doc, scope: "global"|"buffer", group})  設定項目を宣言
///   ne.setOption(name, value, local) / ne.getOption(name)                            設定項目の値
public final class Scripting {
    public let context: JSContext
    unowned let editor: Editor
    private var lastException: JSValue?

    public init(editor: Editor) {
        self.editor = editor
        context = JSContext()!
        context.name = "ne"
        context.exceptionHandler = { [unowned self] _, exc in
            self.lastException = exc
            self.editor.message("JS error: \(exc?.toString() ?? "?")")
        }
        install()
        editor.evalHandler = { [unowned self] src in self.evaluate(src) }
    }

    /// 評価して結果を文字列で返す（例外は "JS error: ..."）
    public func evaluate(_ src: String) -> String {
        lastException = nil
        let v = context.evaluateScript(src)
        if let exc = lastException {
            lastException = nil
            return "JS error: \(exc.toString() ?? "?")"
        }
        guard let v, !v.isUndefined else { return "undefined" }
        return v.toString() ?? ""
    }

    /// ファイルを読み込んで評価する。無ければ何もしない。
    @discardableResult
    public func load(_ url: URL) -> Bool {
        guard let src = try? String(contentsOf: url, encoding: .utf8) else { return false }
        context.evaluateScript(src, withSourceURL: url)
        return true
    }

    private func install() {
        let ne = JSValue(newObjectIn: context)!
        let e = editor

        func fn(_ name: String, _ block: Any) {
            ne.setObject(block, forKeyedSubscript: name as NSString)
        }
        fn("message", { (s: String) in e.message(s) } as @convention(block) (String) -> Void)
        fn("insert", { (s: String) in e.insertText(s) } as @convention(block) (String) -> Void)
        fn("point", { e.point } as @convention(block) () -> Int)
        fn("gotoChar", { (n: Int) in e.point = n } as @convention(block) (Int) -> Void)
        fn("bufferString", { e.currentBuffer.string } as @convention(block) () -> String)
        fn("bufferName", { e.currentBuffer.name } as @convention(block) () -> String)
        let ctx = context
        fn("call", { (n: String, a: JSValue) -> JSValue in
            var args: [String: Value] = [:]
            if !a.isUndefined && !a.isNull {
                guard let v = Value(any: a.toObject()), case .object(let o) = v else {
                    ctx.exception = JSValue(newErrorFromMessage: "\(n): 引数はオブジェクトで渡す", in: ctx)
                    return JSValue(undefinedIn: ctx)
                }
                args = o
            }
            do {
                return JSValue(object: try e.call(n, args).any, in: ctx)
            } catch let err as EditorError {
                ctx.exception = JSValue(newErrorFromMessage: err.message, in: ctx)
            } catch {
                ctx.exception = JSValue(newErrorFromMessage: "\(error)", in: ctx)
            }
            return JSValue(undefinedIn: ctx)
        } as @convention(block) (String, JSValue) -> JSValue)
        fn("commands", { JSValue(object: e.commandSchemas().any, in: ctx) } as @convention(block) () -> JSValue)
        fn("runCommand", { (n: String) in e.run(n) } as @convention(block) (String) -> Void)
        fn("keys", { (k: String) in e.feedKeys(k) } as @convention(block) (String) -> Void)
        fn("bindKey", { (k: String, c: String) in e.globalMap.bind(k, c) } as @convention(block) (String, String) -> Void)
        fn("findFile", { (p: String) in
            do { e.switchTo(try e.findFile(p)) } catch { e.message("\(error)") }
        } as @convention(block) (String) -> Void)
        // 設定項目（AD-5 の界面 1）
        func throwJS(_ m: String) { ctx.exception = JSValue(newErrorFromMessage: m, in: ctx) }
        fn("defineOption", { (spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            guard let name = o["name"] as? String else { throwJS("defineOption: name が要ります"); return }
            let d = Value(any: o["default"]) ?? .null
            let typeName = o["type"] as? String
            let type = typeName.flatMap(ValueType.init(rawValue:)) ?? {
                switch d { case .int: return .int; case .bool: return .bool; case .string: return .string
                           case .list: return .list; case .object: return .object; case .null: return .any }
            }()
            if let typeName, ValueType(rawValue: typeName) == nil {
                throwJS("defineOption: type は integer・string・boolean・array・object・any のどれか: \(typeName)"); return
            }
            let scope: Option.Scope = (o["scope"] as? String) == "buffer" ? .buffer : .global
            do {
                try e.defineOption(Option(name, type, default: d, doc: o["doc"] as? String ?? "",
                                          scope: scope, group: o["group"] as? String ?? "user"))
            } catch let err as EditorError { throwJS(err.message) } catch {}
        } as @convention(block) (JSValue) -> Void)
        fn("setOption", { (name: String, v: JSValue, local: JSValue) in
            do { try e.setOption(name, Value(any: v.toObject()) ?? .null, local: local.toBool()) }
            catch let err as EditorError { throwJS(err.message) } catch {}
        } as @convention(block) (String, JSValue, JSValue) -> Void)
        fn("getOption", { (name: String) -> JSValue in
            guard e.options[name] != nil else { throwJS("設定項目がありません: \(name)"); return JSValue(undefinedIn: ctx) }
            return JSValue(object: e.option(name).any, in: ctx)
        } as @convention(block) (String) -> JSValue)
        fn("defineCommand", { (name: String, f: JSValue) in
            e.defineCommand(name, doc: "JavaScript で定義") { _ in f.call(withArguments: []) }
        } as @convention(block) (String, JSValue) -> Void)

        context.setObject(ne, forKeyedSubscript: "ne" as NSString)
    }
}
