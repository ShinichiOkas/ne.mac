import Foundation
import JavaScriptCore
import NemCore

/// 拡張言語 JavaScript の口。グローバルに `nem` オブジェクトを出す。
///
///   nem.message("hi")                 エコー領域に出す
///   nem.insert("text")                ポイントに挿入
///   nem.point() / nem.gotoChar(n)      ポイントの取得・移動
///   nem.bufferString() / nem.bufferName()
///   nem.defineCommand("name", fn(args), doc)  コマンドを定義（M-x で呼べる。誤りはコマンドの誤りになる）
///   nem.bindKey("C-c h", "name")      キーに割り当て
///   nem.call("name", {arg: 1})        コマンドを構造化して呼び、戻り値を返す（誤りは例外）
///   nem.commands()                    全コマンドのツール定義（name・description・input_schema）
///   nem.runCommand("name")            コマンドを対話で実行（足りない引数はミニバッファで尋ねる）
///   nem.keys("C-x 2")                 キー列を流す（台本・テスト用）
///   nem.findFile(path)                ファイルを開く
///   nem.defineOption({name, type, default, doc, scope: "global"|"buffer", group})  設定項目を宣言
///   nem.setOption(name, value, local) / nem.getOption(name)                            設定項目の値
///   nem.defineMajorMode({name, lighter, doc, parent, extensions, filePatterns, options, keys, electric, indent(line), syntax})
///   nem.defineMinorMode({name, lighter, doc, keys, global, toggled(on)})   global: true で全部のバッファ
///   nem.addHook(hookName, id, fn(bufferName)) / nem.removeHook(hookName, id)   例: "c-mode-hook"・"find-file-hook"・"after-save-hook"
///   nem.lineText(n) / nem.lineCount() / nem.currentLine() / nem.lineStart(n)    行の読み取り（字下げ・Markdown のコマンドなど）
///   nem.defineAIPreset({name, doc, tools: [コマンド名], system: "..." | function(ctx)})   M-x ai の指示とツール
///   nem.setBufferText(name, text)                                           名前のバッファの中身を置き換える（いまのバッファは変えない）
///   nem.setTimeout(fn, ms) / nem.clearTimeout(id)                            タイマー（アニメーション。終わると描き直す）
///   nem.highlight(code, lang)                                               言語のモードの規則で色付けした HTML（<span class="f-keyword"> など）
///   nem.defineProjectType({name, markers, command: "..." | function(root)})  M-x compile の既定
///   nem.fileExists(path) / nem.readFile(path)                                 （たまにしか走らない処理用）
///   nem.setFace(name, {fg: 0..255 | "#rrggbb", bg, bold, italic, underline})   顔（comment・string・keyword・type・constant・number・function-name・preprocessor・builtin）
public final class Scripting {
    public let context: JSContext
    unowned let editor: Editor
    private var lastException: JSValue?
    private var timers: [Int: DispatchWorkItem] = [:]

    /// 予約しているタイマーをすべて止める
    public func clearAllTimers() {
        for t in timers.values { t.cancel() }
        timers.removeAll()
    }
    private var timerSeq = 0

    public init(editor: Editor) {
        self.editor = editor
        context = JSContext()!
        context.name = "nem"
        context.exceptionHandler = { [unowned self] _, exc in
            self.lastException = exc
            self.editor.message("JS error: \(exc?.toString() ?? "?")")
        }
        install()
        editor.evalHandler = { [unowned self] src in self.evaluate(src) }
        editor.loadFileHandler = { [unowned self] path in
            guard let src = try? String(contentsOfFile: path, encoding: .utf8) else { return "読めません: \(path)" }
            // 読み込み直すときは、それまでのタイマー（古いアニメーションなど）を止める
            self.clearAllTimers()
            self.lastException = nil
            self.context.evaluateScript(src, withSourceURL: URL(fileURLWithPath: path))
            if let exc = self.lastException {
                self.lastException = nil
                let line = exc.objectForKeyedSubscript("line").map { $0.isUndefined ? "" : "（\($0.toInt32()) 行目）" } ?? ""
                return "JS error\(line): \(exc.toString() ?? "?")"
            }
            return nil
        }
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
        lastException = nil
        context.evaluateScript(src, withSourceURL: url)
        if let exc = lastException {
            lastException = nil
            loadErrors.append("\(url.lastPathComponent): \(exc.toString() ?? "?")")
        }
        return true
    }

