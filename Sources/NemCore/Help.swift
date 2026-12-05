import Foundation

// ヘルプ（<f1> を前置きにする。C-h は DEL のまま・2026-11-29 師匠の決定）

extension Editor {
    /// キー列を読んで、割り当てられたコマンドを渡す（<f1> k・<f1> c）
    func readKeySequence(_ prompt: String, _ done: @escaping (_ keys: String, _ command: String?) -> Void) {
        message(prompt)
        keyDescriber = (prompt, [], done)
    }

    /// キー列を読んでいる途中ならキーを受ける。受けたら true
    func feedKeyDescriber(_ key: String) -> Bool {
        guard var d = keyDescriber else { return false }
        if Keymap.isQuitKey(key) { keyDescriber = nil; message("Quit"); return true }
        // handleKey と同じ引き方（ESC を Meta に畳む・ミニバッファ・端末・モード・全体。2026-11-29 に直した）
        guard let k = foldEscape(&d.keys, Keymap.normalize(key)) else {
            keyDescriber = d
            message(d.prompt + d.keys.joined(separator: " ") + "-")
            return true
        }
        d.keys.append(k)
        let binding = resolveBinding(d.keys)
        switch binding {
        case .prefix?:
            keyDescriber = d
            message(d.prompt + d.keys.joined(separator: " ") + "-")
        case .command(let c)?:
            keyDescriber = nil
            d.done(d.keys.joined(separator: " "), c)
        case nil:
            keyDescriber = nil
            // 1 文字の普通の文字は self-insert-command
            let k = d.keys.joined(separator: " ")
            d.done(k, d.keys.count == 1 && k.count == 1 ? "self-insert-command" : nil)
        }
        return true
    }

    /// 状態によらない参照用のキー（メジャーモードの連なり → 全体の最初の 1 つ。Survival Card の表に使う）
    func referenceKeysFor(_ command: String) -> String? {
        for m in modeChain(currentBuffer.majorMode).reversed() { if let k = m.keymap.whereIs(command) { return k } }
        return globalMap.whereIs(command)
    }

    /// コマンドに割り当てられた、いまのバッファで実際に効くキー（Emacs の where-is と同じ考え。2026-11-30 に直した）。
    /// キーマップを引く順（ミニバッファ → 端末 → マイナーモード → メジャーモード → 全体）に候補を集め、
    /// その列を resolveBinding で引いて同じコマンドになるものだけを返す（ほかのキーマップが先に取る＝隠された割り当ては返さない）。
    /// 端末の char モードでは C-x・M-x・C-c で始まる列だけが効く
    func keysFor(_ command: String) -> String? {
        let b = currentBuffer
        let inMinibuffer = minibufferActive && selectedWindow === minibufferWindow
        let inTerminal = !inMinibuffer && b.terminal != nil
        var maps: [Keymap] = []
        if let st = keyStates.last {
            maps.append(st.keymap)
            if let printing = st.printingCommand, printing == command { return "SPC .. ~" }
        }
        if inMinibuffer {
            if minibufferCompletion?.spaceCompletes == true, let mc = namedKeymaps["minibuffer-completion"] {
                maps.append(mc)
            }
            maps.append(minibufferMap)
        }
        if inTerminal {
            if let tc = namedKeymaps["terminal-char"], b.terminal?.charMode == true { maps.append(tc) }
            maps.append(terminalMap)
        }
        if !inMinibuffer {
            maps += activeMinorModes(b).map(\.keymap)
            maps += modeChain(b.majorMode).reversed().map(\.keymap)
        }
        maps.append(globalMap)
        let charMode = inTerminal && (b.terminal?.charMode ?? false)
        let tcMap = namedKeymaps["terminal-char"]
        for map in maps {
            for k in map.allKeys(for: command) {
                let seq = Keymap.parse(k)
                if charMode && keyStates.last == nil, let first = seq.first {
                    let allowedInTC = (tcMap?.lookup(sequence: [first], predicate: evalKeyWhen) != nil)
                        || (tcMap?.passThroughKeys.contains(first) ?? Keymap.defaultTerminalPassThroughKeys.contains(first))
                    if !allowedInTC { continue }
                }
                // handleKey は 1 打ごとに引くので、途中の各段が前置きのままでなければ届かない（上位が C-x をコマンドに取れば C-x C-f は効かない）
                guard (1..<seq.count).allSatisfy({ i in if case .prefix? = resolveBinding(Array(seq[..<i])) { return true }; return false }) else { continue }
                if case .command(let c)? = resolveBinding(seq), c == command { return k }
            }
        }
        return nil
    }

