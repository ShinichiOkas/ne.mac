import Foundation

/// メジャーモード（AD-5 の界面 2）。仕組み（登録簿・キーの優先順位・フック・ファイル名の表・バッファごとの値）はコア、
/// 各モードの中身（キー・設定の既定・インデント・文法）は JS で定義する
public final class MajorMode {
    public let name: String
    /// モードラインに出す名前（"C" など）
    public var lighter: String
    public var doc: String
    /// 親のモード（キー・設定の既定・フック・インデントを受け継ぐ）
    public var parent: String?
    public let keymap = Keymap()
    /// モードに入ったときのバッファごとの設定値
    public var optionDefaults: [String: Value] = [:]
    /// 行 line の字下げの桁を返す（TAB・RET のときだけ呼ぶ。nil なら変えない）
    public var indent: ((Editor, Buffer, Int) throws -> Int?)?
    /// 打つと行を字下げし直す文字（"}" など）
    public var electricChars: Set<Character> = []
    /// 打った後の行が正規表現に合うときだけ字下げし直す文字（C 系の "{" と ":"）
    public var electricWhen: [Character: NSRegularExpression] = [:]
    /// 色付けの規則（段 3）
    public var syntax: SyntaxRules?
    /// このモードに入るとバッファを読み取り専用にする（special-mode とその子）
    public var readOnly = false
    /// プレビュー（バッファの中身 → HTML。Markdown など。たまにしか走らない処理なので JS でよい）
    public var preview: ((Editor, Buffer) throws -> String)?
    /// 読み直し（revert-buffer が呼ぶ。Emacs の revert-buffer-function。機能 mode 1.1）
    public var revert: ((Editor, Buffer) throws -> Void)?

    public init(name: String, lighter: String, doc: String = "", parent: String? = nil) {
        self.name = name; self.lighter = lighter; self.doc = doc; self.parent = parent
    }
}

/// マイナーモード（バッファごとか、全体で入り切りする）
public final class MinorMode {
    public let name: String
    public var lighter: String
    public var doc: String
    public let keymap = Keymap()
    /// 全部のバッファで入り切りする（Emacs の global minor mode）
    public var global = false
    /// 入っているかを自分で答える（read-only-mode はバッファの読み取り専用そのもの）
    public var isEnabled: ((Editor, Buffer) -> Bool)?
    /// 入れた・切ったときに呼ぶ（全体のモードでは、いまのバッファを渡す）
    public var toggled: ((Editor, Buffer, Bool) throws -> Void)?

    public init(name: String, lighter: String, doc: String = "") {
        self.name = name; self.lighter = lighter; self.doc = doc
    }
}

extension Editor {
    // MARK: - 登録

    /// メジャーモードを登録し、同じ名前のコマンド（c-mode など）を定義する。patterns はファイル名の正規表現
    public func defineMajorMode(_ m: MajorMode, filePatterns: [String] = []) throws {
        // 親を書かなければ fundamental-mode が根
        if m.parent == nil && m.name != "fundamental-mode" { m.parent = "fundamental-mode" }
        if let p = m.parent, majorModes[p] == nil { throw EditorError("\(m.name): 親のモードがありません: \(p)") }
        var compiled: [NSRegularExpression] = []
        for p in filePatterns {
            do { compiled.append(try NSRegularExpression(pattern: p, options: [.caseInsensitive])) }
            catch { throw EditorError("\(m.name): ファイル名の正規表現が読めません: \(p)") }
        }
        try checkModeOptionDefaults([m])
        majorModes[m.name] = m
        autoModes.removeAll { $0.mode == m.name }
        autoModes.append(contentsOf: compiled.map { (pattern: $0, mode: m.name) })
        define(m.name, doc: "\(m.lighter) モードにする。\(m.doc)") { e, _ in
            try e.setMajorMode(e.currentBuffer, m.name); return .null
        }
        // 同じモードのバッファには新しい定義を当て直す（モードの定義を読み直したとき）
        for b in buffers where b.majorMode == m.name { try? setMajorMode(b, m.name) }
    }

