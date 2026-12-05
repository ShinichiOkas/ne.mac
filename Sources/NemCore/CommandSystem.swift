import Foundation

/// 対話で呼ばれたときに引数を集める処理。前置引数（C-u）を受け取り、集め終えたら続きを呼ぶ。
/// ミニバッファで尋ねる場合、続きは後で（RET のとき）呼ばれる。
public typealias Interactive = (Editor, _ prefix: Int?, _ proceed: @escaping ([String: Value]) -> Void) -> Void

/// コマンド。キー・M-x・JS・マクロ・LLM のツールコールは、すべてこれを名前で呼ぶ（AD-1・AD-2）。
public struct Command {
    public let name: String
    public let doc: String
    public let params: [Param]
    /// 戻り値の説明（空なら戻り値なし）
    public let returns: String
    /// 明示的な戻り値の型（JS の defineCommand {returnType} など。nil なら returnTypes テーブルか既定規則）
    public let explicitReturnType: String?
    public let implemented: Bool
    /// キーボードマクロに記録するか（記録・ミニバッファ操作・前置引数などは記録しない）
    public let recordable: Bool
    public let interactive: Interactive?
    public let body: (Editor, Args) throws -> Value
}

extension Editor {
    // MARK: - 定義

    /// 引数の宣言を持つコマンドを定義する
    public func define(_ name: String, doc: String, params: [Param] = [], returns: String = "",
                       returnType: String? = nil,
                       recordable: Bool = true, interactive: Interactive? = nil,
                       _ body: @escaping (Editor, Args) throws -> Value) {
        commands[name] = Command(name: name, doc: doc, params: params, returns: returns,
                                 explicitReturnType: returnType, implemented: true,
                                 recordable: recordable, interactive: interactive, body: body)
    }

    /// 引数も戻り値も無いコマンドを定義する（JS などからの簡易版）
    public func defineCommand(_ name: String, doc: String = "", implemented: Bool = true,
                              _ run: @escaping (Editor) -> Void) {
        commands[name] = Command(name: name, doc: doc, params: [], returns: "",
                                 explicitReturnType: nil, implemented: implemented,
                                 recordable: true, interactive: nil, body: { e, _ in run(e); return .null })
    }

    /// 骨格だけ用意して「未実装」と答えるコマンド
    func defineUnimplemented(_ name: String, doc: String = "") {
        commands[name] = Command(name: name, doc: doc.isEmpty ? "未実装" : doc, params: [], returns: "",
                                 explicitReturnType: nil, implemented: false, recordable: false, interactive: nil,
                                 body: { e, _ in throw EditorError("未実装: \(name)") })
    }

    // MARK: - 実行

    /// 構造化して呼ぶ（ツールコール・マクロの再生・JS）。対話はしない。誤りは投げる。
    @discardableResult
    public func call(_ name: String, _ args: [String: Value] = [:]) throws -> Value {
        guard let c = commands[name] else { throw EditorError("\(name) は定義されていません") }
        return try execute(c, validate(c, args), interactive: false)
    }

    @discardableResult
    public func call(_ inv: Invocation) throws -> Value { try call(inv.name, inv.args) }

    /// 非同期に結果を返すコマンド（pattern 付き grep・sleep-for・それらを包む call-command）は主スレッドを止めず応答を保留して返す（S-29）。
    /// それ以外は同期に実行してすぐ completion を呼ぶ。
    public func callAsync(_ name: String, _ args: [String: Value] = [:], completion: @escaping (Result<Value, Error>) -> Void) {
        guard let c = commands[name] else { completion(.failure(EditorError("\(name) は定義されていません"))); return }
        if !c.implemented { completion(.failure(EditorError("未実装: \(c.name)"))); return }
        let validated: Args
        do { validated = try validate(c, args) }
        catch { completion(.failure(error)); return }

        if name == "call-command" {
            let innerName = validated.string("name")
            var innerArgs: [String: Value] = [:]
            if case .object(let o)? = validated["args"] { innerArgs = o }
            callAsync(innerName, innerArgs, completion: completion)
            return
        }
        if name == "grep", validated["pattern"] != nil {
            onCommandEntered?(c.name)
            startAsyncGrep(args: validated, completion: completion)
            return
        }
        if name == "sleep-for" {
            onCommandEntered?(c.name)
            let s = Double(max(0, min(10, validated["seconds"]?.intValue ?? 1)))
            DispatchQueue.main.asyncAfter(deadline: .now() + s) {
                completion(.success(.null))
            }
            return
        }
        do {
            let v = try execute(c, validated, interactive: false)
            completion(.success(v))
        } catch {
            completion(.failure(error))
        }
    }

