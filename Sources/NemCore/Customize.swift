import Foundation

// M-x customize（Survival Card の Simple Customization: 設定項目と顔）。
// *Customize* のバッファに並べ、RET で変え、C-c C-c で ~/.nem/custom.json に保存する。

enum CustomizeItem {
    case option(String)
    case face(String)
}

final class CustomizeState {
    /// 出す範囲（nil なら全部。グループ名・項目名で絞る）
    var group: String?
    var only: String?
    /// *Customize External Tools* 画面か
    var isExternalTools: Bool
    var externalToolsDir: String?
    /// *Customize* の 3 行目（外部ツールの状態への入口行。項目ではない）
    var externalToolsLinkLine: Int?
    /// *Customize External Tools* で n/p が止まる行（見出し・設定行）
    var navigableLines: [Int] = []
    /// *Customize External Tools* で RET で開く設定行（行 → 設定項目名）
    var optionLines: [Int: String] = [:]
    /// 行 → 項目
    var items: [Int: CustomizeItem] = [:]
    init(group: String?, only: String?, isExternalTools: Bool = false, externalToolsDir: String? = nil) {
        self.group = group; self.only = only
        self.isExternalTools = isExternalTools; self.externalToolsDir = externalToolsDir
    }
}

extension Editor {
    // MARK: - 顔の表記

    static func faceValue(_ st: CellStyle) -> Value {
        var o: [String: Value] = [:]
        func c(_ t: TermColor) -> Value? {
            switch t {
            case .default: return nil
            case .indexed(let i): return .int(Int(i))
            case .rgb(let r, let g, let b): return .string(String(format: "#%02x%02x%02x", r, g, b))
            case .named(let n): return .string("@" + n)
            }
        }
        if let f = c(st.fg) { o["fg"] = f }
        if let b = c(st.bg) { o["bg"] = b }
        if st.bold { o["bold"] = .bool(true) }
        if st.italic { o["italic"] = .bool(true) }
        if st.underline { o["underline"] = .bool(true) }
        if st.strike { o["strike"] = .bool(true) }
        return .object(o)
    }

    static func faceStyle(_ v: Value) -> CellStyle? {
        guard case .object(let o) = v else { return nil }
        var st = CellStyle()
        func c(_ v: Value?) -> TermColor?? {
            switch v {
            case nil: return .some(nil)
            case .int(let i)?: return (0..<256).contains(i) ? .some(.indexed(UInt8(i))) : nil
            case .string(let s)?: return parseColor(s).map { .some($0) } ?? nil
            default: return nil
            }
        }
        guard let fg = c(o["fg"]), let bg = c(o["bg"]) else { return nil }
        if let fg { st.fg = fg }
        if let bg { st.bg = bg }
        st.bold = o["bold"]?.boolValue ?? false
        st.italic = o["italic"]?.boolValue ?? false
        st.underline = o["underline"]?.boolValue ?? false
        st.strike = o["strike"]?.boolValue ?? false
        return st
    }

    static func parseColor(_ s: String) -> TermColor? {
        if s.hasPrefix("@"), s.count > 1 { return .named(String(s.dropFirst())) }
        if let n = Int(s), (0..<256).contains(n) { return .indexed(UInt8(n)) }
        if s.hasPrefix("#"), s.count == 7, let x = UInt32(s.dropFirst(), radix: 16) {
            return .rgb(UInt8(x >> 16 & 0xFF), UInt8(x >> 8 & 0xFF), UInt8(x & 0xFF))
        }
        return nil
    }

    /// 顔を 1 行の文字にする（例: "fg=#c03030 bold"）
    static func faceText(_ st: CellStyle) -> String {
        guard case .object(let o) = faceValue(st) else { return "" }
        var parts: [String] = []
        if let f = o["fg"] { parts.append("fg=\(f.description)") }
        if let b = o["bg"] { parts.append("bg=\(b.description)") }
        for k in ["bold", "italic", "underline", "strike"] where o[k] != nil { parts.append(k) }
        return parts.isEmpty ? "default" : parts.joined(separator: " ")
    }

