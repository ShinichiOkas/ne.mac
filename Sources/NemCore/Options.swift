import Foundation

/// 設定項目（Emacs の defcustom・AD-5 の界面 1）。登録簿と値の解決はコア、宣言と値は JS からも
public struct Option {
    public enum Scope: String {
        /// エディタ全体で 1 つ
        case global
        /// バッファごとに上書きできる（モードの既定・set-option の local）
        case buffer
    }
    public let name: String
    public let type: ValueType
    public let defaultValue: Value
    public let doc: String
    public let scope: Scope
    public let group: String

    public init(_ name: String, _ type: ValueType, default d: Value, doc: String,
                scope: Scope = .global, group: String = "editing") {
        self.name = name; self.type = type; defaultValue = d; self.doc = doc; self.scope = scope; self.group = group
    }
}

extension Editor {
    // MARK: - 登録と値

    /// 設定項目を登録する（同じ名前は宣言を置き換え、設定済みの値は残す）
    public func defineOption(_ o: Option) throws {
        guard o.type.accepts(o.defaultValue) else {
            throw EditorError("\(o.name): 既定値 \(o.defaultValue.jsonString) は \(o.type.rawValue) ではありません")
        }
        options[o.name] = o
        // 宣言より前に入っていた値（custom.json の、まだ宣言されていなかった項目など）は、ここで型を検める
        if let v = globalOptions[o.name], !o.type.accepts(v) {
            globalOptions[o.name] = nil
            savedOptions[o.name] = nil
            let note = "\(o.name)（\(v.jsonString) は \(o.type.rawValue) ではない）"
            droppedOptionValues.append(note)
            message("型の合わない設定の値を捨てました: \(note)")
        }
        for b in buffers { if let v = b.localOptions[o.name], !o.type.accepts(v) { b.localOptions[o.name] = nil } }
    }

    func requireOption(_ name: String) throws -> Option {
        guard let o = options[name] else { throw EditorError("設定項目がありません: \(name)") }
        return o
    }

    /// 値を引く（バッファごとの値 → 全体の値 → 既定値）
    public func option(_ name: String, in buffer: Buffer? = nil) -> Value {
        guard let o = options[name] else { return .null }
        let b = buffer ?? workingBuffer
        if o.scope == .buffer, let v = b.localOptions[name] { return v }
        return globalOptions[name] ?? o.defaultValue
    }

    public func intOption(_ name: String, in b: Buffer? = nil) -> Int? { option(name, in: b).intValue }
    public func boolOption(_ name: String, in b: Buffer? = nil) -> Bool { option(name, in: b).boolValue ?? false }
    public func stringOption(_ name: String, in b: Buffer? = nil) -> String? { option(name, in: b).stringValue }

    /// 値を設定する。local なら（バッファごとの項目だけ）いまのバッファにだけ効かせる
    public func setOption(_ name: String, _ v: Value, local: Bool = false, buffer: Buffer? = nil) throws {
        let o = try requireOption(name)
        guard o.type.accepts(v) else {
            throw EditorError("\(name) は \(o.type.rawValue) です（\(v.jsonString)）")
        }
        if local {
            guard o.scope == .buffer else { throw EditorError("\(name) はバッファごとに設定できません") }
            (buffer ?? workingBuffer).localOptions[name] = v
        } else {
            globalOptions[name] = v
        }
        optionChanged?(name)
    }