    /// マクロの再生: 構造化して呼ぶが、本体には対話で呼ばれたように見せる（calledInteractively）
    func callReplaying(_ inv: Invocation) throws {
        guard let c = commands[inv.name] else { throw EditorError("\(inv.name) は定義されていません") }
        _ = try execute(c, validate(c, inv.args), interactive: false, called: true)
    }

    /// 対話で呼ぶ（キー・M-x）。前置引数を使い、足りない引数はミニバッファで集める。
    public func run(_ name: String) {
        let prefix = consumePrefix(for: name)
        run(name, prefix: prefix)
    }

    /// 引数を決めて対話の経路で実行する（記録の口を通る。端末へのキーなど）
    public func run(_ name: String, args: [String: Value]) {
        guard let c = commands[name] else { signal(EditorError("\(name) は定義されていません")); return }
        do { _ = try execute(c, validate(c, args), interactive: true) }
        catch let e as EditorError { signal(e) }
        catch { signal(EditorError("\(error)")) }
    }

    public func run(_ name: String, prefix: Int?) {
        guard let c = commands[name] else {
            signal(EditorError("\(name) は定義されていません")); return
        }
        let proceed: ([String: Value]) -> Void = { [weak self] raw in
            guard let self else { return }
            let runNow: () -> Void = { [weak self] in
                guard let self else { return }
                do { _ = try self.execute(c, self.validate(c, raw), interactive: true) }
                catch let e as EditorError { self.signal(e) }
                catch { self.signal(EditorError("\(error)")) }
            }
            let b = self.currentBuffer
            if Editor.modifyingCommands.contains(c.name) && !b.readOnly && !self.executingMacro
                && !(self.minibufferActive && self.selectedWindow === self.minibufferWindow) {
                if self.askSupersessionIfNeeded(for: b, retry: runNow) { return }
            }
            runNow()
        }
        if let collect = c.interactive {
            collect(self, prefix, proceed)
            return
        }
        var raw: [String: Value] = [:]
        if let p = prefix, c.params.contains(where: { $0.name == "count" }) { raw["count"] = .int(p) }
        if name == "self-insert-command" { raw["text"] = .string(pendingInsert) }
        if let missing = c.params.first(where: { $0.required && raw[$0.name] == nil }) {
            signal(EditorError("\(name): 引数 \(missing.name) が要ります（対話では集められません）")); return
        }
        proceed(raw)
    }

    /// 引数を宣言と照らし合わせ、省略時の値を補う
    func validate(_ c: Command, _ raw: [String: Value]) throws -> Args {
        for k in raw.keys where !c.params.contains(where: { $0.name == k }) {
            throw EditorError("\(c.name): 知らない引数 \(k)")
        }
        var out: [String: Value] = [:]
        for p in c.params {
            if let v = raw[p.name], v != .null {
                guard p.type.accepts(v) else {
                    throw EditorError("\(c.name): 引数 \(p.name) は \(p.type.rawValue) です（\(v.jsonString)）")
                }
                out[p.name] = v
            } else if let d = p.defaultValue {
                if d != .null { out[p.name] = d }
            } else {
                throw EditorError("\(c.name): 引数 \(p.name) が要ります")
            }
        }
        return Args(out)
    }

    /// 本体を実行する（取り消しの区切り・領域の解除・記録の口を通す）。
    /// called: 「対話で呼ばれた」と本体に見せるか（calledInteractively。省略で interactive と同じ。マクロの再生は true）
    func execute(_ c: Command, _ args: Args, interactive: Bool, called: Bool? = nil) throws -> Value {
        try perform(c, args, interactive: interactive, called: called) { try c.body(self, args) }
    }

