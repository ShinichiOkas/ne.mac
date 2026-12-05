import Foundation

// マウス事象とコマンド（keys.md §1.3・ad1-commands §8.1・display.md §8・S-84・S-93）

extension Editor {
    // MARK: - 窓 ID 解決

    /// 事象・コマンド引数の window 番号を解決する。
    /// nil → 選んでいる窓、0 → ミニバッファ窓（開いていなければ nil）、1 以上 → allWindows から検索（無ければ誤り）
    func resolveMouseWindow(_ id: Int?) throws -> Window? {
        guard let id else { return selectedWindow }
        if id == 0 {
            return minibufferActive ? minibufferWindow : nil
        }
        if let w = allWindows.first(where: { $0.id == id }) { return w }
        throw EditorError("No such window: \(id)")
    }

    /// 語の選択範囲（forward-word と同じ語の定義: isWordChar）。2 回押し用
    private func wordRangeAt(_ pos: Int, in b: Buffer) -> Range<Int> {
        guard b.count > 0 else { return 0..<0 }
        let p = min(pos, b.count - 1)
        let isWord = isWordChar(b.chars[p])
        var lo = p
        while lo > 0 && isWordChar(b.chars[lo - 1]) == isWord { lo -= 1 }
        var hi = p + 1
        while hi < b.count && isWordChar(b.chars[hi]) == isWord { hi += 1 }
        return lo..<hi
    }

    /// 行の選択範囲（改行を含む）。3 回押し用
    private func lineRangeAt(_ pos: Int, in b: Buffer) -> Range<Int> {
        let p = b.clamp(pos)
        let line = b.line(of: p)
        let ls = b.lineStart(line)
        let le = min(b.count, b.lineEnd(line) + 1)
        return ls..<le
    }

    // MARK: - 事象の入口（handleEvent）

    /// 位置つき事象（マウスなど）をキーマップで引き、持ち物をコマンド引数に解決して実行する（keys.md §1.3）
    public func handleEvent(_ event: String, context: [String: Value] = [:]) {
        let seq = Keymap.parse(event)
        guard !seq.isEmpty else { return }
        let isPress = seq.last.map { $0.contains("down-mouse") } ?? false

        if isPress && pendingKeys.isEmpty && !minibufferActive && !prefixPending { echo = "" }

        // 1. 押す系の事象は、最上位のキー状態に割り当てが無ければ状態を終えて通常処理へ（keys.md §1.3）
        if isPress, let st = keyStates.last {
            if case .command(let cmd)? = st.keymap.lookup(sequence: seq, predicate: evalKeyWhen) {
                dispatchEventCommand(cmd, event: event, context: context)
                return
            }
            if case .exitAndProcess = st.unbound {
                _ = popKeyState(named: st.name)
                st.onExit?(self)
            } else if case .call(let cmd) = st.unbound {
                dispatchEventCommand(cmd, event: event, context: context)
                return
            }
        }

        // 2. 事象の対象窓を特定（省略時は selectedWindow）
        let targetWin: Window
        if let wid = context["window"]?.intValue {
            if wid == 0 {
                if minibufferActive { targetWin = minibufferWindow }
                else { return }
            } else if let found = allWindows.first(where: { $0.id == wid }) {
                targetWin = found
            } else {
                targetWin = selectedWindow
            }
        } else {
            targetWin = selectedWindow
        }

        // 3. char モードの端末バッファなら terminal-char を引き、無ければ terminal-mouse へ
        if targetWin !== minibufferWindow, let t = targetWin.buffer.terminal, t.charMode {
            if let tc = namedKeymaps["terminal-char"] {
                if case .command(let cmd)? = tc.lookup(sequence: seq, predicate: evalKeyWhen) {
                    dispatchEventCommand(cmd, event: event, context: context)
                    return
                }
                let passed = seq.first.map { tc.passThroughKeys.contains($0) } ?? false
                if !passed {
                    dispatchEventCommand("terminal-mouse", event: event, context: context)
                    return
                }
            }
        }

        // 4. 通常のキーマップ引き（事象の窓のバッファのモードを引く）
        let binding = resolveEventBinding(seq, window: targetWin)
        guard case .command(let cmd)? = binding else {
            // 未割り当てのマウスの事象は捨てる（is undefined・ビープを出さない）
            return
        }
        dispatchEventCommand(cmd, event: event, context: context)
    }