    /// "fg=#c03030 bold"・"#c03030 italic"・"4"・"default" を読む
    static func parseFaceText(_ s: String) throws -> CellStyle {
        var st = CellStyle()
        for t in s.split(separator: " ").map(String.init) {
            switch t {
            case "default": st = CellStyle()
            case "bold": st.bold = true
            case "italic": st.italic = true
            case "underline": st.underline = true
            case "strike": st.strike = true
            default:
                if t.hasPrefix("bg=") {
                    guard let c = parseColor(String(t.dropFirst(3))) else { throw EditorError("色が読めません: \(t)") }
                    st.bg = c
                } else {
                    let v = t.hasPrefix("fg=") ? String(t.dropFirst(3)) : t
                    guard let c = parseColor(v) else { throw EditorError("色が読めません: \(t)（0〜255・#rrggbb・@link などのシステムの色）") }
                    st.fg = c
                }
            }
        }
        return st
    }

    // MARK: - 状態

    func optionState(_ name: String) -> String {
        guard let o = options[name] else { return "" }
        let cur = globalOptions[name] ?? o.defaultValue
        let saved = savedOptions[name]
        if cur == o.defaultValue { return saved == nil ? "既定" : "変更（未保存）" }
        return saved == cur ? "保存済み" : "変更（未保存）"
    }

    func faceState(_ name: String) -> String {
        let cur = Faces.table[name]
        if cur == Faces.builtin[name] { return savedFaces[name] == nil ? "既定" : "変更（未保存）" }
        return savedFaces[name] == cur ? "保存済み" : "変更（未保存）"
    }

    // MARK: - 画面

    func customizeRender(_ b: Buffer, _ s: CustomizeState, keepLine: Int? = nil) {
        let table = StyleTable.shared
        var text = ""
        var ids: [UInt32] = []
        var line = 0
        s.items = [:]
        func put(_ str: String, _ face: String? = nil, style: CellStyle? = nil) {
            text += str
            let id = style.map { table.id($0) } ?? face.map { Faces.id($0) } ?? 0
            ids += Array(repeating: id, count: str.count)
        }
        func nl() { put("\n"); line += 1 }
        /// 表示の桁（全角は 2）
        func cols(_ s: String) -> Int { s.reduce(0) { $0 + (($1.unicodeScalars.first?.value ?? 0) >= 0x1100 ? 2 : 1) } }
        func stateFace(_ st: String) -> String { st == "既定" ? "comment" : st == "保存済み" ? "string" : "warning" }

        put("Customize", "keyword")
        put("  RET 変える（t/nil は切り替え）・C-c C-c 保存・r 既定に戻す・n/p 次・前・g 読み直し・q 閉じる", "comment"); nl()
        put("保存先: \(customFile.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "（なし）")", "comment"); nl()
        s.externalToolsLinkLine = nil
        if s.group == nil && s.only == nil {
            s.externalToolsLinkLine = line
            put("外部ツールの状態（grep・compile・端末・AI など）: この行で RET か M-x customize-external-tools", "comment"); nl()
        }

        let opts = options.values.filter { o in
            (s.group == nil || o.group == s.group) && (s.only == nil || o.name == s.only)
        }
        for g in Set(opts.map(\.group)).sorted() {
            nl()
            put("■ \(g)", "keyword"); nl()
            for o in opts.filter({ $0.group == g }).sorted(by: { $0.name < $1.name }) {
                s.items[line] = .option(o.name)
                let v = globalOptions[o.name] ?? o.defaultValue
                let shown = o.type == .string ? v.jsonString : v.description
                let head = "  \(o.name): "
                put(head, "function-name")
                put(shown)
                let pad = max(2, 48 - cols(head) - cols(shown))
                put(String(repeating: " ", count: pad))
                let st = optionState(o.name)
                put("[\(st)]", stateFace(st)); nl()
                put("      \(o.doc)（\(o.type.rawValue)\(o.scope == .buffer ? "・バッファごとに上書きできる" : "")）", "comment"); nl()
            }
        }
        if s.only == nil && (s.group == nil || s.group == "faces") {
            nl()
            put("■ faces（顔: 色付けの色。例: fg=#c03030 bold・4 italic・default）", "keyword"); nl()
            for n in Faces.table.keys.sorted() {
                s.items[line] = .face(n)
                let st = Faces.table[n] ?? CellStyle()
                let head = "  \(n): "
                put(head, "function-name")
                let sample = "サンプル Sample 123"
                put(sample, style: st)
                let desc = "  " + Editor.faceText(st)
                put(desc)
                put(String(repeating: " ", count: max(2, 56 - cols(head) - cols(sample) - cols(desc))))
                let state = faceState(n)
                put("[\(state)]", stateFace(state)); nl()
            }
        }
        b.ownsStyles = true
        b.readOnly = true
        b.setText(text)
        b.setStyles(ids, at: 0)
        b.modified = false
        let target = keepLine ?? s.items.keys.min() ?? 0
        let pos = b.lineStart(min(target, b.lineCount - 1)) + 2
        if b === currentBuffer { point = min(pos, b.count) }
        for w in allWindows where w.buffer === b { w.goto(pos) }
    }