    /// コマンドとしての前後の処理（読み取り専用の検査・取り消しの区切り・記録・直前のコマンド）を通して body を走らせる。
    /// 対話の query-replace の始まりのように、本体を別の形で走らせるものもここを通す
    func perform(_ c: Command, _ args: Args, interactive: Bool, called: Bool? = nil, record shouldRecord: Bool = true,
                 _ body: () throws -> Value) throws -> Value {
        if !c.implemented { throw EditorError("未実装: \(c.name)") }
        onCommandEntered?(c.name)
        let b = currentBuffer
        if b.readOnly && Editor.modifyingCommands.contains(c.name) {
            throw EditorError("Buffer is read-only: \(b.name)")
        }
        if (!interactive || executingMacro) && Editor.modifyingCommands.contains(c.name) {
            try checkSupersessionForModify(b)
        }
        // 連続する文字入力・削除は 1 つの取り消し単位にまとめる（Emacs の amalgamating。20 コマンドごと・S-90 項目 4）
        let amalgamating = ["self-insert-command", "delete-char", "delete-backward-char"]
        // 外（MCP・JS・ツール）から読むだけのコマンドを呼んでも、利用者の操作のつながり
        // （kill の結合・連続入力の取り消し単位・C-n の桁・yank-pop）を切らない。
        // ただしマクロの再生（called == true）は直前のコマンドを変える（S-90 項目 6）
        let isInteractiveOrReplay = interactive || (called == true)
        let quiet = !isInteractiveOrReplay && !c.recordable && !Editor.modifyingCommands.contains(c.name)
        if !quiet {
            if amalgamating.contains(c.name) && lastCommand == c.name && amalgamateCount < 20 {
                amalgamateCount += 1
            } else {
                b.undoBoundary()
                amalgamateCount = amalgamating.contains(c.name) ? 1 : 0
            }
        }
        // マクロの記録口: 対話で呼ばれた、記録してよいコマンドの、いちばん外側の呼び出しだけ
        let observe = shouldRecord && interactive && c.recordable && recordableDepth == 0 && !minibufferActive
        let macroCountBefore = definingMacro?.count
        // 記録には、既定値のままの引数を入れない（マクロの中身を読みやすく・AI のツールコールと同じ形に）
        if observe {
            let given = args.values.filter { k, v in c.params.first { $0.name == k }?.defaultValue != v }
            record(Invocation(c.name, given))
        }
        if c.recordable { recordableDepth += 1 }
        defer { if c.recordable { recordableDepth -= 1 } }

        let saved = thisCommand
        thisCommand = c.name
        defer { thisCommand = saved }
        let savedCalled = calledInteractively
        calledInteractively = called ?? interactive
        defer { calledInteractively = savedCalled }
        let tickBefore = b.changeTick
        // 読み取り専用の見張り（2026-11-29）: 名前の一覧に頼らず、本体が読み取り専用のバッファを書き換えたら
        // 書き換えを戻して誤りにする（JS のコマンド・yank-pop・fill-paragraph なども漏れない）。
        // 入れ子の内側で破ったときは内側が戻す。外側が控えを持っていればそれは外側のもの
        let outerSnapshot = b.readOnlySnapshot != nil
        b.readOnlyGuardDepth += 1
        let result: Value
        do {
            result = try body()
        } catch {
            b.readOnlyGuardDepth -= 1
            // 誤りで終わったマクロのコマンドは記録に残さず定義も終える（commands §9.4・S-90 項目 5・Emacs の Fcancel_kbd_macro_events + end_kbd_macro）
            if interactive && definingMacro != nil && !(minibufferActive && selectedWindow === minibufferWindow) {
                if let before = macroCountBefore, let cur = definingMacro {
                    let kept = Array(cur.prefix(before))
                    if !kept.isEmpty { lastMacro = kept }
                }
                definingMacro = nil
            }
            if !outerSnapshot && b.readOnlySnapshot != nil {
                b.restoreReadOnlySnapshot()
                throw EditorError("Buffer is read-only: \(b.name)")
            }
            throw error
        }
        b.readOnlyGuardDepth -= 1
        if !outerSnapshot && b.readOnlySnapshot != nil {
            b.restoreReadOnlySnapshot()
            throw EditorError("Buffer is read-only: \(b.name)")
        }
        // バッファを書き換えたら領域の強調をやめる（transient-mark-mode。JS のコマンドも）
        if b.changeTick != tickBefore && b.terminal == nil && !["set-mark-command", "exchange-point-and-mark", "mouse-drag-and-drop-region", "mouse-set-region"].contains(c.name) {
            b.markActive = false
        }
        // 編集したら領域の強調をやめる（transient-mark-mode）
        if ["self-insert-command", "newline", "delete-char", "delete-backward-char", "yank", "insert",
            "kill-line", "kill-word", "backward-kill-word", "undo", "open-line", "delete-region"].contains(c.name) {
            b.markActive = false
        }
        if (saved == nil || (called == true && executingMacro)) && !quiet && !["keyboard-quit", "universal-argument", "universal-argument-more", "digit-argument", "negative-argument"].contains(c.name) {
            lastCommand = c.name
        }
        return result
    }