    /// 読み込みで出た誤り（ファイル名: 文言）
    public private(set) var loadErrors: [String] = []

    /// ディレクトリの *.js を名前の順に読む（同梱のモードなど）。読んだ数を返す
    @discardableResult
    public func loadDirectory(_ dir: URL) -> Int {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "js" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for f in files { load(f) }
        return files.count
    }

    /// 同梱のモードの場所（nem.app の Contents/Resources/modes。無ければソースの Resources/modes）
    public static var bundledModesDirectory: URL? {
        let fm = FileManager.default
        if let r = Bundle.main.resourceURL?.appendingPathComponent("modes"), fm.fileExists(atPath: r.path) { return r }
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/modes")
        return fm.fileExists(atPath: src.path) ? src : nil
    }

    /// JS の関数を呼ぶ。例外は EditorError にして投げる
    func callJS(_ f: JSValue, _ args: [Any]) throws -> JSValue? {
        lastException = nil
        let r = f.call(withArguments: args)
        if let exc = lastException {
            lastException = nil
            throw EditorError("JS error: \(exc.toString() ?? "?")")
        }
        return r
    }

    private func install() {
        let nem = JSValue(newObjectIn: context)!
        let e = editor

        func fn(_ name: String, _ block: Any) {
            nem.setObject(block, forKeyedSubscript: name as NSString)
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
        // モード（AD-5 の界面 2）
        fn("lineText", { (n: Int) in e.workingBuffer.lineText(n) } as @convention(block) (Int) -> String)
        fn("lineCount", { e.workingBuffer.lineCount } as @convention(block) () -> Int)
        fn("currentLine", { e.workingBuffer.line(of: e.point) } as @convention(block) () -> Int)
        fn("lineStart", { (n: Int) in e.workingBuffer.lineStart(n) } as @convention(block) (Int) -> Int)
        // 名前のバッファの中身を置き換える（無ければ作る。いまのバッファや窓は変えない。アニメーションの描き直しなど）
        fn("setBufferText", { (name: String, text: String) in
            let b = e.buffer(named: name) ?? e.createBuffer(name)
            let ro = b.readOnly
            b.readOnly = false
            b.delete(0..<b.count)
            b.insert(text, at: 0)
            b.readOnly = ro
            b.modified = false
        } as @convention(block) (String, String) -> Void)
        fn("highlight", { (code: String, lang: String) in e.highlightHTML(code, language: lang) } as @convention(block) (String, String) -> String)
        fn("defineMajorMode", { [unowned self] (spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            guard let name = o["name"] as? String else { throwJS("defineMajorMode: name が要ります"); return }
            let m = MajorMode(name: name, lighter: o["lighter"] as? String ?? name, doc: o["doc"] as? String ?? "",
                              parent: o["parent"] as? String)
            for (k, v) in (o["options"] as? [String: Any]) ?? [:] { m.optionDefaults[k] = Value(any: v) ?? .null }
            for (k, c) in (o["keys"] as? [String: String]) ?? [:] { m.keymap.bind(k, c) }
            if let el = o["electric"] as? String { m.electricChars = Set(el) }
            let indent = spec.objectForKeyedSubscript("indent")
            if let indent, indent.isObject, !indent.isUndefined {
                m.indent = { [unowned self] _, _, line in
                    guard let r = try self.callJS(indent, [line]), r.isNumber else { return nil }
                    return Int(r.toInt32())
                }
            }
            if let pv = spec.objectForKeyedSubscript("preview"), pv.isObject {
                m.preview = { [unowned self] _, b in
                    guard let r = try self.callJS(pv, [b.string, b.defaultDirectory]), r.isString else {
                        throw EditorError("\(name): preview は文字列（HTML）を返す")
                    }
                    return r.toString()
                }
            }
            if let syn = o["syntax"] as? [String: Any] {
                do { m.syntax = try SyntaxRules(json: syn) } catch let err as EditorError { throwJS("\(name): \(err.message)"); return } catch {}
            }
            var patterns = (o["filePatterns"] as? [String]) ?? []
            for ext in (o["extensions"] as? [String]) ?? [] {
                patterns.append("\\." + NSRegularExpression.escapedPattern(for: ext.hasPrefix(".") ? String(ext.dropFirst()) : ext) + "$")
            }
            do { try e.defineMajorMode(m, filePatterns: patterns) }
            catch let err as EditorError { throwJS(err.message) } catch {}
        } as @convention(block) (JSValue) -> Void)
        fn("defineMinorMode", { [unowned self] (spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            guard let name = o["name"] as? String else { throwJS("defineMinorMode: name が要ります"); return }
            let m = MinorMode(name: name, lighter: o["lighter"] as? String ?? "", doc: o["doc"] as? String ?? "")
            m.global = o["global"] as? Bool ?? false
            for (k, c) in (o["keys"] as? [String: String]) ?? [:] { m.keymap.bind(k, c) }
            if let f = spec.objectForKeyedSubscript("toggled"), f.isObject {
                m.toggled = { [unowned self] _, _, on in _ = try self.callJS(f, [on]) }
            }
            e.defineMinorMode(m)
        } as @convention(block) (JSValue) -> Void)
        fn("addHook", { [unowned self] (name: String, id: String, f: JSValue) in
            e.addHook(name, id: id) { [unowned self] _, b in _ = try self.callJS(f, [b.name]) }
        } as @convention(block) (String, String, JSValue) -> Void)
        fn("removeHook", { (name: String, id: String) in e.removeHook(name, id: id) } as @convention(block) (String, String) -> Void)
        fn("setFace", { (name: String, spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            var st = CellStyle()
            func color(_ v: Any?) -> TermColor? {
                if let n = v as? Int, (0..<256).contains(n) { return .indexed(UInt8(n)) }
                if let s = v as? String, s.hasPrefix("@"), s.count > 1 { return .named(String(s.dropFirst())) }
                if let s = v as? String, s.hasPrefix("#"), s.count == 7, let x = UInt32(s.dropFirst(), radix: 16) {
                    return .rgb(UInt8(x >> 16 & 0xFF), UInt8(x >> 8 & 0xFF), UInt8(x & 0xFF))
                }
                return nil
            }
            if let c = color(o["fg"]) { st.fg = c } else if o["fg"] != nil { throwJS("setFace: fg は 0〜255 か \"#rrggbb\""); return }
            if let c = color(o["bg"]) { st.bg = c }
            st.bold = o["bold"] as? Bool ?? false
            st.italic = o["italic"] as? Bool ?? false
            st.underline = o["underline"] as? Bool ?? false
            e.setFace(name, st)
        } as @convention(block) (String, JSValue) -> Void)
        // プロジェクトの種類（M-x compile の既定のコマンド）。command は文字列か、根を受けて文字列を返す関数（null ならこの種類ではない）
        fn("defineProjectType", { [unowned self] (spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            guard let name = o["name"] as? String, let markers = o["markers"] as? [String], !markers.isEmpty else {
                throwJS("defineProjectType: name と markers が要ります"); return
            }
            let c = spec.objectForKeyedSubscript("command")
            let command: (String) throws -> String?
            if let s = o["command"] as? String { command = { _ in s } }
            else if let c, c.isObject { command = { [unowned self] root in
                guard let r = try self.callJS(c, [root]), r.isString else { return nil }
                return r.toString()
            } }
            else { throwJS("defineProjectType: command は文字列か関数"); return }
            e.defineProjectType(ProjectType(name: name, markers: markers, command: command))
        } as @convention(block) (JSValue) -> Void)
        fn("fileExists", { (p: String) in FileManager.default.fileExists(atPath: e.expandPath(p)) } as @convention(block) (String) -> Bool)
        fn("readFile", { (p: String) -> JSValue in
            guard let s = try? String(contentsOfFile: e.expandPath(p), encoding: .utf8) else { return JSValue(nullIn: ctx) }
            return JSValue(object: s, in: ctx)
        } as @convention(block) (String) -> JSValue)
        // タイマー（アニメーションなど）。終わったら描き直す
        fn("setTimeout", { [unowned self] (f: JSValue, ms: Double) -> Int in
            self.timerSeq += 1
            let id = self.timerSeq
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.timers[id] = nil
                self.lastException = nil
                f.call(withArguments: [])
                if let exc = self.lastException { self.lastException = nil; e.message("JS error（setTimeout）: \(exc.toString() ?? "?")") }
                e.redisplayHandler?()
            }
            self.timers[id] = item
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, ms) / 1000, execute: item)
            return id
        } as @convention(block) (JSValue, Double) -> Int)
        fn("clearTimeout", { [unowned self] (id: Int) in
            self.timers.removeValue(forKey: id)?.cancel()
        } as @convention(block) (Int) -> Void)
        fn("clearAllTimers", { [unowned self] in self.clearAllTimers() } as @convention(block) () -> Void)
        // AI の組（M-x ai の指示とツール。AD-5: プロンプトは JS）
        fn("defineAIPreset", { [unowned self] (spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            guard let name = o["name"] as? String, let tools = o["tools"] as? [String] else {
                throwJS("defineAIPreset: name と tools が要ります"); return
            }
            let sys = spec.objectForKeyedSubscript("system")
            let system: (Editor) throws -> String
            if let s = o["system"] as? String { system = { _ in s } }
            else if let sys, sys.isObject {
                system = { [unowned self] ed in
                    let ctx: [String: Any] = ["cwd": ed.workingBuffer.defaultDirectory, "buffer": ed.workingBuffer.name]
                    guard let r = try self.callJS(sys, [ctx]), r.isString else { throw EditorError("\(name): system は文字列を返す") }
                    return r.toString()
                }
            } else { throwJS("defineAIPreset: system は文字列か関数"); return }
            e.defineAIPreset(AIPreset(name: name, doc: o["doc"] as? String ?? "", tools: tools, system: system))
        } as @convention(block) (JSValue) -> Void)
        // JS のコマンド。誤り（async の失敗も）はコマンドの誤りとして返す（AI のツールやマクロから見えるように）
        fn("defineCommand", { [unowned self] (name: String, f: JSValue, doc: JSValue) in
            let d = doc.isString ? doc.toString() ?? "" : "JavaScript で定義"
            e.define(name, doc: d, params: [Param("args", .object, "コマンドに渡す引数（JS の関数の第 1 引数）", default: .null)]) { [unowned self] _, a in
                var arg: Any = [String: Any]()
                if case .object(let o)? = a["args"] { arg = Value.object(o).any }
                let r = try self.callJS(f, [arg])
                // async function: Promise が失敗していれば拾う（失敗は返す前に決まっていることが多い）
                if let r, r.isObject, r.hasProperty("then"), let ctx = r.context {
                    var rejected: String?
                    let onReject: @convention(block) (JSValue) -> Void = { err in rejected = err.toString() }
                    _ = r.invokeMethod("catch", withArguments: [JSValue(object: onReject, in: ctx) as Any])
                    if let why = rejected { throw EditorError("JS error（async）: \(why)") }
                    return .null
                }
                if let r, !r.isUndefined, !r.isNull, let v = Value(any: r.toObject()) { return v }
                return .null
            }
        } as @convention(block) (String, JSValue, JSValue) -> Void)

        context.setObject(nem, forKeyedSubscript: "nem" as NSString)
        // 旧い名前（ne）の口も当面は同じものを指す（名前を変える前に書いた ~/.nem/*.js がそのまま動くように）
        context.setObject(nem, forKeyedSubscript: "ne" as NSString)
        // console.log はエコー領域へ（Node の癖で書かれても困らないように）
        context.evaluateScript("var console = {log: function(){ nem.message(Array.prototype.join.call(arguments, ' ')); }, error: function(){ nem.message(Array.prototype.join.call(arguments, ' ')); }};")
    }
}