    func requireCustomize() throws -> (Buffer, CustomizeState) {
        let b = currentBuffer
        guard let s = customizeStates[ObjectIdentifier(b)] else { throw EditorError("*Customize* のバッファではありません") }
        return (b, s)
    }

    func customizeItem(_ b: Buffer, _ s: CustomizeState) -> CustomizeItem? {
        let l = b.line(of: point)
        return s.items[l] ?? s.items[l - 1]   // 説明の行からも
    }

    func openCustomize(group: String?, only: String?) {
        let name = only.map { "*Customize Option: \($0)*" } ?? group.map { "*Customize Group: \($0)*" } ?? "*Customize*"
        let b = buffer(named: name) ?? createBuffer(name)
        let s = CustomizeState(group: group, only: only)
        customizeStates[ObjectIdentifier(b)] = s
        if b.majorMode != "customize-mode" { try? setMajorMode(b, "customize-mode") }
        b.revertHandler = { e in e.refreshCustomizeBuffers() }   // g で読み直す
        switchTo(b)
        customizeRender(b, s)
    }

    func refreshCustomizeBuffers() {
        for b in buffers {
            guard let s = customizeStates[ObjectIdentifier(b)] else { continue }
            let keep = b.line(of: b === currentBuffer ? point : b.point.position)
            if s.isExternalTools { renderExternalTools(b, s, keepLine: keep) }
            else { customizeRender(b, s, keepLine: keep) }
        }
    }

    // MARK: - コマンド

