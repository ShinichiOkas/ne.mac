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
///   nem.defineMajorMode({name, lighter, doc, parent, extensions, filePatterns, options, keys, electric, electricWhen, indent(line), syntax})
///   nem.defineMinorMode({name, lighter, doc, keys, global, toggled(on)})   global: true で全部のバッファ
///   nem.addHook(hookName, id, fn(bufferName)) / nem.removeHook(hookName, id)   例: "c-mode-hook"・"find-file-hook"・"after-save-hook"
///   nem.lineText(n) / nem.lineCount() / nem.currentLine() / nem.lineStart(n)    行の読み取り（字下げ・Markdown のコマンドなど）
///   nem.defineAIPreset({name, doc, tools: [コマンド名], system: "..." | function(ctx)})   M-x ai の指示とツール
///   nem.setBufferText(name, text)                                           名前のバッファの中身を置き換える（いまのバッファは変えない）
///   nem.setTimeout(fn, ms) / nem.clearTimeout(id)                            タイマー（アニメーション。終わると描き直す）
///   nem.highlight(code, lang)                                               言語のモードの規則で色付けした HTML（<span class="f-keyword"> など）
///   nem.defineProjectType({name, markers, command: "..." | function(root)})  M-x compile の既定
///   nem.fileExists(path) / nem.readFile(path)                                 （たまにしか走らない処理用）
///   nem.setFace(name, {fg, bg: 0..255 | "#rrggbb" | "@名前", bold, italic, underline, strike})   顔（comment・string・keyword・type・…）
///   nem.charCount(text)                                                     位置の単位（書記素クラスタ）で数えた文字列の長さ
///   nem.platform                                                            "mac"（nem.win は "win"）。同梱のファイルが OS ごとの中身を分ける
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

    /// OS の名前（nem.platform）。nem.mac は "mac"。selftest は "win" を渡して同梱のファイルの Windows の枝を確かめる
    public let platform: String

    public init(editor: Editor, platform: String = "mac") {
        self.editor = editor
        self.platform = platform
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
            _ = self.editor.generateCancel?(nil)   // 走っている nem.generate も止める（読み直した定義に古い往復が混ざらない）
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

    /// 起動時の読み込み（files-state.md §1.3・js-api.md §5）: built-in package（同梱の modes を名前の順）→ user package
    /// （userScripts の直下の *.js を名前の順。package-load-list で選ぶ。quick〈-q〉なら読まずに disabled で記録）→ init.js。
    /// 誤り（init.js の分も）・読まなかったパッケージ・宣言の時点で捨てた設定の値を、最後に 1 つの文言にまとめてエコーに出す
    /// （エコーは 1 つしか出せないので、別々に出すと前の文言が消える）
    public func loadStartup(modes: URL?, userScripts: URL? = nil, initFile: URL?, quick: Bool = false, notices: [String] = []) {
        editor.packages = []
        if let modes {
            if Packages.listScripts(modes, skipTemporary: false).isEmpty { loadErrors.append("同梱の JS がありません: \(modes.path)") }
            loadDirectory(modes)
        }
        if let userScripts {
            var loadList = ["all"]
            if case .list(let l) = editor.option("package-load-list") { loadList = l.compactMap(\.stringValue) }
            for f in Packages.listScripts(userScripts, skipTemporary: true) {
                let name = f.deletingPathExtension().lastPathComponent
                loadPackage(f, origin: "user", disabledReason: quick ? "-q で起動しているので読まない" : Packages.loadListReason(loadList, name))
            }
        }
        if let initFile, !quick { load(initFile) }
        if let r = startupReport(notices: notices) { editor.message(r) }
    }

    /// 1 本のパッケージを、ヘッダの要求を確かめてから読み、記録（editor.packages）に足す。
    /// disabledReason があれば中身は読まず disabled で足す（-q・package-load-list）。読めない・UTF-8 でないファイルは黙って飛ばす
    func loadPackage(_ url: URL, origin: String, disabledReason: String? = nil) {
        var e = Packages.Entry()
        e.name = url.deletingPathExtension().lastPathComponent
        e.file = url.path
        e.origin = origin
        if let why = disabledReason {
            e.status = "disabled"; e.reason = why
            editor.packages.append(e); return
        }
        guard let data = try? Data(contentsOf: url), var src = String(data: data, encoding: .utf8) else { return }
        if src.hasPrefix("\u{FEFF}") { src.removeFirst() }
        let h = Packages.parseHeader(src)
        Packages.fill(&e, h)
        if h.requiresBroken {
            e.status = "skipped"; e.reason = "Package-Requires の形が読めない: " + Packages.excerpt(h.requiresRaw)
        } else if case let why = Packages.unmetReason(h.needs), !why.isEmpty {
            e.status = "skipped"; e.reason = why
        } else if let err = evaluateFile(src, url) {
            e.status = "error"; e.reason = err
            loadErrors.append("\(url.lastPathComponent): \(err)")
        } else {
            e.status = "loaded"
        }
        editor.packages.append(e)
    }

    /// ファイルの中身を評価する。誤りの文言を返す
    func evaluateFile(_ src: String, _ url: URL) -> String? {
        lastException = nil
        context.evaluateScript(src, withSourceURL: url)
        guard let exc = lastException else { return nil }
        lastException = nil
        return exc.toString() ?? "?"
    }

    /// 起動時の読み込みのまとめの文言（何も無ければ nil）
    public func startupReport(notices: [String] = []) -> String? {
        var parts = notices
        if !loadErrors.isEmpty { parts.append("JS の読み込みで誤り: \(loadErrors.joined(separator: " / "))") }
        // 読まなかったパッケージ（要求を満たさない物。-q・package-load-list で意図して読まなかった物は出さない）
        let skipped = editor.packages.filter { $0.status == "skipped" }.map { "\($0.name)（\($0.reason)）" }
        if !skipped.isEmpty { parts.append("パッケージを読み込まなかった: \(skipped.joined(separator: ", "))") }
        if !editor.droppedOptionValues.isEmpty {
            parts.append("型の合わない設定の値を捨てました: \(editor.droppedOptionValues.joined(separator: ", "))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "／")
    }

    /// 同梱の JS（built-in package）のディレクトリの *.js を名前の順（バイトの順）に読み、記録に足す。読んだ数を返す
    @discardableResult
    public func loadDirectory(_ dir: URL) -> Int {
        let files = Packages.listScripts(dir, skipTemporary: false)
        for f in files { loadPackage(f, origin: "built-in") }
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

    /// JS が返した値が Promise（then を持つもの）なら失敗を見張る。呼び出しが戻る前に失敗していれば理由を返す。
    /// 戻った後で失敗したもの（await の後・タイマーの後）はエコーに `JS error（async）: …` と出す
    func watchPromise(_ r: JSValue?) -> String? {
        guard let r, r.isObject, r.hasProperty("then"), let ctx = r.context else { return nil }
        var returned = false
        var rejected: String?
        let e = editor
        let onReject: @convention(block) (JSValue) -> Void = { err in
            let why = err.toString() ?? "?"
            if returned { e.message("JS error（async）: \(why)") } else { rejected = why }
        }
        _ = r.invokeMethod("catch", withArguments: [JSValue(object: onReject, in: ctx) as Any])
        returned = true
        return rejected
    }

    /// JS の値を nem の値にできないとき、どこが悪いかを言う（"count の 1.5（数は整数だけ）"）。できるなら nil
    static func unconvertible(_ v: Any?, at path: String) -> String? {
        switch v {
        case nil, is NSNull, is String: return nil
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() || n.doubleValue == Double(n.intValue) { return nil }
            return "\(path) の \(n)（数は整数だけ）"
        case let l as [Any]:
            for (i, x) in l.enumerated() { if let r = unconvertible(x, at: "\(path)[\(i)]") { return r } }
            return nil
        case let o as [String: Any]:
            for k in o.keys.sorted() { if let r = unconvertible(o[k], at: path.isEmpty ? k : "\(path).\(k)") { return r } }
            return nil
        default: return "\(path) の値（\(type(of: v!))）は使えません"
        }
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
                guard a.isObject, !a.isArray, case let raw as [String: Any] = a.toObject() else {
                    ctx.exception = JSValue(newErrorFromMessage: "\(n): 引数はオブジェクトで渡す", in: ctx)
                    return JSValue(undefinedIn: ctx)
                }
                guard let v = Value(any: raw), case .object(let o) = v else {
                    let why = Scripting.unconvertible(raw, at: "") ?? "値が読めません"
                    ctx.exception = JSValue(newErrorFromMessage: "\(n): 引数 \(why)", in: ctx)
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
            // 窓に出してからフックを走らせる（find-file と同じ順）
            do { _ = try e.findFile(p, display: e.switchTo) } catch { e.message("\(error)") }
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
        // 行を数えるのは作業のバッファ、ポイントもその窓のもの（ミニバッファの最中は、ミニバッファを呼んだ窓）
        fn("currentLine", { e.workingBuffer.line(of: e.workingWindow.point.position) } as @convention(block) () -> Int)
        fn("charCount", { (s: String) in s.count } as @convention(block) (String) -> Int)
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
        // モードの keys: 値はコマンド名の文字列。不正な値はどの鍵かを言って例外にする（全体を黙って捨てない）
        func modeKeys(_ name: String, _ v: Any?) -> [(String, String)]? {
            guard let v else { return [] }
            guard let d = v as? [String: Any] else { throwJS("\(name): keys はオブジェクト（キー → コマンド名）"); return nil }
            var out: [(String, String)] = []
            for k in d.keys.sorted() {
                guard let c = d[k] as? String else {
                    throwJS("\(name): keys の値はコマンド名（文字列）: \(k) = \(Value(any: d[k])?.jsonString ?? "\(d[k] ?? "?")")"); return nil
                }
                out.append((k, c))
            }
            return out
        }
        fn("defineMajorMode", { [unowned self] (spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            guard let name = o["name"] as? String else { throwJS("defineMajorMode: name が要ります"); return }
            guard let keys = modeKeys(name, o["keys"]) else { return }
            let m = MajorMode(name: name, lighter: o["lighter"] as? String ?? name, doc: o["doc"] as? String ?? "",
                              parent: o["parent"] as? String)
            for (k, v) in (o["options"] as? [String: Any]) ?? [:] { m.optionDefaults[k] = Value(any: v) ?? .null }
            for (k, c) in keys { m.keymap.bind(k, c) }
            if let el = o["electric"] as? String { m.electricChars = Set(el) }
            if let when = o["electricWhen"] as? [String: Any] {
                for (k, v) in when {
                    guard k.count == 1, let c = k.first, let p = v as? String, let r = try? NSRegularExpression(pattern: p) else {
                        throwJS("\(name): electricWhen は {1 文字: 正規表現}（\(k)）"); return
                    }
                    m.electricWhen[c] = r
                }
            }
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
            guard let keys = modeKeys(name, o["keys"]) else { return }
            let m = MinorMode(name: name, lighter: o["lighter"] as? String ?? "", doc: o["doc"] as? String ?? "")
            m.global = o["global"] as? Bool ?? false
            for (k, c) in keys { m.keymap.bind(k, c) }
            if let f = spec.objectForKeyedSubscript("toggled"), f.isObject {
                m.toggled = { [unowned self] _, _, on in _ = try self.callJS(f, [on]) }
            }
            e.defineMinorMode(m)
        } as @convention(block) (JSValue) -> Void)
        fn("addHook", { [unowned self] (name: String, id: String, f: JSValue) in
            e.addHook(name, id: id) { [unowned self] _, b in _ = try self.callJS(f, [b.name]) }
        } as @convention(block) (String, String, JSValue) -> Void)
        fn("removeHook", { (name: String, id: String) in e.removeHook(name, id: id) } as @convention(block) (String, String) -> Void)
        // 在るモード（コアのモードを含む）の色付けの規則だけを置き換える。形は defineMajorMode の syntax と同じ
        fn("setModeSyntax", { (name: String, spec: JSValue) in
            guard let syn = spec.toDictionary() as? [String: Any] else { throwJS("setModeSyntax: \(name): syntax はオブジェクト"); return }
            do { try e.setModeSyntax(name, try SyntaxRules(json: syn)) }
            catch let err as EditorError { throwJS("setModeSyntax: \(name): \(err.message)") } catch {}
        } as @convention(block) (String, JSValue) -> Void)
        // 操作一覧（<f1> t）の中身を宣言する（置き換え）。{title, intro, sections: [{title, items: [[コマンド, 説明]]}], preferredKeys: {コマンド: [キー]}}
        fn("setSurvivalCard", { (spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            var card = Editor.SurvivalCard()
            if let t = o["title"] { guard let t = t as? String else { throwJS("setSurvivalCard: title は文字列"); return }; card.title = t }
            if let t = o["intro"] { guard let t = t as? String else { throwJS("setSurvivalCard: intro は文字列"); return }; card.intro = t }
            guard let secs = o["sections"] as? [[String: Any]] else { throwJS("setSurvivalCard: sections は [{title, items}] の配列"); return }
            for sec in secs {
                guard let title = sec["title"] as? String else { throwJS("setSurvivalCard: 区分には title（文字列）が要ります"); return }
                var items: [(String, String)] = []
                for it in (sec["items"] as? [Any]) ?? [] {
                    guard let pair = it as? [Any], pair.count == 2, let c = pair[0] as? String, let d = pair[1] as? String else {
                        throwJS("setSurvivalCard: \(title): items の各項目は [コマンド, 説明]（文字列 2 つ）"); return
                    }
                    items.append((c, d))
                }
                card.sections.append((title, items))
            }
            if let pk = o["preferredKeys"] {
                guard let d = pk as? [String: Any] else { throwJS("setSurvivalCard: preferredKeys はオブジェクト（コマンド → キーの配列）"); return }
                for (c, v) in d {
                    guard let keys = v as? [String] else { throwJS("setSurvivalCard: preferredKeys の値はキー（文字列）の配列: \(c)"); return }
                    card.preferredKeys[c] = keys
                }
            }
            e.survivalCard = card
        } as @convention(block) (JSValue) -> Void)
        // 顔。fg・bg は同じ検査（0〜255・"#rrggbb"・"@名前"）、真偽の鍵は bold・italic・underline・strike
        fn("setFace", { (name: String, spec: JSValue) in
            let o = spec.toDictionary() ?? [:]
            var st = CellStyle()
            func color(_ key: String) -> (ok: Bool, c: TermColor?) {
                guard let v = o[key], !(v is NSNull) else { return (true, nil) }
                if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == Double(n.intValue),
                   (0..<256).contains(n.intValue) { return (true, .indexed(UInt8(n.intValue))) }
                if let s = v as? String, s.hasPrefix("@"), s.count > 1 { return (true, .named(String(s.dropFirst()))) }
                if let s = v as? String, s.hasPrefix("#"), s.count == 7, let x = UInt32(s.dropFirst(), radix: 16) {
                    return (true, .rgb(UInt8(x >> 16 & 0xFF), UInt8(x >> 8 & 0xFF), UInt8(x & 0xFF)))
                }
                throwJS("setFace: \(key) は 0〜255 の整数・\"#rrggbb\"・\"@名前\" のどれか（\(Value(any: v)?.jsonString ?? "\(v)")）")
                return (false, nil)
            }
            let fg = color("fg"); guard fg.ok else { return }
            let bg = color("bg"); guard bg.ok else { return }
            st.fg = fg.c ?? st.fg
            st.bg = bg.c ?? st.bg
            st.bold = o["bold"] as? Bool ?? false
            st.italic = o["italic"] as? Bool ?? false
            st.underline = o["underline"] as? Bool ?? false
            st.strike = o["strike"] as? Bool ?? false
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
                let r = f.call(withArguments: [])
                if let exc = self.lastException { self.lastException = nil; e.message("JS error（setTimeout）: \(exc.toString() ?? "?")") }
                else if let why = self.watchPromise(r) { e.message("JS error（async）: \(why)") }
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
                // async function: 返す前に失敗していればコマンドの誤り。返した後の失敗（await の後）はエコーに出す
                if let r, r.isObject, r.hasProperty("then") {
                    if let why = self.watchPromise(r) { throw EditorError("JS error（async）: \(why)") }
                    return .null
                }
                if let r, !r.isUndefined, !r.isNull, let v = Value(any: r.toObject()) { return v }
                return .null
            }
        } as @convention(block) (String, JSValue, JSValue) -> Void)

        // nem.generate・nem.cancelGenerate（js-api §3.11）。検査の 1〜5 は JS の値を見る包み（Scripting.generateJS）で済ませ、
        // 6 以降と送信は本体（editor.generateStart。NemAssist が与える）。request と応答は JSON の文字列で運ぶ（arguments の小数をそのまま通すため）。
        // 完了は本体が main で cb(ok, JSON の文字列) を呼ぶ。終わったら描き直す
        let genNative: @convention(block) (String, JSValue) -> Void = { json, cb in
            guard let start = e.generateStart else { throwJS("未実装: generate"); return }
            do {
                try start(json) { ok, payload in
                    _ = cb.call(withArguments: [ok, payload])
                }
            } catch let err as EditorError { throwJS(err.message) } catch { throwJS("\(error)") }
        }
        let cancelNative: @convention(block) (String) -> Int = { tag in e.generateCancel?(tag) ?? 0 }
        context.evaluateScript(Scripting.generateJS)?.call(withArguments: [nem, genNative, cancelNative])
        // パッケージ（js-api §3.12）: 読み込みの記録と機能の版は本体が持ち、JS は問い合わせるだけ。鍵の順を保つので JSON の文字列で運ぶ
        let packagesNative: @convention(block) () -> String = { "[" + e.packages.map(Packages.json).joined(separator: ",") + "]" }
        let featuresNative: @convention(block) () -> String = { Packages.featuresJSON() }
        context.evaluateScript("""
        (function (nem, packages, features, spec) {
          nem.packages = function packages_() { return JSON.parse(packages()); };
          nem.features = function features_() { return JSON.parse(features()); };
          Object.defineProperty(nem, "specVersion", {get: function () { return spec; }, set: function () {}, enumerable: true, configurable: false});
        })
        """)?.call(withArguments: [nem, packagesNative, featuresNative, Packages.specVersion])

        // OS の名前（値のプロパティ。書き換えられない）
        nem.defineProperty("platform", descriptor: [JSPropertyDescriptorValueKey: platform,
                                                    JSPropertyDescriptorWritableKey: false,
                                                    JSPropertyDescriptorEnumerableKey: true,
                                                    JSPropertyDescriptorConfigurableKey: false])
        context.setObject(nem, forKeyedSubscript: "nem" as NSString)
        // 旧い名前（ne）の口も当面は同じものを指す（名前を変える前に書いた ~/.nem/*.js がそのまま動くように）
        context.setObject(nem, forKeyedSubscript: "ne" as NSString)
        // console.log はエコー領域へ（Node の癖で書かれても困らないように）
        context.evaluateScript("var console = {log: function(){ nem.message(Array.prototype.join.call(arguments, ' ')); }, error: function(){ nem.message(Array.prototype.join.call(arguments, ' ')); }};")
    }

    /// nem.generate の包み（nem.win の js/worker.js の genPrepare と同じ検査・同じ文言）。(nem, native, nativeCancel) を受ける関数
    static let generateJS = #"""
    (function (nem, native, nativeCancel) {
      var isArr = Array.isArray, toStr = Object.prototype.toString, keysOf = Object.keys;
      var GEN_KEYS = ["provider", "model", "system", "messages", "tools", "maxTokens", "tag"];
      function gerr(m) { return new Error("generate: " + m); }
      function jshow(v) { try { var s = JSON.stringify(v); return s === undefined ? String(v) : s; } catch (e) { return String(v); } }
      function isPlainObj(v) { return v !== null && typeof v === "object" && !isArr(v) && toStr.call(v) !== "[object Date]"; }
      function genJson(v, path) {   // toolCalls[].arguments の中身: JSON にできる値だけ（小数はそのまま）
        if (v === null || typeof v === "string" || typeof v === "boolean") return v;
        if (typeof v === "number") { if (!isFinite(v)) throw gerr(path + " に JSON にできない数があります"); return v; }
        if (isArr(v)) return v.map(function (x, i) { return x === undefined ? null : genJson(x, path + "[" + i + "]"); });
        if (isPlainObj(v)) {
          var o = {};
          keysOf(v).forEach(function (k) { if (v[k] !== undefined) o[k] = genJson(v[k], path + "." + k); });
          return o;
        }
        throw gerr(path + " に JSON にできない値があります（" + typeof v + "）");
      }
      function genPrepare(req) {
        if (!isPlainObj(req)) throw gerr("引数はオブジェクトで渡す");
        var ks = keysOf(req).filter(function (k) { return req[k] !== undefined && req[k] !== null; });   // null は渡さないと同じ
        ks.forEach(function (k) { if (GEN_KEYS.indexOf(k) < 0) throw gerr("知らない引数 " + k); });
        ks.forEach(function (k) {
          var v = req[k];
          var want = k === "messages" || k === "tools" ? "array" : k === "maxTokens" ? "integer" : "string";
          var good = want === "array" ? isArr(v) : want === "integer" ? (typeof v === "number" && Number.isInteger(v)) : typeof v === "string";
          if (!good) throw gerr("引数 " + k + " は " + want + " です（" + jshow(v) + "）");
        });
        if (req.tools) req.tools.forEach(function (t) { if (typeof t !== "string") throw gerr("引数 tools は string の array です（" + jshow(req.tools) + "）"); });
        var ms = req.messages;
        if (ms === undefined || ms === null) throw gerr("引数 messages が要ります");
        if (ms.length === 0) throw gerr("messages が空です");
        var out = [];
        for (var i = 0; i < ms.length; i++) {
          var m = ms[i], pre = "messages[" + i + "] ";
          if (!isPlainObj(m)) throw gerr(pre + "は object です");
          if (m.role !== "user" && m.role !== "assistant" && m.role !== "tool") throw gerr(pre + "role は user・assistant・tool のどれかです");
          if (typeof m.content !== "string") throw gerr(pre + "content は文字列です");
          var o = {role: m.role, content: m.content};
          if (m.role === "assistant" && m.toolCalls !== undefined && m.toolCalls !== null) {
            if (!isArr(m.toolCalls)) throw gerr(pre + "toolCalls は {id, name, arguments} の配列です");
            o.toolCalls = m.toolCalls.map(function (c) {
              if (!isPlainObj(c) || typeof c.id !== "string" || typeof c.name !== "string" || !isPlainObj(c.arguments))
                throw gerr(pre + "toolCalls は {id, name, arguments} の配列です");
              return {id: c.id, name: c.name, arguments: genJson(c.arguments, "messages[" + i + "].toolCalls[].arguments")};
            });
          }
          if (m.role === "tool") {
            if (typeof m.toolCallId !== "string" || typeof m.name !== "string" || m.toolCallId === "" || m.name === "")
              throw gerr(pre + "tool には toolCallId と name が要ります");
            o.toolCallId = m.toolCallId;
            o.name = m.name;
            if (m.isError === true) o.isError = true;
          }
          out.push(o);
        }
        if (out[out.length - 1].role === "assistant") throw gerr("messages の最後は assistant にできません");
        var r = {messages: out};
        ["provider", "model", "system", "tools", "maxTokens", "tag"].forEach(function (k) { if (req[k] !== undefined && req[k] !== null) r[k] = req[k]; });
        return r;
      }
      // 失敗は Promise の棄却だけ（引数の誤りも、呼んだ時点で棄却済みの Promise）
      nem.generate = function generate(req) {
        var json;
        try { json = JSON.stringify(genPrepare(req)); } catch (e) { return Promise.reject(e); }
        return new Promise(function (resolve, reject) {
          native(json, function (ok, payload) {
            var o = JSON.parse(payload);
            if (ok) { resolve(o); return; }
            var err = new Error(o.message);
            if (o.cancelled) err.cancelled = true;
            reject(err);
          });
        });
      };
      // tag の付いた走っている生成をすべて取り消し、件数を返す（tag の省略で「全部」にはしない）
      nem.cancelGenerate = function cancelGenerate(tag) {
        if (typeof tag !== "string") throw new Error("cancelGenerate: tag が要ります");
        return nativeCancel(tag);
      };
    })
    """#
}