    /// 記録の口から直接流す（インクリメンタル検索の結果など、コマンドを経ない操作）
    func emit(_ inv: Invocation) {
        if recordableDepth == 0 && !minibufferActive { record(inv) }
    }

    // MARK: - 前置引数（C-u）

    /// 前置引数を集めている途中か
    public var prefixPending: Bool { prefixState != nil }

    func consumePrefix(for name: String) -> Int? {
        if ["universal-argument", "universal-argument-more", "digit-argument", "negative-argument"].contains(name) { return nil }
        _ = popKeyState(named: "universal-argument")
        guard let s = prefixState else {
            lastConsumedPrefixState = nil
            return nil
        }
        lastConsumedPrefixState = s
        prefixState = nil
        if s.digits == "-" { return -1 }
        if !s.digits.isEmpty { return Int(s.digits) }
        return Int(pow(4.0, Double(s.universal)))
    }

    var prefixEcho: String {
        guard let s = prefixState else { return "" }
        return s.digits.isEmpty ? Array(repeating: "C-u", count: max(1, s.universal)).joined(separator: " ") + "-"
                                : "C-u \(s.digits)-"
    }

    // MARK: - ツールの宣言

    /// 名前でコマンドを構造化して呼ぶコマンド（AI のツールの一覧に無いコマンドもこれで呼べる）
    func registerCallCommand() {
        define("call-command", doc: "名前 name のコマンドを引数 args で呼び、戻り値を返す（ツールの一覧に無いコマンドを呼ぶとき）",
               params: [Param("name", .string, "コマンド名"), Param("args", .object, "引数（コマンドの宣言どおり）", default: .object([:]))],
               returns: "コマンドの戻り値", recordable: false) { e, a in
            let n = a.string("name")
            guard n != "call-command" else { throw EditorError("call-command は入れ子にできません") }
            guard let c = e.commands[n] else { throw EditorError("\(n) は定義されていません（M-x apropos-command で探す）") }
            guard c.implemented else { throw EditorError("未実装: \(n)") }
            var args: [String: Value] = [:]
            if case .object(let o)? = a["args"] { args = o }
            return try e.call(n, args)
        }
        define("load-file", doc: "JavaScript のファイルを nem に読み込む（拡張。誤りがあれば投げる）",
               params: [Param("path", .string, "ファイルのパス（ホームの省略記法可・相対ならいまのディレクトリから）")], returns: "ok",
               interactive: { e, _, proceed in
                   e.readString("Load file: ", initial: (e.workingBuffer.defaultDirectory as NSString).abbreviatingWithTildeInPath + "/",
                                completion: .files(relativeTo: e.workingBuffer.defaultDirectory)) { proceed(["path": .string($0)]) }
               }) { e, a in
            guard let h = e.loadFileHandler else { throw EditorError("未実装: load-file（拡張言語が無い）") }
            let p = e.expandPath(a.string("path"))
            guard FileManager.default.fileExists(atPath: p) else { throw EditorError("ファイルがありません: \(p)") }
            if let err = h(p) { throw EditorError(err) }
            e.message("Loaded \((p as NSString).abbreviatingWithTildeInPath)")
            return .string("ok")
        }
        define("erase-buffer", doc: "いまのバッファを空にする") { e, _ in
            let b = e.currentBuffer
            if b.readOnly { throw EditorError("Buffer is read-only: \(b.name)") }
            b.delete(0..<b.count); return .null
        }
    }

    /// 全コマンドの宣言（LLM のツール定義にそのまま使える形）
    public func commandSchemas(includeUnimplemented: Bool = false) -> Value {
        .list(commands.values.sorted { $0.name < $1.name }
            .filter { includeUnimplemented || $0.implemented }
            .map(schema))
    }