    /// マイナーモードを登録し、入り切りのコマンドを定義する
    public func defineMinorMode(_ m: MinorMode) {
        minorModes[m.name] = m
        define(m.name, doc: "\(m.lighter.isEmpty ? m.name : m.lighter) を入り切りする（arg: 1 で入れる、0 で切る、省略で反転）。\(m.doc)",
               params: [Param("arg", .int, "1 で入れる、0 で切る", default: .null)]) { e, a in
            let b = e.currentBuffer
            let on = a["arg"]?.intValue.map { $0 > 0 } ?? !e.minorModeEnabled(b, m.name)
            // 入り切りの処理が誤り・自分の文言を出したら、それを残す（以前は直後の enabled/disabled で上書きしていた。2026-11-29 に直した）
            e.echo = ""
            try e.setMinorMode(b, m.name, on)
            if e.echo.isEmpty { e.message("\(m.name) \(on ? "enabled" : "disabled")") }
            return .null
        }
    }

    /// モードの optionDefaults を検める: 登録済みの項目なら型が合うこと、バッファごとに持てる項目であること。
    /// まだ登録されていない項目は（後で宣言されうるので）ここでは見ない。入るときに未登録なら入れない（従来どおり）
    func checkModeOptionDefaults(_ chain: [MajorMode]) throws {
        for m in chain {
            for (k, v) in m.optionDefaults.sorted(by: { $0.key < $1.key }) {
                guard let o = options[k] else { continue }
                if !o.type.accepts(v) {
                    throw EditorError("\(m.name): 設定 \(k) の値 \(v.jsonString) は \(o.type.rawValue) ではありません")
                }
                if o.scope == .global {
                    throw EditorError("\(m.name): 設定 \(k) は全体の項目なので、モードの既定にできません")
                }
            }
        }
    }

    /// 親からたどったモードの列（親が先）
    public func modeChain(_ name: String) -> [MajorMode] {
        var out: [MajorMode] = []
        var n: String? = name
        var seen = Set<String>()
        while let c = n, let m = majorModes[c], !seen.contains(c) {
            seen.insert(c); out.insert(m, at: 0); n = m.parent
        }
        return out
    }

    public func majorMode(of b: Buffer) -> MajorMode? { majorModes[b.majorMode] }

    // MARK: - 切り替え

    /// バッファのメジャーモードを変える（バッファごとの値を消し、モードの既定を入れ、フックを走らせる）
    public func setMajorMode(_ b: Buffer, _ name: String) throws {
        guard majorModes[name] != nil else { throw EditorError("モードがありません: \(name)") }
        let chain = modeChain(name)
        // モードの既定の値の型を検める（2026-11-29 に直した。以前は型違いの値もバッファごとの値に入った）。
        // 設定項目がモードより後に宣言されることがあるので、定義のときだけでなく入るときにも検める
        try checkModeOptionDefaults(chain)
        b.localOptions = [:]
        for m in chain { for (k, v) in m.optionDefaults where options[k] != nil { b.localOptions[k] = v } }
        let wasReadOnlyMode = modeChain(b.majorMode).contains(where: \.readOnly)
        b.majorMode = name
        if b.terminal == nil {
            if chain.contains(where: \.readOnly) {
                b.readOnly = true
            } else if wasReadOnlyMode && !b.readOnlyByUser {
                // 読み取り専用のモード（special-mode の子）が付けた読み取り専用は、そうでないモードへ移ったら外す。
                // 利用者が read-only-mode で付けたものは残す（2026-11-29 に直した）
                b.readOnly = false
            }
        }
        b.syntaxChanged()
        if !truncatesLines(b) {
            for w in allWindows where w.buffer === b { w.hscroll = 0; w.manualHScroll = nil }
        }
        // フックは親 → 子の順（prog-mode-hook は c-mode のバッファでも走る）。最後にどのモードでも走るフック
        for m in chain { runHooks("\(m.name)-hook", b) }
        runHooks("after-change-major-mode-hook", b)
    }

    /// マイナーモードが入っているか（自分で答えるもの → 全体 → バッファごと）
    public func minorModeEnabled(_ b: Buffer, _ name: String) -> Bool {
        guard let m = minorModes[name] else { return false }
        if let f = m.isEnabled { return f(self, b) }
        return m.global ? globalMinorModes.contains(name) : b.minorModes.contains(name)
    }

    /// いまのバッファで入っているマイナーモード（バッファごと → 全体 → 自分で答えるもの。後ろほど優先が低い）
    func activeMinorModes(_ b: Buffer) -> [MinorMode] {
        var out = b.minorModes.compactMap { minorModes[$0] }
        out += globalMinorModes.compactMap { minorModes[$0] }
        out += minorModes.values.filter { $0.isEnabled?(self, b) == true }.sorted { $0.name < $1.name }
        return out
    }