    private func resolveEventBinding(_ seq: [String], window w: Window) -> Keymap.Binding? {
        if w === minibufferWindow {
            let mbMap: Keymap = (minibufferCompletion?.spaceCompletes == true)
                ? (namedKeymaps["minibuffer-completion"] ?? minibufferMap)
                : minibufferMap
            return mbMap.lookup(sequence: seq, predicate: evalKeyWhen)
                ?? globalMap.lookup(sequence: seq, predicate: evalKeyWhen)
        }
        let b = w.buffer
        let inTerminal = b.terminal != nil
        return (inTerminal ? terminalMap.lookup(sequence: seq, predicate: evalKeyWhen) : nil)
            ?? modeLookup(b, seq)
            ?? globalMap.lookup(sequence: seq, predicate: evalKeyWhen)
    }

    private func dispatchEventCommand(_ name: String, event: String, context: [String: Value]) {
        guard let c = commands[name] else { return }
        var raw: [String: Value] = [:]
        for p in c.params {
            if let v = context[p.name] { raw[p.name] = v }
        }
        let savedEvent = lastEventName
        lastEventName = event
        defer { lastEventName = savedEvent }
        do {
            _ = try execute(c, validate(c, raw), interactive: true)
        } catch let e as EditorError {
            signal(e)
        } catch {
            signal(EditorError("\(error)"))
        }
    }

    // MARK: - マウス・OS 連携コマンドの登録