    func registerHelpCommands() {
        define("describe-key", doc: "キー列に割り当てられたコマンドの説明を *Help* に出す（<f1> k）", recordable: false) { e, _ in
            e.readKeySequence("Describe the following key: ") { k, c in
                guard let c else { e.message("\(k) is undefined"); return }
                if var t = try? e.describeCommandText(c) {
                    if let src = e.resolveBindingSource(Keymap.parse(k)) {
                        t += "\n\n定義した場所: \(src)"
                    }
                    e.showHelp(t)
                }
                e.message("\(k) runs the command \(c)")
            }
            return .null
        }
        define("describe-key-briefly", doc: "キー列に割り当てられたコマンドの名前をエコー領域に出す（<f1> c）", recordable: false) { e, _ in
            e.readKeySequence("Describe key briefly: ") { k, c in
                e.message(c.map { "\(k) runs the command \($0)" } ?? "\(k) is undefined")
            }
            return .null
        }
        define("where-is", doc: "コマンドに割り当てられたキーを示す", params: [Param("name", .string, "コマンド名")],
               returns: "キー列か null", recordable: false,
               interactive: ask("name", { _ in "Where is command: " }, completion: { .commands($0) })) { e, a in
            let n = a.string("name")
            guard e.commands[n] != nil else { throw EditorError("\(n) は定義されていません") }
            if let k = e.keysFor(n) { e.message("\(n) is on \(k)"); return .string(k) }
            e.message("\(n) is not on any key"); return .null
        }
        define("apropos-command", doc: "名前か説明に pattern（正規表現）を含むコマンドを *Apropos* に並べる（<f1> a）",
               params: [Param("pattern", .string, "探す語（正規表現・ICU）")], returns: "[コマンド名]", recordable: false,
               interactive: ask("pattern", { _ in "Search for a command (word or regexp): " })) { e, a in
            let re = try Editor.compileRegex(a.string("pattern"))
            func hit(_ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
            let found = e.commands.values.filter { $0.implemented && (hit($0.name) || hit($0.doc)) }.sorted { $0.name < $1.name }
            var t = "「\(a.string("pattern"))」に合うコマンド: \(found.count) 件\n\n"
            for c in found {
                t += "\(c.name)\(e.keysFor(c.name).map { "  (\($0))" } ?? "")\n    \(c.doc.split(separator: "\n").first ?? "")\n"
            }
            let h = e.buffer(named: "*Apropos*") ?? e.createBuffer("*Apropos*")
            if h.majorMode != "help-mode" { try? e.setMajorMode(h, "help-mode") }
            h.setText(t); h.modified = false
            e.showInOtherWindow(h)
            return .list(found.map { .string($0.name) })
        }
        define("describe-bindings", doc: "いまのバッファで効くキーの一覧を *Help* に出す（<f1> b）", recordable: false) { e, _ in
            let b = e.currentBuffer
            var t = ""
            if let st = e.keyStates.last {
                var rows = st.keymap.flatten().map { "  \($0.0.padding(toLength: 16, withPad: " ", startingAt: 0)) \($0.1)" }
                if let printing = st.printingCommand {
                    rows.append("  \("SPC .. ~".padding(toLength: 16, withPad: " ", startingAt: 0)) \(printing)")
                }
                if !rows.isEmpty {
                    t += "\(st.name):\n" + rows.joined(separator: "\n") + "\n\n"
                }
            }
            for n in b.minorModes.reversed() {
                if let m = e.minorModes[n], !m.keymap.table.isEmpty {
                    t += "マイナーモード \(n):\n" + m.keymap.flatten().map { "  \($0.0.padding(toLength: 16, withPad: " ", startingAt: 0)) \($0.1)" }.joined(separator: "\n") + "\n\n"
                }
            }
            for m in e.modeChain(b.majorMode).reversed() where !m.keymap.table.isEmpty {
                t += "\(m.name):\n" + m.keymap.flatten().map { "  \($0.0.padding(toLength: 16, withPad: " ", startingAt: 0)) \($0.1)" }.joined(separator: "\n") + "\n\n"
            }
            t += "全体:\n" + e.globalMap.flatten().map { "  \($0.0.padding(toLength: 16, withPad: " ", startingAt: 0)) \($0.1)" }.joined(separator: "\n") + "\n"
            e.showHelp(t); return .null
        }
        define("help-for-help", doc: "ヘルプのキーの一覧（<f1> <f1>）", recordable: false) { e, _ in
            e.showHelp("""
            ヘルプ（<f1> の後に打つ。nem では C-h は後ろの 1 文字を消すキーのまま）

              <f1> k    キーの説明（describe-key）
              <f1> c    キーのコマンド名だけ（describe-key-briefly）
              <f1> w    コマンドのキー（where-is）
              <f1> x    コマンドの説明（describe-command。<f1> f も同じ）
              <f1> o    設定項目の説明（describe-option。<f1> v も同じ）
              <f1> a    名前・説明でコマンドを探す（apropos-command）
              <f1> m    いまのモードの説明（describe-mode）
              <f1> b    いま効くキーの一覧（describe-bindings）
              <f1> t    基本の操作の一覧（help-with-tutorial）

            M-x のあと TAB・SPC でコマンド名を補完できる。
            """)
            return .null
        }
        define("help-with-tutorial", doc: "nem の基本の操作の一覧（Survival Card と同じ粒度・<f1> t。本格的なチュートリアルは後で）",
               recordable: false) { e, _ in
            let b = e.buffer(named: "*nem Survival Card*") ?? e.createBuffer("*nem Survival Card*")
            if b.majorMode != "help-mode" { try? e.setMajorMode(b, "help-mode") }
            b.readOnly = false
            b.setText(e.survivalCardText())
            b.readOnly = true
            b.modified = false
            e.switchTo(b)
            e.point = 0
            return .null
        }
    }
}