    public func setMinorMode(_ b: Buffer, _ name: String, _ on: Bool) throws {
        guard let m = minorModes[name] else { throw EditorError("マイナーモードがありません: \(name)") }
        if on == minorModeEnabled(b, name) { return }
        let savedGlobal = globalMinorModes, savedLocal = b.minorModes
        if m.isEnabled == nil {
            if m.global {
                if on { globalMinorModes.append(name) } else { globalMinorModes.removeAll { $0 == name } }
            } else {
                if on { b.minorModes.append(name) } else { b.minorModes.removeAll { $0 == name } }
            }
        }
        // 入り切りの処理が誤りを出したら、入り切りを無かったことにして誤りを伝える（フックは走らせない。2026-11-29 に直した）
        do { try m.toggled?(self, b, on) }
        catch {
            globalMinorModes = savedGlobal
            b.minorModes = savedLocal
            throw error
        }
        runHooks("\(name)-hook", b)
    }

    /// ファイル名からモードを選ぶ（auto-mode-alist。後から登録したものが先）
    public func modeFor(fileName: String) -> String {
        let ns = fileName as NSString
        let r = NSRange(location: 0, length: ns.length)
        for (p, mode) in autoModes.reversed() where p.firstMatch(in: fileName, range: r) != nil { return mode }
        return "fundamental-mode"
    }

    /// ファイルを結び付けたバッファのモードを、ファイル名から決め直す
    func setModeFromFileName(_ b: Buffer) {
        guard b.terminal == nil, let url = b.fileURL else { return }
        let m = modeFor(fileName: url.lastPathComponent)
        if m != b.majorMode || b.majorMode == "fundamental-mode" { try? setMajorMode(b, m) }
    }

    /// モードラインに出す名前（メジャーの名前＋マイナーの名前）
    public func modeLineName(_ b: Buffer) -> String {
        var s = (majorMode(of: b)?.lighter ?? b.majorMode) + b.majorModeLighterSuffix
        for m in activeMinorModes(b) where !m.lighter.isEmpty { s += " " + m.lighter }
        if definingMacro != nil { s += " Def" }
        return s
    }

    // MARK: - キー

    /// いまのバッファのモードの割り当てを引く（マイナー → メジャー → その親）
    func modeLookup(_ b: Buffer, _ keys: [String]) -> Keymap.Binding? {
        for m in activeMinorModes(b) {
            if let x = m.keymap.lookup(sequence: keys) { return x }
        }
        for m in modeChain(b.majorMode).reversed() {
            if let x = m.keymap.lookup(sequence: keys) { return x }
        }
        return nil
    }

    // MARK: - フック

    /// フックを足す。id が同じものは置き換える（読み直しても重ならない）
    public func addHook(_ name: String, id: String, _ f: @escaping (Editor, Buffer) throws -> Void) {
        hooks[name, default: []].removeAll { $0.id == id }
        hooks[name, default: []].append((id: id, run: f))
    }

    public func removeHook(_ name: String, id: String) { hooks[name]?.removeAll { $0.id == id } }

    /// フックを走らせる。誤りを出したフックはその場で外し、エディタは止めない
    public func runHooks(_ name: String, _ b: Buffer) {
        for h in hooks[name] ?? [] {
            do { try h.run(self, b) }
            catch {
                removeHook(name, id: h.id)
                message("\(name) のフック \(h.id) を外しました: \((error as? EditorError)?.message ?? "\(error)")")
            }
        }
    }

    // MARK: - 字下げ

    /// 行の字下げの桁を、モードの関数に尋ねる（無ければ nil）
    func indentTarget(_ b: Buffer, line: Int) throws -> Int? {
        guard let f = modeChain(b.majorMode).reversed().lazy.compactMap(\.indent).first else { return nil }
        return try f(self, b, line)
    }

    /// 行の頭の空白を col 桁に書き換える（tab-width・indent-tabs-mode に従う）。ポイントは字下げの中なら字下げの後ろへ
    func indentLine(_ b: Buffer, line: Int, to col: Int) {
        let ls = b.lineStart(line), le = b.lineEnd(line)
        var end = ls
        while end < le, let c = b.char(at: end), c == " " || c == "\t" { end += 1 }
        let tw = max(1, intOption("tab-width", in: b) ?? 8)
        let ws = boolOption("indent-tabs-mode", in: b)
            ? String(repeating: "\t", count: col / tw) + String(repeating: " ", count: col % tw)
            : String(repeating: " ", count: max(0, col))
        let p = b === currentBuffer ? point : b.point.position
        let offsetFromEnd = p - end
        if b.text(ls..<end) != ws {
            b.delete(ls..<end)
            b.insert(ws, at: ls)
        }
        if b === currentBuffer {
            point = offsetFromEnd < 0 ? ls + ws.count : ls + ws.count + offsetFromEnd
        }
    }