    public func schema(_ c: Command) -> Value {
        var props: [String: Value] = [:]
        for p in c.params {
            var o: [String: Value] = ["description": .string(p.doc)]
            if p.type != .any { o["type"] = .string(p.type.rawValue) }
            if let d = p.defaultValue, d != .null { o["default"] = d }
            props[p.name] = .object(o)
        }
        var desc = c.doc
        if !c.returns.isEmpty { desc += "\n戻り値: \(c.returns)" }
        return .object([
            "name": .string(c.name),
            "description": .string(desc),
            "input_schema": .object([
                "type": "object",
                "properties": .object(props),
                "required": .list(c.params.filter(\.required).map { .string($0.name) }),
            ]),
        ])
    }
}

extension Editor {
    /// 戻り値の型（機械で読める形。docs/spec/commands.md「戻り値の型」）。
    /// integer・string・boolean・array・object・any・null と、その「|」つなぎ（例 "object|null"）。
    /// ここに無いコマンドは、returns の説明が空なら "null"、あれば "any"
    public static let returnTypes: [String: String] = [
        "ai": "boolean", "ai-status": "object", "apply-patch": "string", "apropos-command": "array",
        "buffer-info": "object", "buffer-lines": "string", "buffer-list": "array", "buffer-name": "string",
        "buffer-string": "string", "buffer-substring": "string", "call-command": "any", "cd": "string",
        "compile": "object", "completing-read-candidates": "array", "create-file": "string", "current-message": "string",
        "delete-region": "string", "describe-coding-system": "object", "describe-command": "string", "dired": "string",
        "dired-do-flagged-delete": "integer", "dired-list": "object", "dired-other-frame": "string", "dired-other-window": "string",
        "display-buffer": "string",
        "end-kbd-macro": "integer", "eval-expression": "string", "find-file": "string", "find-file-other-frame": "string",
        "find-file-other-window": "string", "find-file-read-only-other-window": "string",
        "frame-list": "array", "get-option": "any", "goto-char": "integer", "goto-line": "integer", "grep": "string|null",
        "insert": "integer", "kbd-macro-contents": "array", "kill-buffer-and-window": "boolean", "list-kbd-macros": "object", "list-options": "array",
        "llm-select-provider": "string", "llm-set-model": "string", "load-file": "string", "make-frame": "integer",
        "minibuffer-history": "array", "mode-info": "object", "point": "integer", "preview-buffer": "boolean",
        "project-info": "object|null", "pwd": "string", "query-replace": "integer", "query-replace-regexp": "integer",
        "re-search-backward": "integer", "re-search-forward": "integer", "region": "object|null", "replace-text": "string",
        "save-options": "string", "search-backward": "integer", "search-forward": "integer", "search-lines": "string",
        "shell": "string", "shell-command": "object|string", "shell-command-on-region": "object",
        "switch-to-buffer": "string", "switch-to-buffer-other-frame": "string", "switch-to-buffer-other-window": "string", "terminal": "string",
        "terminal-mouse": "boolean", "terminal-screen": "object", "where-is": "string|null", "window-list": "array",
        "buffer-menu-this-window": "string", "version": "string",
        "package-user-directory": "string", "set-buffer-modified-p": "boolean",
    ]

    /// コマンドの戻り値の型（明示指定 → returnTypes → 既定の規則）
    public func returnType(of c: Command) -> String {
        c.explicitReturnType ?? Editor.returnTypes[c.name] ?? (c.returns.isEmpty ? "null" : "any")
    }

    /// 値が戻り値の型に合うか
    public static func value(_ v: Value, matches type: String) -> Bool {
        type.split(separator: "|").contains { t in
            switch (t, v) {
            case ("any", _), ("null", .null), ("integer", .int), ("string", .string), ("boolean", .bool),
                 ("array", .list), ("object", .object): return true
            default: return false
            }
        }
    }
}

extension Editor {
    /// バッファを書き換えるコマンド（読み取り専用のバッファでは拒む）
    static let modifyingCommands: Set<String> = [
        "self-insert-command", "insert", "newline", "open-line", "indent-for-tab-command", "delete-char",
        "delete-backward-char", "delete-region", "kill-line", "kill-word", "backward-kill-word", "kill-region",
        "undo", "llm", "query-replace", "query-replace-regexp", "yank-pop", "insert-register", "fill-paragraph",
        "comment-line", "comment-dwim", "dabbrev-expand", "erase-buffer",
    ]
}

struct PrefixState {
    var universal = 1
    var digits = ""
    /// 生の C-u 1 回だけ（Emacs の (equal arg '(4))）
    var isRawSingleUniversal: Bool { universal == 1 && digits.isEmpty }
}