    /// 文字列から型に合わせて値を読む（M-x set-option の入力）
    func parseOptionValue(_ s: String, for o: Option) throws -> Value {
        let t = s.trimmingCharacters(in: .whitespaces)
        switch o.type {
        case .int:
            guard let n = Int(t) else { throw EditorError("\(o.name) は整数です: \(t)") }
            return .int(n)
        case .bool:
            switch t.lowercased() {
            case "t", "true", "yes", "on", "1": return .bool(true)
            case "nil", "false", "no", "off", "0": return .bool(false)
            default: throw EditorError("\(o.name) は真偽値です（t / nil）: \(t)")
            }
        case .string: return .string(s)
        default:
            guard let d = t.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d, options: .fragmentsAllowed),
                  let v = Value(any: j) else { throw EditorError("\(o.name) は JSON で書きます: \(t)") }
            return v
        }
    }

    // MARK: - 保存（customize の書き先）

    /// 全体の値のうち既定値と違うものを JSON で書く（customize の画面が書く。手書きの init.js は後から読んで上書きする）
    public func saveCustomOptions(to url: URL) throws {
        if let r = customFileRefusal { throw EditorError(r) }
        // 読めないファイルは上書きしない（利用者の中身を失わない。nem.win と同じ文言。S-30）
        if unreadableCustomFile?.standardizedFileURL == url.standardizedFileURL {
            throw EditorError("custom.json に書けません: 起動のときに読めなかったので上書きしません（直して nem を起動し直す）")
        }
        if case .unreadable = Editor.readCustomFile(url) {
            throw EditorError("custom.json に書けません: いまのファイルが読めないので上書きしません")
        }
        var out: [String: Value] = [:]
        for (k, v) in globalOptions where options[k].map({ $0.defaultValue != v }) ?? true { out[k] = v }
        // 顔は既定と違うものだけ "@faces" に
        var faces: [String: Value] = [:]
        for (n, st) in Faces.table where Faces.builtin[n] != st { faces[n] = Editor.faceValue(st) }
        if !faces.isEmpty { out["@faces"] = .object(faces) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Value.object(out).jsonString.write(to: url, atomically: true, encoding: .utf8)
        savedOptions = out.filter { !$0.key.hasPrefix("@") }
        savedFaces = Faces.table.filter { Faces.builtin[$0.key] != $0.value }
    }

    /// 保存した値を読む（知らない項目は取っておき、後で登録されたときに効く）
    @discardableResult
    public func loadCustomOptions(from url: URL) -> [String] {
        let o: [String: Value]
        switch Editor.readCustomFile(url) {
        case .missing: return []
        case .unreadable: unreadableCustomFile = url; return []
        case .object(let x): o = x
        }
        var errors: [String] = []
        for (k, v) in o where !k.hasPrefix("@") {
            if let opt = options[k], !opt.type.accepts(v) { errors.append(k); continue }
            globalOptions[k] = v
            savedOptions[k] = v
            optionChanged?(k)
        }
        if case .object(let faces)? = o["@faces"] {
            for (n, v) in faces {
                guard let st = Editor.faceStyle(v) else { errors.append("@faces.\(n)"); continue }
                if facesLoaded {
                    setFace(n, st)
                    savedFaces[n] = st
                } else {
                    pendingCustomFaces[n] = st
                }
            }
        }
        return errors
    }

    /// faces.js の直後に custom.json の @faces を当てる（js-api §5・S-92 8b）
    public func applyPendingCustomFaces() {
        facesLoaded = true
        for (n, st) in pendingCustomFaces {
            setFace(n, st)
            savedFaces[n] = st
        }
        pendingCustomFaces.removeAll()
    }

    enum CustomFileContent { case missing, unreadable, object([String: Value]) }

    /// custom.json を読む。無ければ missing。UTF-8 の JSON のオブジェクトでなければ unreadable（先頭の BOM は読み飛ばし、空白だけは空のオブジェクト）
    static func readCustomFile(_ url: URL) -> CustomFileContent {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard var d = try? Data(contentsOf: url) else { return .unreadable }
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3) }
        guard let text = String(data: d, encoding: .utf8) else { return .unreadable }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .object([:]) }
        guard let j = try? JSONSerialization.jsonObject(with: Data(text.utf8)), case .object(let o)? = Value(any: j) else { return .unreadable }
        return .object(o)
    }

    // MARK: - コマンド

    func optionValue(_ o: Option, _ b: Buffer) -> Value {
        .object(["name": .string(o.name), "type": .string(o.type.rawValue), "value": option(o.name, in: b),
                 "default": o.defaultValue, "doc": .string(o.doc), "scope": .string(o.scope.rawValue),
                 "group": .string(o.group), "local": .bool(b.localOptions[o.name] != nil)])
    }

    func registerOptionCommands() {
        // nem.generate（js-api §3.11）。宣言はコア（同梱の JS が撃つ瞬間にも在るように）
        try? defineOption(Option("js-generate", .bool, default: .bool(true),
                                 doc: "JS の nem.generate（LLM を 1 回呼ぶ）を許す。nil なら棄却する。送るたびにエコーと *Generate* に出る", group: "ai"))
        define("save-options", doc: "設定（全体の値のうち既定と違うもの）を custom ファイル（状態の置き場の custom.json）に保存する",
               returns: "保存したパス") { e, _ in
            guard let url = e.customFile else { throw EditorError("custom ファイルの場所が決まっていません") }
            try e.saveCustomOptions(to: url)
            e.message("Wrote \(url.path)"); return .string(url.path)
        }
        let name = Param("name", .string, "設定項目の名前")
        let optionNames: (Editor) -> CompletionTable = { e in
            CompletionTable(candidates: { [unowned e] _ in Array(e.options.keys) }, spaceCompletes: true, requireMatch: true)
                .with { $0.history = "option"; $0.asciiOnly = true }
        }
        define("set-option", doc: "設定項目 name に value を設定する（local: いまのバッファにだけ）",
               params: [name, Param("value", .any, "値（項目の型に合わせる）"),
                        Param("local", .bool, "いまのバッファにだけ効かせる（バッファごとの項目）", default: .bool(false))],
               interactive: { e, prefix, proceed in
                   e.readString("Set option: ", completion: optionNames(e)) { n in
                       guard let o = e.options[n] else { e.signal(EditorError("設定項目がありません: \(n)")); return }
                       let cur = e.option(n).description
                       e.readString("Set \(n) to (\(o.type.rawValue), now \(cur)): ") { s in
                           do {
                               var a: [String: Value] = ["name": .string(n), "value": try e.parseOptionValue(s, for: o)]
                               if prefix != nil { a["local"] = .bool(true) }
                               proceed(a)
                           } catch let err as EditorError { e.signal(err) } catch {}
                       }
                   }
               }) { e, a in
            let n = a.string("name")
            try e.setOption(n, a["value"] ?? .null, local: a["local"]?.boolValue ?? false)
            e.message("\(n) = \(e.option(n).description)")
            return .null
        }
        define("get-option", doc: "設定項目の値を返す（いまのバッファでの値）", params: [name], returns: "値",
               recordable: false) { e, a in
            _ = try e.requireOption(a.string("name"))
            return e.option(a.string("name"))
        }
        define("list-options", doc: "設定項目の一覧を返す", returns: "[{name, type, value, default, doc, scope, group, local}]",
               recordable: false) { e, _ in
            .list(e.options.values.sorted { $0.name < $1.name }.map { e.optionValue($0, e.currentBuffer) })
        }
        define("describe-option", doc: "設定項目の説明を *Help* に出す", params: [name],
               recordable: false,
               interactive: { e, _, proceed in
                   e.readString("Describe option: ", completion: optionNames(e)) { proceed(["name": .string($0)]) }
               }) { e, a in
            let o = try e.requireOption(a.string("name"))
            let b = e.currentBuffer
            var lines = ["\(o.name)  (\(o.type.rawValue)・\(o.scope == .buffer ? "バッファごと" : "全体")・\(o.group))", "",
                         "値: \(e.option(o.name, in: b).description)\(b.localOptions[o.name] != nil ? "（このバッファだけの値）" : "")",
                         "既定値: \(o.defaultValue.description)", "", o.doc, "",
                         "M-x set-option で変える（C-u をつけるとこのバッファだけ）。"]
            if o.scope == .global { lines.removeLast(); lines.append("M-x set-option で変える。") }
            e.showHelp(lines.joined(separator: "\n") + "\n")
            return .null
        }
    }

    /// コアが持つ設定項目（効き目のあるものだけを登録する）
    func registerCoreOptions() {
        let core: [Option] = [
            Option("font-size", .int, default: .int(13), doc: "文字の大きさ（ポイント）", group: "display"),
            Option("font-family", .string, default: .string(""),
                   doc: "フォントの名前（空ならシステムの等幅フォント。例: Menlo、Osaka-Mono）", group: "display"),
            Option("tab-width", .int, default: .int(8), doc: "タブ文字の幅（桁数）", scope: .buffer),
            Option("indent-tabs-mode", .bool, default: .bool(false),
                   doc: "字下げにタブ文字を使う（nil なら空白だけ）", scope: .buffer),
            Option("mouse-drag-and-drop-region", .bool, default: .bool(false),
                   doc: "選んだ範囲（領域）の文字を、押して引いて Emacs の中で動かす（Emacs の mouse-drag-and-drop-region）。nil なら範囲の中から引いても範囲を選び直す", group: "editing"),
            Option("mouse-drag-and-drop-region-cross-program", .bool, default: .bool(false),
                   doc: "mouse-drag-and-drop-region が真のとき、範囲を別のプログラムへ引き出せる（OS のドラッグ。Emacs の mouse-drag-and-drop-region-cross-program）。nil なら Emacs の中だけ", group: "editing"),
        ]
        for o in core { try? defineOption(o) }
    }
}