    func registerCustomize() {
        let mode = MajorMode(name: "customize-mode", lighter: "Custom", doc: "設定項目と顔の一覧。RET 変える・C-c C-c 保存・r 既定に戻す",
                             parent: "special-mode")
        try? defineMajorMode(mode)

        define("customize", doc: "設定項目と顔（色）を *Customize* に並べて変える・保存する（M-x customize）",
               recordable: false) { e, _ in e.openCustomize(group: nil, only: nil); return .null }
        define("customize-external-tools",
               doc: "外部ツール（grep・シェル・端末・compile・組み込みの Web 表示・AI・外からの口）の状態を調べて並べる（g で調べ直す）",
               recordable: false) { e, _ in
            e.openCustomizeExternalTools(); return .null
        }
        define("customize-group", doc: "グループの設定項目だけを並べる", params: [Param("group", .string, "グループ（display・editing・c・faces など）")],
               recordable: false,
               interactive: { e, _, proceed in
                   let groups = Array(Set(e.options.values.map(\.group))) + ["faces"]
                   e.readString("Customize group: ", completion: .list(groups, requireMatch: true)) { proceed(["group": .string($0)]) }
               }) { e, a in e.openCustomize(group: a.string("group"), only: nil); return .null }
        define("customize-option", doc: "設定項目を一つだけ出す", params: [Param("name", .string, "設定項目の名前")],
               recordable: false,
               interactive: { e, _, proceed in
                   // set-option・describe-option と同じ補完（英字入力に切り替える・SPC で補完・履歴 option。2026-11-29 に直した）
                   let names = CompletionTable(candidates: { [unowned e] _ in Array(e.options.keys) }, spaceCompletes: true, requireMatch: true)
                       .with { $0.history = "option"; $0.asciiOnly = true }
                   e.readString("Customize option: ", completion: names) { proceed(["name": .string($0)]) }
               }) { e, a in
            _ = try e.requireOption(a.string("name"))
            e.openCustomize(group: nil, only: a.string("name")); return .null
        }
        define("customize-set", doc: "ポイントの項目の値を変える（真偽値は切り替え。顔は「fg=#c03030 bold」のように）",
               recordable: false) { e, _ in
            let (b, s) = try e.requireCustomize()
            let line = b.line(of: e.point)
            if s.isExternalTools {
                guard let optName = s.optionLines[line] else { throw EditorError("設定の行で使います") }
                e.openCustomize(group: nil, only: optName)
                return .null
            }
            if let linkLine = s.externalToolsLinkLine, line == linkLine {
                e.openCustomizeExternalTools()
                return .null
            }
            guard let item = e.customizeItem(b, s) else { throw EditorError("項目の行で使います") }
            switch item {
            case .option(let n):
                let o = try e.requireOption(n)
                if o.type == .bool {
                    try e.setOption(n, .bool(!e.boolOption(n)))
                    e.refreshCustomizeBuffers(); e.point = min(e.point, b.lineStart(line) + 2)
                    return .null
                }
                let cur = e.globalOptions[n] ?? o.defaultValue
                e.readString("Set \(n) (\(o.type.rawValue)): ", initial: o.type == .string ? (cur.stringValue ?? "") : cur.description) { str in
                    do {
                        try e.setOption(n, try e.parseOptionValue(str, for: o))
                        e.refreshCustomizeBuffers()
                        e.message("\(n) = \(e.option(n).description)（C-c C-c で保存）")
                    } catch { e.signal(error as? EditorError ?? EditorError("\(error)")) }
                }
            case .face(let n):
                e.readString("Face \(n) (例: fg=#c03030 bold・4 italic・default): ",
                             initial: Editor.faceText(Faces.table[n] ?? CellStyle())) { str in
                    do {
                        e.setFace(n, try Editor.parseFaceText(str))
                        e.refreshCustomizeBuffers()
                        e.message("\(n) を変えました（C-c C-c で保存）")
                    } catch { e.signal(error as? EditorError ?? EditorError("\(error)")) }
                }
            }
            return .null
        }
        define("customize-reset", doc: "ポイントの項目を既定に戻す（r）", recordable: false) { e, _ in
            let (b, s) = try e.requireCustomize()
            if s.isExternalTools {
                throw EditorError("設定の行で RET を押すと項目の画面が開きます（既定に戻すのはそこで r）")
            }
            guard let item = e.customizeItem(b, s) else { throw EditorError("項目の行で使います") }
            switch item {
            case .option(let n):
                let o = try e.requireOption(n)
                try e.setOption(n, o.defaultValue)
                e.globalOptions[n] = nil
            case .face(let n):
                e.setFace(n, Faces.builtin[n] ?? CellStyle())
            }
            e.refreshCustomizeBuffers()
            e.message("既定に戻しました（C-c C-c で保存）"); return .null
        }
        define("customize-save", doc: "変えた値を custom ファイル（状態の置き場の custom.json）に保存する（C-c C-c）", recordable: false) { e, _ in
            _ = try e.call("save-options")
            e.refreshCustomizeBuffers(); return .null
        }
        define("customize-next", doc: "次の項目へ（n・TAB）", recordable: false) { e, _ in
            let (b, s) = try e.requireCustomize()
            let l = b.line(of: e.point)
            if s.isExternalTools {
                guard let n = s.navigableLines.first(where: { $0 > l }) else { throw EditorError("最後の項目です") }
                e.point = b.lineStart(n); return .null
            }
            guard let n = s.items.keys.filter({ $0 > l }).min() else { throw EditorError("最後の項目です") }
            e.point = b.lineStart(n) + 2; return .null
        }
        define("customize-previous", doc: "前の項目へ（p・S-TAB）", recordable: false) { e, _ in
            let (b, s) = try e.requireCustomize()
            let l = b.line(of: e.point)
            if s.isExternalTools {
                guard let n = s.navigableLines.last(where: { $0 < l }) else { throw EditorError("最初の項目です") }
                e.point = b.lineStart(n); return .null
            }
            guard let n = s.items.keys.filter({ $0 < l }).max() else { throw EditorError("最初の項目です") }
            e.point = b.lineStart(n) + 2; return .null
        }
        define("customize-refresh", doc: "*Customize* を読み直す（g）", recordable: false) { e, _ in
            e.refreshCustomizeBuffers(); return .null
        }
    }
}
