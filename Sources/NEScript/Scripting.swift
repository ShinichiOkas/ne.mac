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
///   ne.runCommand("name")            コマンドを実行
///   ne.keys("C-x 2")                 キー列を流す（台本・テスト用）
///   ne.findFile(path)                ファイルを開く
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
        fn("runCommand", { (n: String) in e.run(n) } as @convention(block) (String) -> Void)
        fn("keys", { (k: String) in e.feedKeys(k) } as @convention(block) (String) -> Void)
        fn("bindKey", { (k: String, c: String) in e.globalMap.bind(k, c) } as @convention(block) (String, String) -> Void)
        fn("findFile", { (p: String) in
            do { e.switchTo(try e.findFile(p)) } catch { e.message("\(error)") }
        } as @convention(block) (String) -> Void)
        fn("defineCommand", { (name: String, f: JSValue) in
            e.defineCommand(name, doc: "JavaScript で定義") { _ in f.call(withArguments: []) }
        } as @convention(block) (String, JSValue) -> Void)

        context.setObject(ne, forKeyedSubscript: "ne" as NSString)
    }
}