    /// モードの規則で行を字下げする。モードに字下げが無ければ false
    @discardableResult
    func indentCurrentLine() throws -> Bool {
        let b = currentBuffer
        let line = b.line(of: point)
        guard let col = try indentTarget(b, line: line) else { return false }
        indentLine(b, line: line, to: max(0, col))
        return true
    }

    /// 文字 c を打った後に、行を字下げし直すか（モードの electric と electricWhen。親のモードの分も）
    func isElectric(_ c: Character, in b: Buffer) -> Bool {
        var text: String?   // 行は、c の正規表現を持つモードがあるときだけ取り出す（打つたびに写さない）
        return modeChain(b.majorMode).contains { m in
            if m.electricChars.contains(c) { return true }
            guard let p = m.electricWhen[c] else { return false }
            let line = text ?? b.lineText(b.line(of: point))
            text = line
            return p.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
        }
    }

    /// モードの字下げを持つか
    func hasIndent(_ b: Buffer) -> Bool { modeChain(b.majorMode).contains { $0.indent != nil } }

    /// バッファのプレビューの HTML（モードの preview。無ければ nil）
    public func previewHTML(_ b: Buffer) throws -> String? {
        guard let f = modeChain(b.majorMode).reversed().lazy.compactMap(\.preview).first else { return nil }
        return try f(self, b)
    }

    func registerModeCommands() {
        define("preview-buffer", doc: "バッファのプレビューを別の窓に出す（Markdown など。打つと追従する）", returns: "プレビューできたか",
               recordable: false) { e, _ in
            let b = e.currentBuffer
            guard modeHasPreview(e, b) else { throw EditorError("このモードにはプレビューがありません: \(b.majorMode)") }
            _ = try e.previewHTML(b)
            guard let h = e.previewHandler else { throw EditorError("未実装: preview-buffer（表示側が無い）") }
            h(b); return .bool(true)
        }
        let fundamental = MajorMode(name: "fundamental-mode", lighter: "Fundamental", doc: "特別な扱いの無いモード")
        try? defineMajorMode(fundamental)
        registerBaseModes()
        define("describe-mode", doc: "いまのバッファのモードの説明とキーを *Help* に出す", recordable: false) { e, _ in
            let b = e.currentBuffer
            var t = "メジャーモード: \(b.majorMode)（\(e.modeLineName(b))）\n"
            for m in e.modeChain(b.majorMode).reversed() {
                t += "\n\(m.name): \(m.doc)\n"
                for (k, c) in m.keymap.flatten() { t += "  \(k.padding(toLength: 14, withPad: " ", startingAt: 0)) \(c)\n" }
                if !m.optionDefaults.isEmpty {
                    t += "  設定: " + m.optionDefaults.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.description)" }.joined(separator: " ") + "\n"
                }
            }
            if !b.minorModes.isEmpty { t += "\nマイナーモード: \(b.minorModes.joined(separator: " "))\n" }
            e.showHelp(t + "\n"); return .null
        }
        define("mode-info", doc: "いまのバッファのモードを返す", returns: "{major, lighter, minor: [名前]}", recordable: false) { e, _ in
            let b = e.currentBuffer
            // 有効なマイナーモードを全部（バッファごと・全体・自分で答えるもの〈read-only-mode〉。2026-11-29 に直した）
            return .object(["major": .string(b.majorMode), "lighter": .string(e.modeLineName(b)),
                            "minor": .list(e.activeMinorModes(b).map { .string($0.name) })])
        }
    }
}

private func modeHasPreview(_ e: Editor, _ b: Buffer) -> Bool { e.modeChain(b.majorMode).contains { $0.preview != nil } }

extension Keymap {
    /// 割り当ての一覧（"C-c C-c" → コマンド名）
    public func flatten(prefix: String = "") -> [(String, String)] {
        table.sorted { $0.key < $1.key }.flatMap { k, b -> [(String, String)] in
            let key = prefix.isEmpty ? k : prefix + " " + k
            switch b {
            case .command(let c): return [(key, c)]
            case .prefix(let sub): return sub.flatten(prefix: key)
            }
        }
    }
}