    func registerMouseCommands() {
        let winParam = Param("window", .int, "事象の窓の番号（窓の id。0 はミニバッファの窓。省略で選んでいる窓）", default: .null)
        let posParam = Param("position", .int, "ポイントを置く位置（0 始まり）。範囲の外は端に丸める")

        define("mouse-drag-region",
               doc: "マウスで押した（<down-mouse-1>）: 窓を選び、ポイントを押した位置に置き、マークを外す。click-count が 2 なら押した所の語（forward-word と同じ語の定義）、3 なら行（改行を含む）を領域にする。ミニバッファの入力を押したら、そこにポイントを置いてミニバッファを選ぶ。事象の窓・位置・押した回数は呼び出しの文脈から引数に解決して呼ぶ（記録しない。外の口からは window・position を明示して呼べる）",
               params: [winParam, posParam,
                        Param("click-count", .int, "押した回数（2 で語・3 で行を選ぶ。1 は選ばない）", default: .int(1))],
               returns: "移った位置（ミニバッファが開いていないのにミニバッファの窓を指したときは null）",
               returnType: "integer|null",
               recordable: false) { e, a in
            guard let w = try e.resolveMouseWindow(a["window"]?.intValue) else { return .null }
            let clicks = a["click-count"]?.intValue ?? 1
            let pos = w.buffer.clamp(a.int("position"))
            if w === e.minibufferWindow {
                e.pendingRegionDrag = nil
                e.selectedWindow = e.minibufferWindow
                w.goto(pos)
                return .int(w.point.position)
            }
            if e.minibufferActive && e.selectedWindow === e.minibufferWindow {
                e.selectedWindow = w
            }
            e.selectWindow(w)
            let b = w.buffer
            // mouse-drag-and-drop-region が真で、活性領域の中を 1 回押ししたときは領域を残してドラッグ開始を保留
            if clicks == 1 && e.boolOption("mouse-drag-and-drop-region", in: b),
               b.markActive, let m = b.mark {
                let r = min(m.position, w.point.position)..<max(m.position, w.point.position)
                if !r.isEmpty && pos >= r.lowerBound && pos < r.upperBound {
                    e.pendingRegionDrag = (window: w, range: r, downPos: pos)
                    return .int(w.point.position)
                }
            }
            e.pendingRegionDrag = nil
            if clicks == 2 {
                let r = e.wordRangeAt(pos, in: b)
                b.mark = b.makeMarker(r.lowerBound)
                b.markActive = true
                w.goto(r.upperBound)
                return .int(w.point.position)
            }
            if clicks >= 3 {
                let r = e.lineRangeAt(pos, in: b)
                b.mark = b.makeMarker(r.lowerBound)
                b.markActive = true
                w.goto(r.upperBound)
                return .int(w.point.position)
            }
            b.markActive = false
            w.goto(pos)
            return .int(w.point.position)
        }

        define("mouse-set-region",
               doc: "ドラッグで領域を作る（<drag-motion-mouse-1>・<drag-mouse-1>）。start から position までを領域にする（記録しない）",
               params: [winParam,
                        Param("start", .int, "引き始めの位置（押した位置。0 始まり）"),
                        Param("position", .int, "今の位置（0 始まり）")],
               returns: "移った位置（何もしなかったときは null）",
               returnType: "integer|null",
               recordable: false) { e, a in
            guard let w = try e.resolveMouseWindow(a["window"]?.intValue) else { return .null }
            let start = w.buffer.clamp(a.int("start"))
            let pos = w.buffer.clamp(a.int("position"))
            // 活性領域の中からのドラッグ保留中
            if let drag = e.pendingRegionDrag, drag.window === w {
                if e.lastEventName == "<drag-motion-mouse-1>" {
                    // ドラッグ途中は領域を維持するだけ
                    return .null
                }
                e.pendingRegionDrag = nil
                var dArgs: [String: Value] = ["position": .int(pos)]
                if let wid = a["window"] { dArgs["window"] = wid }
                return try e.call("mouse-drag-and-drop-region", dArgs)
            }
            if start == pos { return .null }
            if w === e.minibufferWindow {
                e.selectedWindow = e.minibufferWindow
            } else {
                if e.minibufferActive && e.selectedWindow === e.minibufferWindow { e.selectedWindow = w }
                e.selectWindow(w)
            }
            w.buffer.mark = w.buffer.makeMarker(start)
            w.buffer.markActive = true
            w.goto(pos)
            return .int(w.point.position)
        }

        define("mouse-set-point",
               doc: "マウスでクリックした位置へポイントを移す（<mouse-1>）。窓を選び、マークの強調を外す（記録しない）",
               params: [winParam, posParam],
               returns: "移った位置（ミニバッファが開いていないのにミニバッファの窓を指したときは null）",
               returnType: "integer|null",
               recordable: false) { e, a in
            guard let w = try e.resolveMouseWindow(a["window"]?.intValue) else { return .null }
            e.pendingRegionDrag = nil
            let pos = w.buffer.clamp(a.int("position"))
            if w === e.minibufferWindow {
                e.selectedWindow = e.minibufferWindow
                w.goto(pos)
                return .int(w.point.position)
            }
            if e.minibufferActive && e.selectedWindow === e.minibufferWindow { e.selectedWindow = w }
            e.selectWindow(w)
            w.buffer.markActive = false
            w.goto(pos)
            return .int(w.point.position)
        }

        define("mouse-select-window",
               doc: "マウスで窓を選ぶだけ（モードラインの押下・左でないボタンの押下）。ミニバッファが開いていればそこから出る。ミニバッファの窓（window が 0）は何もしない（記録しない）",
               params: [winParam],
               recordable: false) { e, a in
            e.pendingRegionDrag = nil
            guard let w = try e.resolveMouseWindow(a["window"]?.intValue) else { return .null }
            if w === e.minibufferWindow { return .null }
            if e.minibufferActive && e.selectedWindow === e.minibufferWindow { e.selectedWindow = w }
            e.selectWindow(w)
            return .null
        }

        define("mouse-drag-and-drop-region",
               doc: "選んだ範囲（領域）の文字を位置 position へ動かす（マウスの範囲の引きずり。設定項目 mouse-drag-and-drop-region が真のとき、範囲の中を押して引いて離すと <drag-mouse-1> の mouse-set-region がこれを呼ぶ。Emacs の mouse-drag-and-drop-region）。範囲が無い・position が範囲の中なら何もしない",
               params: [Param("window", .int, "押した窓の番号（窓 id。省略で選んでいる窓）", default: .null),
                        Param("position", .int, "文字を動かす先の位置（0 始まり）")],
               returns: "動かした後の領域の頭の位置（動かさなかったとき null）",
               returnType: "integer|null",
               recordable: false) { e, a in
            guard let w = try e.resolveMouseWindow(a["window"]?.intValue), w !== e.minibufferWindow else { return .null }
            let b = w.buffer
            guard b.markActive, let m = b.mark else { return .null }
            let r = min(m.position, w.point.position)..<max(m.position, w.point.position)
            guard !r.isEmpty else { return .null }
            let dest = b.clamp(a.int("position"))
            if dest >= r.lowerBound && dest <= r.upperBound { return .null }
            if b.readOnly { throw EditorError("Buffer is read-only: \(b.name)") }
            try e.checkSupersessionForModify(b)
            let text = b.text(r)
            let len = text.count
            b.undoBoundary()
            let newStart: Int
            if dest > r.upperBound {
                b.delete(r)
                newStart = dest - len
                b.insert(text, at: newStart)
            } else {
                b.delete(r)
                newStart = dest
                b.insert(text, at: newStart)
            }
            b.mark = b.makeMarker(newStart)
            b.markActive = true
            w.goto(newStart + len)
            return .int(newStart)
        }

        define("mwheel-scroll",
               doc: "マウスのホイールで窓を動かす（窓は選ばない）。rows は表示行の数（負は前・上へ。ポイントは窓の中へ寄せる。display.md §8）、columns は桁の数（負は左へ。手の横スクロール。折り返す表示では動かない）。columns があれば横、無ければ縦（rows は省略で 3）。横のホイールと Shift+ホイールは columns（記録しない）",
               params: [winParam,
                        Param("rows", .int, "縦に動かす表示行の数（符号つき。下が正。省略で 3）", default: .null),
                        Param("columns", .int, "横に動かす桁の数（符号つき。右が正）。あれば縦ではなく横", default: .null)],
               recordable: false) { e, a in
            guard let w = try e.resolveMouseWindow(a["window"]?.intValue), w !== e.minibufferWindow else { return .null }
            if let cols = a["columns"]?.intValue {
                _ = e.scrollWindow(w, byColumns: cols)
                return .null
            }
            let rows = a["rows"]?.intValue ?? 3
            e.scrollWindow(w, byRows: rows)
            return .null
        }

        define("share-region",
               doc: "選んでいる窓の領域（C-SPC で選んだ範囲）を OS の共有の画面へ送る（メニューの共有）。範囲が無ければ「共有する範囲がありません」と出す",
               recordable: false) { e, _ in
            let b = e.currentBuffer
            guard b.markActive, let r = e.regionRange(), !r.isEmpty else {
                e.message("共有する範囲がありません（C-SPC で選ぶ）")
                return .null
            }
            let text = b.text(r)
            if let h = e.shareHandler { h(text) } else { e.clipboardWrite?(text) }
            return .null
        }

        define("drag-region",
               doc: "領域の文字を OS のドラッグで外へ出す（領域の中を左ボタンで押して引いたとき。ボタンを離していれば何もしない）",
               recordable: false) { e, _ in
            let b = e.currentBuffer
            guard b.markActive, let r = e.regionRange(), !r.isEmpty else { return .null }
            let text = b.text(r)
            e.pendingRegionDrag = nil
            if let h = e.dragRegionHandler { h(text) } else { e.clipboardWrite?(text) }
            return .null
        }
    }

    /// 活性領域内からのドラッグ開始保留中で、かつ他プログラムへの引き出し設定が両方真か（S-32・S-33）
    public var isPendingCrossProgramRegionDrag: Bool {
        guard pendingRegionDrag != nil else { return false }
        let b = currentBuffer
        return boolOption("mouse-drag-and-drop-region", in: b)
            && boolOption("mouse-drag-and-drop-region-cross-program", in: b)
    }
}
