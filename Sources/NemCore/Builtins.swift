import Foundation

/// ミニバッファで 1 つの文字列を尋ねて引数にする対話
func ask(_ param: String, _ prompt: @escaping (Editor) -> String, initial: @escaping (Editor) -> String = { _ in "" },
         secret: Bool = false, completion: ((Editor) -> CompletionTable)? = nil, prefixTo: String? = nil,
         _ convert: @escaping (Editor, String) -> Value? = { _, s in .string(s) }) -> Interactive {
    { e, prefix, proceed in
        e.readString(prompt(e), initial: initial(e), secret: secret, completion: completion?(e)) { s in
            guard let v = convert(e, s) else { e.signal(EditorError("値が読めません: \(s)")); return }
            var args: [String: Value] = [param: v]
            // 前置引数を回数などの引数へ渡す（search-forward の count。2026-11-30 に直した）
            if let k = prefixTo, let p = prefix { args[k] = .int(p) }
            proceed(args)
        }
    }
}

/// 前置引数があればそれを、無ければ尋ねる（goto-line など）
func prefixOrAsk(_ param: String, _ prompt: String) -> Interactive {
    { e, prefix, proceed in
        if let p = prefix { proceed([param: .int(p)]); return }
        e.readString(prompt) { s in
            guard let n = Int(s.trimmingCharacters(in: .whitespaces)) else { e.signal(EditorError("数ではありません: \(s)")); return }
            proceed([param: .int(n)])
        }
    }
}

extension Editor {
    /// ミニバッファに居るときは、ミニバッファを呼んだ窓のバッファ（ディレクトリなどの基準）
    public var workingBuffer: Buffer { workingWindow.buffer }

    /// 作業の窓（ミニバッファに居るときは、ミニバッファを呼んだ窓。それ以外は選ばれている窓）
    public var workingWindow: Window {
        if minibufferActive && selectedWindow === minibufferWindow, let w = minibufferReturnWindow { return w }
        return selectedWindow
    }

    /// C-x C-f などの初期値（~ で縮め、末尾に /）
    func defaultDirectory() -> String {
        (workingBuffer.defaultDirectory as NSString).abbreviatingWithTildeInPath.trimmingSlash + "/"
    }

    /// ~ を展開し、相対パスはいまのバッファのディレクトリから解く
    public func expandPath(_ p: String) -> String {
        let t = (p as NSString).expandingTildeInPath
        let abs = t.hasPrefix("/") ? t : (workingBuffer.defaultDirectory as NSString).appendingPathComponent(t)
        return (abs as NSString).standardizingPath
    }

    /// n 文字動く。端で止まったら誤り
    func moveChars(_ n: Int) throws {
        let target = point + n
        point = target
        if target < 0 { throw EditorError("Beginning of buffer") }
        if target > currentBuffer.count { throw EditorError("End of buffer") }
    }

    func checkedRange(_ a: Args) throws -> Range<Int> {
        let s = a.int("start"), t = a.int("end")
        let n = currentBuffer.count
        guard s >= 0, t >= 0, s <= n, t <= n else { throw EditorError("範囲がバッファの外です: \(s)..\(t)（長さ \(n)）") }
        return min(s, t)..<max(s, t)
    }

    /// search-forward / backward の本体。count が負なら逆向き、0 なら動かない（Emacs と同じ。2026-11-29 に直した）。
    /// マークは対話で呼ばれたときだけ置く（re-search-* と同じ規則）
    func search(_ q: String, forward fwd: Bool, count: Int) throws -> Int {
        guard !q.isEmpty else { throw EditorError("検索する文字列が空です") }
        if count == 0 { return point }
        let forward = count < 0 ? !fwd : fwd
        var p = point
        for _ in 0..<abs(count) {
            guard let r = Editor.find(Array(q), in: currentBuffer.chars, from: p, forward: forward) else {
                throw EditorError("Search failed: \"\(q)\"")
            }
            p = forward ? r.upperBound : r.lowerBound
        }
        if calledInteractively { currentBuffer.mark = currentBuffer.makeMarker(point) }
        point = p
        return p
    }

    /// describe-command の説明の文
    func describeCommandText(_ n: String) throws -> String {
        guard let c = commands[n] else { throw EditorError("\(n) は定義されていません") }
        var t = "\(c.name)\(c.implemented ? "" : "（未実装）")\n\n\(c.doc)\n"
        if let k = keysFor(n) { t += "\nキー: \(k)\n" }
        if !c.params.isEmpty {
            t += "\n引数:\n" + c.params.map { p in
                "  \(p.name) (\(p.type.rawValue)\(p.required ? "" : ", 省略可\(p.defaultValue.flatMap { $0 == .null ? nil : " 既定 \($0.jsonString)" } ?? "")")) — \(p.doc)"
            }.joined(separator: "\n") + "\n"
        }
        if !c.returns.isEmpty { t += "\n戻り値: \(c.returns)\n" }
        t += "\nマクロに記録: \(c.recordable ? "する" : "しない")\n\nツール定義:\n\(schema(c).jsonString)\n"
        return t
    }

    /// *Help* に出す
    func showHelp(_ t: String) {
        let h = buffer(named: "*Help*") ?? createBuffer("*Help*")
        if h.majorMode != "help-mode" { try? setMajorMode(h, "help-mode") }
        h.setText(t)
        h.modified = false
        showInOtherWindow(h)
    }

    public func showInOtherWindow(_ b: Buffer) {
        if layout.windows.count == 1 { splitWindow(sideBySide: false) }
        let target = layout.windows.first { $0 !== selectedWindow } ?? selectedWindow
        target.show(b)
    }

    func bufferValue(_ b: Buffer) -> Value {
        .object(["name": .string(b.name), "file": b.fileURL.map { .string($0.path) } ?? .null,
                 "modified": .bool(b.modified), "size": .int(b.count)])
    }

    // MARK: - 組み込みコマンド

    func registerBuiltinCommands() {
        let count = Param.count
        // 負を逆向きにできないもの（2026-11-29: Param.count の説明「負なら逆向き」と食い違っていたので分けた）
        let repeatCount = Param("count", .int, "繰り返し回数（C-u の前置引数）。0 なら何もしない。負は誤り（Emacs と同じ）", default: 1)
        func nonNegative(_ a: Args) throws -> Int {
            guard a.count >= 0 else { throw EditorError("Negative repetition argument \(a.count)") }
            return a.count
        }
        let start = Param("start", .int, "範囲の始め（0 始まりの文字位置）")
        let end = Param("end", .int, "範囲の終わり（この位置の手前まで）")

        // MARK: 移動
        define("forward-char", doc: "ポイントを count 文字進める", params: [count]) { e, a in
            try e.moveChars(a.count); return .null
        }
        define("backward-char", doc: "ポイントを count 文字戻す", params: [count]) { e, a in
            try e.moveChars(-a.count); return .null
        }
        define("next-line", doc: "count 行下へ（桁を保つ）", params: [count]) { e, a in
            try e.moveVertically(a.count); return .null
        }
        define("previous-line", doc: "count 行上へ（桁を保つ）", params: [count]) { e, a in
            try e.moveVertically(-a.count); return .null
        }
        define("move-beginning-of-line", doc: "行頭へ") { e, _ in
            e.point = e.currentBuffer.lineStart(e.currentBuffer.line(of: e.point)); return .null
        }
        define("move-end-of-line", doc: "行末へ") { e, _ in
            e.point = e.currentBuffer.lineEnd(e.currentBuffer.line(of: e.point)); return .null
        }
        define("beginning-of-buffer", doc: "バッファの先頭へ（元の位置にマークを置く）") { e, _ in
            e.currentBuffer.pushMark(e.point)
            e.point = 0; return .null
        }
        define("end-of-buffer", doc: "バッファの末尾へ（元の位置にマークを置く）") { e, _ in
            e.currentBuffer.pushMark(e.point)
            e.point = e.currentBuffer.count; return .null
        }
        define("forward-word", doc: "count 語進める", params: [count]) { e, a in
            for _ in 0..<abs(a.count) { e.point = a.count > 0 ? e.forwardWord(e.point) : e.backwardWord(e.point) }
            return .null
        }
        define("backward-word", doc: "count 語戻す", params: [count]) { e, a in
            for _ in 0..<abs(a.count) { e.point = a.count > 0 ? e.backwardWord(e.point) : e.forwardWord(e.point) }
            return .null
        }
        let lines = Param("lines", .int, "スクロールする行数（省略で 1 画面）", default: .null)
        // 前置引数は行数（C-u 3 C-v で 3 行。Emacs と同じ。2026-11-30 に直した）
        let prefixLines: Interactive = { _, prefix, proceed in proceed(prefix.map { ["lines": .int($0)] } ?? [:]) }
        define("scroll-up-command", doc: "下へスクロールする（C-v）", params: [lines], interactive: prefixLines) { e, a in
            let w = e.selectedWindow
            e.scrollWindow(w, byRows: a["lines"]?.intValue ?? max(1, w.visibleLines - 2)); return .null
        }
        define("scroll-down-command", doc: "上へスクロールする（M-v）", params: [lines], interactive: prefixLines) { e, a in
            let w = e.selectedWindow
            e.scrollWindow(w, byRows: -(a["lines"]?.intValue ?? max(1, w.visibleLines - 2))); return .null
        }
        define("recenter-top-bottom", doc: "ポイントの行を窓の中央に") { e, _ in
            e.selectedWindow.recenterRequested = true; return .null
        }
        define("goto-char", doc: "位置 position へ移る", params: [Param("position", .int, "0 始まりの文字位置")], returns: "移った位置（バッファの範囲に寄せたもの）",
               interactive: prefixOrAsk("position", "Goto char: ")) { e, a in
            e.point = a.int("position"); return .int(e.point)
        }
        define("goto-line", doc: "line 行目（1 始まり）の行頭へ移る", params: [Param("line", .int, "1 始まりの行番号")], returns: "移った位置",
               interactive: prefixOrAsk("line", "Goto line: ")) { e, a in
            let b = e.currentBuffer
            e.point = b.lineStart(max(0, min(b.lineCount - 1, a.int("line") - 1))); return .int(e.point)
        }

        // MARK: 挿入・削除
        define("self-insert-command", doc: "打った文字 text を count 回挿入する",
               params: [Param("text", .string, "挿入する文字列"), repeatCount]) { e, a in
            let t = a.string("text")
            e.insertAtPoint(String(repeating: t, count: try nonNegative(a)))
            e.autoFillIfNeeded()
            // モードの electric な文字（"}" など）は行を字下げし直す
            if t.count == 1, let c = t.first, e.isElectric(c, in: e.currentBuffer) {
                do { try e.indentCurrentLine() } catch { e.message("indent: \((error as? EditorError)?.message ?? "\(error)")") }
            }
            return .null
        }
        define("insert", doc: "ポイントに text を挿入し、ポイントをその後ろへ", params: [Param("text", .string, "挿入する文字列")], returns: "挿入した後の位置",
               interactive: ask("text", { _ in "Insert: " })) { e, a in
            e.insertAtPoint(a.string("text")); return .int(e.point)
        }
        define("newline", doc: "改行を count 個挿入する", params: [repeatCount]) { e, a in
            e.insertAtPoint(String(repeating: "\n", count: try nonNegative(a)))
            // モードに字下げがあれば新しい行を字下げする（electric-indent）
            if a.count > 0 && e.hasIndent(e.currentBuffer) {
                do { try e.indentCurrentLine() } catch { e.message("indent: \((error as? EditorError)?.message ?? "\(error)")") }
            }
            return .null
        }
        define("open-line", doc: "ポイントの後ろに改行を count 個入れる（ポイントは動かない）", params: [repeatCount]) { e, a in
            let p = e.point
            e.currentBuffer.insert(String(repeating: "\n", count: try nonNegative(a)), at: p)
            e.point = p; return .null
        }
        define("indent-for-tab-command", doc: "モードの規則で行を字下げする（モードに字下げが無ければタブを挿入する）") { e, _ in
            do {
                if try e.indentCurrentLine() { return .null }
            } catch {
                e.message("indent: \((error as? EditorError)?.message ?? "\(error)")")
            }
            e.insertAtPoint("\t"); return .null
        }
        define("delete-char", doc: "ポイントの後ろの count 文字を消す（負なら前）", params: [count]) { e, a in
            let p = e.point, n = a.count
            let r = n >= 0 ? p..<(p + n) : (p + n)..<p
            if r.lowerBound < 0 { throw EditorError("Beginning of buffer") }
            if r.upperBound > e.currentBuffer.count { throw EditorError("End of buffer") }
            e.currentBuffer.delete(r); return .null
        }
        define("delete-backward-char", doc: "ポイントの前の count 文字を消す", params: [count]) { e, a in
            let p = e.point, n = a.count
            let r = n >= 0 ? (p - n)..<p : p..<(p - n)
            if r.lowerBound < 0 { throw EditorError("Beginning of buffer") }
            if r.upperBound > e.currentBuffer.count { throw EditorError("End of buffer") }
            e.currentBuffer.delete(r); return .null
        }
        define("delete-region", doc: "start から end までを消す（kill ring には入れない）", params: [start, end],
               returns: "消した文字列", recordable: true) { e, a in
            .string(e.currentBuffer.delete(try e.checkedRange(a)))
        }
        define("kill-line", doc: "行末まで切り取る（行末なら改行を）。count を与えると count 行を改行ごと",
               params: [Param("count", .int, "切り取る行数（省略で行末まで）", default: .null)]) { e, a in
            let b = e.currentBuffer
            let p = e.point
            let n = a["count"]?.intValue
            // 0 以下は「行の頭（から n 行前）からポイントまで」（Emacs の C-u 0 C-k）。バッファの末尾でも使える
            if (n ?? 1) > 0 && p >= b.count { throw EditorError("End of buffer") }
            let r: Range<Int>
            if let n {
                let l = b.line(of: p)
                r = n > 0 ? p..<(l + n < b.lineCount ? b.lineStart(l + n) : b.count)
                          : b.lineStart(max(0, l + n))..<p
            } else {
                let le = b.lineEnd(b.line(of: p))
                r = p == le ? p..<(p + 1) : p..<le
            }
            e.kill(b.delete(r)); return .null
        }
        // 負なら逆向き（kill-word -1 は backward-kill-word 1 と同じ。2026-11-29 に直した。以前は負を 1 にしていた）
        define("kill-word", doc: "count 語を切り取る（負なら前の語）", params: [count]) { e, a in
            try e.killWords(a.count); return .null
        }
        define("backward-kill-word", doc: "前の count 語を切り取る（負なら後ろの語）", params: [count]) { e, a in
            try e.killWords(-a.count); return .null
        }

        // MARK: マークと領域
        define("set-mark-command", doc: "ポイントにマークを置き、領域を有効にする",
               params: [Param("arg", .int, "前置引数（C-u）。あればマークを置かず、マークへ戻って mark ring を 1 つ戻す（pop-to-mark-command）", default: .null)],
               interactive: { _, prefix, proceed in
                   proceed(prefix != nil ? ["arg": .int(prefix!)] : [:])
               }) { e, a in
            let b = e.currentBuffer
            if a["arg"]?.intValue != nil {
                // C-u C-SPC: pop-to-mark-command（concepts §4.2・S-88）
                guard let m = b.mark else { throw EditorError("No mark set in this buffer") }
                let popped = (e.point == m.position)
                e.point = m.position
                if !b.markRing.isEmpty {
                    let next = b.markRing.removeFirst()
                    b.markRing.append(m)
                    b.mark = next
                }
                if popped { e.message("Mark popped") }
                return .null
            }
            // C-SPC を続けて打ったときは mark ring に積まず領域の有効・無効を切り替え（concepts §4.2・97a2eb7）
            if e.lastCommand == "set-mark-command", b.mark != nil {
                b.markActive.toggle()
                e.message(b.markActive ? "Mark activated" : "Mark deactivated")
                return .null
            }
            b.pushMark(e.point)
            b.markActive = true
            e.message("Mark set"); return .null
        }
        define("set-mark", doc: "位置 position にマークを置き、領域を有効にする", params: [Param("position", .int, "0 始まりの文字位置")]) { e, a in
            e.currentBuffer.mark = e.currentBuffer.makeMarker(a.int("position"))
            e.currentBuffer.markActive = true; return .null
        }
        define("exchange-point-and-mark", doc: "ポイントとマークを入れ替える") { e, _ in
            guard let m = e.currentBuffer.mark else { throw EditorError("No mark set in this buffer") }
            let p = e.point
            e.point = m.position
            m.position = p
            e.currentBuffer.markActive = true; return .null
        }
        define("mark-whole-buffer", doc: "バッファ全体を領域にする") { e, _ in
            e.currentBuffer.pushMark(e.currentBuffer.count)
            e.currentBuffer.markActive = true
            e.point = 0; return .null
        }
        define("kill-region", doc: "領域を切り取る") { e, _ in
            guard let r = e.regionRange() else { throw EditorError("The mark is not set now, so there is no region") }
            e.kill(e.deleteRegion(r))
            e.currentBuffer.markActive = false; return .null
        }
        define("kill-ring-save", doc: "領域をコピーする") { e, _ in
            guard let r = e.regionRange() else { throw EditorError("The mark is not set now, so there is no region") }
            e.kill(e.currentBuffer.text(r))
            e.currentBuffer.markActive = false
            e.message("Saved text from region"); return .null
        }
        define("yank", doc: "最後に切り取った（他のアプリでコピーした）文字列を貼る（端末では端末へ貼る）") { e, _ in
            if let t = e.currentBuffer.terminal, t.charMode {
                return try e.call("terminal-paste")
            }
            if e.currentBuffer.readOnly { throw EditorError("Buffer is read-only: \(e.currentBuffer.name)") }
            if let clip = e.clipboardRead?(), clip != e.lastClipboardRead, !clip.isEmpty {
                e.killRing.append(clip)
                e.lastClipboardRead = clip
            }
            guard let t = e.killRing.last else { throw EditorError("Kill ring is empty") }
            let start = e.point
            e.currentBuffer.pushMark(start)
            e.insertAtPoint(t)
            // M-y が入れ替える範囲
            e.yankRange = start..<e.point
            e.yankIndex = e.killRing.count - 1
            return .null
        }
        define("undo", doc: "count 回取り消す",
               params: [Param("count", .int, "取り消す回数（C-u の前置引数）。1 未満は 1（負の逆向きは無い）", default: 1)]) { e, a in
            for _ in 0..<max(1, a.count) {
                guard let p = e.currentBuffer.undoOnce() else { throw EditorError("No further undo information") }
                e.point = p
            }
            e.message("Undo"); return .null
        }
        define("keyboard-quit", doc: "いまの操作をやめる", recordable: false) { e, _ in
            e.cancelPendingAsyncGreps()
            e.pendingKeys.removeAll()
            e.prefixState = nil
            _ = e.popKeyState(named: "universal-argument")
            _ = e.popKeyState(named: "kmacro-repeat")
            if let st = e.topKeyState(named: "y-or-n-p") {
                _ = e.popKeyState(named: st.name)
                e.message("Quit")
                e.beepHandler?()
                return .null
            }
            if let st = e.topKeyState(named: "supersession-threat") {
                _ = e.popKeyState(named: st.name)
                e.message("Quit")
                e.beepHandler?()
                return .null
            }
            e.keyboardQuitHandler?()
            e.currentBuffer.markActive = false
            if e.minibufferActive && e.selectedWindow === e.minibufferWindow {
                e.exitMinibuffer(abort: true)
            } else if e.definingMacro != nil {
                // マクロの記録中なら記録をやめる（ミニバッファの C-g はミニバッファを閉じるだけ）
                e.definingMacro = nil
                e.message("Keyboard macro aborted")
            } else {
                e.message("Quit")
            }
            e.beepHandler?(); return .null
        }

        define("keyboard-escape-quit", doc: "いまの「状態」を抜ける（ESC ESC ESC）: ミニバッファを閉じる・領域の強調をやめる・ほかの窓を閉じる、のどれか一つ（Emacs と同じ順）",
               recordable: false) { e, _ in
            e.pendingKeys.removeAll()
            e.prefixState = nil
            if e.minibufferActive {
                e.exitMinibuffer(abort: true)
            } else if e.currentBuffer.markActive {
                e.currentBuffer.markActive = false
            } else if e.layout.windows.count > 1 {
                e.deleteOtherWindows()
            }
            return .null
        }

        // MARK: 状態を読む（AD-1: ツールが見るための操作）
        define("point", doc: "ポイントの位置を返す", returns: "0 始まりの文字位置", recordable: false) { e, _ in .int(e.point) }
        define("buffer-string", doc: "バッファの全文を返す", returns: "全文", recordable: false) { e, _ in .string(e.currentBuffer.string) }
        define("buffer-substring", doc: "start から end までの文字列を返す", params: [start, end], returns: "文字列",
               recordable: false) { e, a in .string(e.currentBuffer.text(try e.checkedRange(a))) }
        define("buffer-name", doc: "いまのバッファの名前を返す", returns: "名前", recordable: false) { e, _ in .string(e.currentBuffer.name) }
        define("buffer-info", doc: "いまのバッファの状態を返す",
               returns: "{name, file, modified, size, point, mark, line, column, lines}", recordable: false) { e, _ in
            let b = e.currentBuffer
            guard case .object(var o) = e.bufferValue(b) else { return .null }
            o["point"] = .int(e.point)
            o["mark"] = b.mark.map { .int($0.position) } ?? .null
            o["line"] = .int(b.line(of: e.point) + 1)
            o["column"] = .int(b.column(of: e.point))
            o["lines"] = .int(b.lineCount)
            return .object(o)
        }
        define("buffer-list", doc: "開いているバッファの一覧を返す", returns: "[{name, file, modified, size}]",
               recordable: false) { e, _ in .list(e.buffers.map(e.bufferValue)) }
        define("region", doc: "領域を返す（マークが無ければ null。active は強調されている＝使ってよい領域か）", returns: "{start, end, text, active} か null",
               recordable: false) { e, _ in
            guard let r = e.regionRange() else { return .null }
            return .object(["start": .int(r.lowerBound), "end": .int(r.upperBound), "text": .string(e.currentBuffer.text(r)),
                            "active": .bool(e.currentBuffer.markActive)])
        }
        define("window-list", doc: "窓の一覧を返す", returns: "[{index, buffer, point, selected, hscroll}]", recordable: false) { e, _ in
            let active = e.selectedWindow === e.minibufferWindow ? (e.minibufferReturnWindow ?? e.layout.windows.first) : e.selectedWindow
            return .list(e.layout.windows.enumerated().map { i, w in
                .object(["index": .int(i), "buffer": .string(w.buffer.name), "point": .int(w.point.position),
                         "selected": .bool(w === active), "hscroll": .int(w.hscroll)])
            })
        }
        define("current-message", doc: "エコー領域の文言を返す", returns: "文言", recordable: false) { e, _ in .string(e.echo) }

        // MARK: ファイル
        let path = Param("path", .string, "ファイルのパス（ホームの省略記法可）")
        define("find-file",
               doc: "ファイルを開いて表示する（無ければ新しいバッファ）。line があればその行（column があればその桁）へ移り、窓の中央に寄せる（OS の「開く」の操作・コマンドラインの +行 もこのコマンドを呼ぶ）",
               params: [path,
                        Param("line", .int, "移る行（1 始まり。範囲の外は端に丸める。省略で動かさない）", default: .null),
                        Param("column", .int, "移る桁（1 始まり。行の端に丸める。line があるときだけ。省略で 1）", default: .null)],
               returns: "バッファ名",
               interactive: ask("path", { _ in "Find file: " }, initial: { $0.defaultDirectory() }, completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory) })) { e, a in
            // ディレクトリなら Dired で開く
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: e.expandPath(a.string("path")), isDirectory: &isDir), isDir.boolValue {
                return .string(try e.dired(a.string("path")).name)
            }
            let b = try e.findFile(a.string("path"), display: e.switchTo)
            if let l = a["line"]?.intValue {
                let line = max(0, min(b.lineCount - 1, l - 1))
                let col = max(0, (a["column"]?.intValue ?? 1) - 1)
                e.point = min(b.lineEnd(line), b.lineStart(line) + col)
                e.selectedWindow.recenterRequested = true
            }
            return .string(b.name)
        }
        define("save-buffer", doc: "バッファを保存する。ファイルが無ければ path に",
               params: [Param("path", .string, "保存先（ファイルの無いバッファだけ）", default: .null)],
               interactive: { e, _, proceed in
                   let b = e.currentBuffer
                   if let url = b.fileURL {
                       if b.modified && e.diskChangeState(of: b, checkContent: false).changed {
                           e.readYesOrNo("\(url.lastPathComponent) has changed since visited or saved.  Save anyway? ") { ok in
                               if ok {
                                   e.saveOverwriteConfirmed = true
                                   proceed([:])
                               } else {
                                   e.message("Save not confirmed")
                               }
                           }
                           return
                       }
                       proceed([:])
                       return
                   }
                   ask("path", { _ in "File to save in: " }, initial: { $0.defaultDirectory() }, completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory) })(e, nil) { raw in
                       guard let p = raw["path"]?.stringValue else { return }
                       let abs = URL(fileURLWithPath: e.expandPath(p)).standardizedFileURL.path
                       if FileManager.default.fileExists(atPath: abs) {
                           e.readYOrN("File `\(abs)' exists; overwrite? ") { ok in
                               if ok { proceed(raw) } else { e.message("Canceled") }
                           }
                       } else {
                           proceed(raw)
                       }
                   }
               }) { e, a in
            let confirmed = e.saveOverwriteConfirmed
            e.saveOverwriteConfirmed = false
            let b = e.currentBuffer
            if let p = a["path"]?.stringValue {
                let url = URL(fileURLWithPath: e.expandPath(p)).standardizedFileURL
                b.setFile(url)
                if b.name != url.lastPathComponent { b.name = e.uniqueBufferName(url.lastPathComponent) }
                e.setModeFromFileName(b)
            } else if b.fileURL == nil {
                throw EditorError("Buffer has no file（path を与える）")
            } else if !b.modified {
                e.message("(No changes need to be saved)"); return .null
            } else if !confirmed && e.diskChangeState(of: b, checkContent: false).changed {
                throw EditorError("\(b.fileURL!.lastPathComponent) has changed since visited or saved; save not confirmed")
            }
            try e.save(b); return .null
        }
        define("write-file", doc: "バッファを path に保存し、以後そのファイルにする", params: [path],
               interactive: { e, _, proceed in
                   ask("path", { _ in "Write file: " }, initial: { $0.defaultDirectory() }, completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory) })(e, nil) { raw in
                       guard let p = raw["path"]?.stringValue else { return }
                       let abs = URL(fileURLWithPath: e.expandPath(p)).standardizedFileURL.path
                       if FileManager.default.fileExists(atPath: abs) {
                           e.readYOrN("File `\(abs)' exists; overwrite? ") { ok in
                               if ok { proceed(raw) } else { e.message("Canceled") }
                           }
                       } else {
                           proceed(raw)
                       }
                   }
               }) { e, a in
            let b = e.currentBuffer
            let url = URL(fileURLWithPath: e.expandPath(a.string("path"))).standardizedFileURL
            b.setFile(url)
            if b.name != url.lastPathComponent { b.name = e.uniqueBufferName(url.lastPathComponent) }
            e.setModeFromFileName(b)
            try e.save(b); return .null
        }
        define("save-buffers-kill-terminal", doc: "終了する（未保存があれば確かめる）", recordable: false) { e, _ in
            let dirty = e.buffers.filter { $0.modified && $0.fileURL != nil }
            if dirty.isEmpty { e.quitHandler?(); return .null }
            e.readString("Modified buffers exist (\(dirty.map(\.name).joined(separator: ", "))); exit anyway? (yes or no) ") { ans in
                if ans.lowercased().hasPrefix("y") { e.quitHandler?() } else { e.message("") }
            }
            return .null
        }

        // MARK: ディレクトリ
        define("cd", doc: "いまのバッファのカレントディレクトリ（default-directory）を directory にする",
               params: [Param("directory", .string, "ディレクトリ（ホームの省略記法可・相対ならいまのディレクトリから）")],
               returns: "新しいディレクトリ",
               interactive: ask("directory", { _ in "Change default directory: " }, initial: { $0.defaultDirectory() },
                                completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory, directoriesOnly: true) })) { e, a in
            let d = e.expandPath(a.string("directory"))
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: d, isDirectory: &isDir), isDir.boolValue else {
                throw EditorError("\(a.string("directory")) is not a directory")
            }
            e.currentBuffer.defaultDirectory = d
            e.message("Directory \((d as NSString).abbreviatingWithTildeInPath)/")
            return .string(d)
        }
        define("pwd", doc: "いまのバッファのカレントディレクトリを示す", returns: "ディレクトリ", recordable: false) { e, _ in
            let d = e.currentBuffer.defaultDirectory
            e.message("Directory \((d as NSString).abbreviatingWithTildeInPath)/")
            return .string(d)
        }

        // MARK: バッファ
        define("switch-to-buffer", doc: "名前 name のバッファへ切り替える（無ければ作る）",
               params: [Param("name", .string, "バッファ名")], returns: "バッファ名",
               interactive: { e, _, proceed in
                   let def = e.otherBuffer()?.name ?? "*scratch*"
                   e.readString("Switch to buffer (default \(def)): ", completion: .buffers(e)) { n in proceed(["name": .string(n.isEmpty ? def : n)]) }
               }) { e, a in
            let n = a.string("name")
            let b = e.buffer(named: n) ?? e.createBuffer(n)
            e.switchTo(b); return .string(b.name)
        }
        define("kill-buffer", doc: "バッファを閉じる（省略でいまのバッファ）",
               params: [Param("name", .string, "バッファ名", default: .null)],
               interactive: { e, _, proceed in
                   let cur = e.currentBuffer.name
                   e.readString("Kill buffer (default \(cur)): ",
                                completion: CompletionTable.buffers(e).with { $0.requireMatch = true }) { n in
                       let targetName = n.isEmpty ? cur : n
                       guard let b = e.buffer(named: targetName), b.fileURL != nil && b.modified else {
                           proceed(["name": .string(targetName)])
                           return
                       }
                       let tbl = CompletionTable.list(["yes", "no", "save and then kill"])
                           .with { $0.requireMatch = true; $0.spaceCompletes = false }
                       e.minibufferIsYesOrNo = true
                       e.readString("Buffer \(b.name) modified; kill anyway? (yes/no/save and then kill) ", completion: tbl) { ans in
                           switch ans {
                           case "yes":
                               proceed(["name": .string(b.name)])
                           case "no":
                               return
                           case "save and then kill":
                               let doSaveAndKill: () -> Void = {
                                   do {
                                       try e.save(b)
                                       proceed(["name": .string(b.name)])
                                   } catch let err as EditorError {
                                       e.signal(err)
                                   } catch {
                                       e.signal(EditorError("\(error)"))
                                   }
                               }
                               if let url = b.fileURL, e.diskChangeState(of: b, checkContent: false).changed {
                                   e.readYesOrNo("\(url.lastPathComponent) has changed since visited or saved.  Save anyway? ") { ok in
                                       if ok { doSaveAndKill() } else { e.message("Save not confirmed") }
                                   }
                               } else {
                                   doSaveAndKill()
                               }
                           default:
                               return
                           }
                       }
                   }
               }) { e, a in
            let n = a["name"]?.stringValue ?? e.currentBuffer.name
            guard let b = e.buffer(named: n) else { throw EditorError("No such buffer: \(n)") }
            e.killBuffer(b); return .null
        }
        define("list-buffers", doc: "バッファの一覧を *Buffer List* に出す（RET・f でその行のバッファへ）") { e, _ in
            // 名前は切らない。列の幅は最も長い名前に合わせる（20 字より短くはしない。2026-11-29 に直した）
            let w = max(20, e.buffers.map { $0.name.count }.max() ?? 0)
            func pad(_ s: String) -> String { s + String(repeating: " ", count: max(0, w - s.count)) }
            var lines = [" MR \(pad("Buffer"))  Size  File", " -- \(pad("------"))  ----  ----"]
            var items: [Int: String] = [:]
            for b in e.buffers {
                let flag = (b === e.currentBuffer ? "." : " ") + (b.modified ? "*" : " ")
                items[lines.count] = b.name
                lines.append(" \(flag) \(pad(b.name)) \(String(b.count).leftPadded(6))  \(b.fileURL?.path ?? "")")
            }
            let list = e.buffer(named: "*Buffer List*") ?? e.createBuffer("*Buffer List*")
            if list.majorMode != "buffer-menu-mode" { try? e.setMajorMode(list, "buffer-menu-mode") }
            list.revertHandler = { e in _ = try e.call("list-buffers") }
            list.setText(lines.joined(separator: "\n") + "\n")
            list.lineItems = items
            list.modified = false
            e.showInOtherWindow(list); return .null
        }
        define("buffer-menu-this-window", doc: "*Buffer List* のポイントの行のバッファをこの窓に出す（RET・f）", returns: "バッファ名") { e, _ in
            let b = e.currentBuffer
            guard let n = b.lineItems[b.line(of: e.point)] else { throw EditorError("この行にバッファはありません") }
            guard let t = e.buffer(named: n) else { throw EditorError("No such buffer: \(n)") }
            e.switchTo(t); return .string(t.name)
        }

        // MARK: 窓
        define("split-window-below", doc: "窓を上下に分ける") { e, _ in e.splitWindow(sideBySide: false); return .null }
        define("split-window-right", doc: "窓を左右に分ける") { e, _ in e.splitWindow(sideBySide: true); return .null }
        define("other-window", doc: "count 個先の窓を選ぶ", params: [count]) { e, a in e.otherWindow(a.count); return .null }
        define("delete-window", doc: "いまの窓を閉じる") { e, _ in try e.deleteWindow(e.selectedWindow); return .null }
        define("delete-other-windows", doc: "いまの窓だけにする") { e, _ in e.deleteOtherWindows(); return .null }

        // MARK: 別の窓で開く・閉じる（C-x 4。concepts.md §7.4）
        let owPath = Param("path", .string, "ファイルのパス（ホームの省略記法可）")
        define("find-file-other-window", doc: "ファイルを別の窓で開く（C-x 4 f）",
               params: [owPath], returns: "バッファ名",
               interactive: ask("path", { _ in "Find file in other window: " }, initial: { $0.defaultDirectory() },
                                completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory) })) { e, a in
            var isDir: ObjCBool = false
            let p = e.expandPath(a.string("path"))
            if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                return .string(try e.dired(p) { e.displayInOtherWindow($0, select: true) }.name)
            }
            let b = try e.findFile(p) { e.displayInOtherWindow($0, select: true) }
            return .string(b.name)
        }
        define("find-file-read-only-other-window", doc: "ファイルを別の窓で読み取り専用として開く（C-x 4 r）",
               params: [owPath], returns: "バッファ名",
               interactive: ask("path", { _ in "Find file read-only in other window: " }, initial: { $0.defaultDirectory() },
                                completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory) })) { e, a in
            var isDir: ObjCBool = false
            let p = e.expandPath(a.string("path"))
            if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                return .string(try e.dired(p) { e.displayInOtherWindow($0, select: true) }.name)
            }
            let b = try e.findFile(p) { e.displayInOtherWindow($0, select: true) }
            b.readOnly = true
            b.readOnlyByUser = true
            return .string(b.name)
        }
        define("switch-to-buffer-other-window", doc: "バッファを別の窓で出す（C-x 4 b）",
               params: [Param("name", .string, "バッファ名")], returns: "バッファ名",
               interactive: { e, _, proceed in
                   let def = e.otherBuffer()?.name ?? "*scratch*"
                   e.readString("Switch to buffer in other window (default \(def)): ", completion: .buffers(e)) { n in
                       proceed(["name": .string(n.isEmpty ? def : n)])
                   }
               }) { e, a in
            let n = a.string("name")
            let b = e.buffer(named: n) ?? e.createBuffer(n)
            e.displayInOtherWindow(b, select: true)
            return .string(b.name)
        }
        define("display-buffer", doc: "バッファを別の窓に表示する（選択は変えない）（C-x 4 C-o）",
               params: [Param("name", .string, "バッファ名")], returns: "バッファ名",
               interactive: { e, _, proceed in
                   let def = e.otherBuffer()?.name ?? "*scratch*"
                   e.readString("Display buffer (default \(def)): ", completion: .buffers(e)) { n in
                       proceed(["name": .string(n.isEmpty ? def : n)])
                   }
               }) { e, a in
            let n = a.string("name")
            let b = e.buffer(named: n) ?? e.createBuffer(n)
            e.displayInOtherWindow(b, select: false)
            return .string(b.name)
        }
        define("dired-other-window", doc: "Dired を別の窓で開く（C-x 4 d）",
               params: [Param("directory", .string, "ディレクトリ")], returns: "バッファ名",
               interactive: ask("directory", { _ in "Dired in other window (directory): " }, initial: { $0.defaultDirectory() },
                                completion: { .files(relativeTo: $0.workingBuffer.defaultDirectory, directoriesOnly: true) })) { e, a in
            .string(try e.dired(a.string("directory")) { e.displayInOtherWindow($0, select: true) }.name)
        }
        define("kill-buffer-and-window", doc: "いまのバッファを閉じて、その窓も閉じる（C-x 4 0）",
               returns: "閉じたか") { e, _ in
            guard e.layout.windows.count > 1 && e.selectedWindow !== e.minibufferWindow else {
                throw EditorError("Attempt to delete minibuffer or sole ordinary window")
            }
            let w = e.selectedWindow
            let b = w.buffer
            if e.calledInteractively && !e.executingMacro && b.fileURL != nil && b.modified {
                let tbl = CompletionTable.list(["yes", "no", "save and then kill"])
                    .with { $0.requireMatch = true; $0.spaceCompletes = false }
                e.minibufferIsYesOrNo = true
                e.readString("Buffer \(b.name) modified; kill anyway? (yes/no/save and then kill) ", completion: tbl) { ans in
                    switch ans {
                    case "yes":
                        if e.layout.contains(w) { try? e.deleteWindow(w) }
                        e.killBuffer(b)
                    case "save and then kill":
                        let doSaveAndKill: () -> Void = {
                            do {
                                try e.save(b)
                                if e.layout.contains(w) { try? e.deleteWindow(w) }
                                e.killBuffer(b)
                            } catch let err as EditorError {
                                e.signal(err)
                            } catch {
                                e.signal(EditorError("\(error)"))
                            }
                        }
                        if let url = b.fileURL, e.diskChangeState(of: b, checkContent: false).changed {
                            e.readYesOrNo("\(url.lastPathComponent) has changed since visited or saved.  Save anyway? ") { ok in
                                if ok { doSaveAndKill() } else { e.message("Save not confirmed") }
                            }
                        } else {
                            doSaveAndKill()
                        }
                    default:
                        return
                    }
                }
                return .bool(false)
            }
            try e.deleteWindow(w)
            e.killBuffer(b)
            return .bool(true)
        }

        // MARK: 検索
        let str = Param("string", .string, "探す文字列（小文字だけなら大小を区別しない）")
        define("search-forward", doc: "ポイントから後ろへ string を探し、count 個目の一致の後ろへ移る", params: [str, count],
               returns: "移った位置", interactive: ask("string", { _ in "Search: " }, prefixTo: "count")) { e, a in
            .int(try e.search(a.string("string"), forward: true, count: a.count))
        }
        define("search-backward", doc: "ポイントから前へ string を探し、count 個目の一致の頭へ移る", params: [str, count],
               returns: "移った位置", interactive: ask("string", { _ in "Search backward: " }, prefixTo: "count")) { e, a in
            .int(try e.search(a.string("string"), forward: false, count: a.count))
        }
        let rx = Param("regexp", .string, "正規表現（ICU の書き方。小文字だけなら大小を区別しない）")
        define("re-search-forward", doc: "ポイントから後ろへ正規表現 regexp を探し、count 個目の一致の後ろへ移る", params: [rx, count],
               returns: "移った位置", interactive: ask("regexp", { _ in "RE search: " }, prefixTo: "count")) { e, a in
            .int(try e.reSearch(a.string("regexp"), forward: true, count: a.count))
        }
        define("re-search-backward", doc: "ポイントから前へ正規表現 regexp を探し、count 個目の一致の頭へ移る", params: [rx, count],
               returns: "移った位置", interactive: ask("regexp", { _ in "RE search backward: " }, prefixTo: "count")) { e, a in
            .int(try e.reSearch(a.string("regexp"), forward: false, count: a.count))
        }
        define("isearch-forward-regexp", doc: "正規表現のインクリメンタル検索（前方・C-M-s）。記録では re-search-forward になる", recordable: false) { e, _ in
            e.isearchStart(forward: true, regexp: true); return .null
        }
        define("isearch-backward-regexp", doc: "正規表現のインクリメンタル検索（後方・C-M-r）。記録では re-search-backward になる", recordable: false) { e, _ in
            e.isearchStart(forward: false, regexp: true); return .null
        }
        define("isearch-forward", doc: "インクリメンタル検索（前方）。記録では search-forward になる", recordable: false) { e, _ in
            e.isearchStart(forward: true); return .null
        }
        define("isearch-backward", doc: "インクリメンタル検索（後方）。記録では search-backward になる", recordable: false) { e, _ in
            e.isearchStart(forward: false); return .null
        }

        // MARK: ミニバッファ・コマンド
        define("exit-minibuffer", doc: "ミニバッファの入力を確定する", recordable: false) { e, _ in
            e.minibufferCompleteAndExit(); return .null
        }
        define("execute-extended-command", doc: "名前でコマンドを実行する（M-x）",
               params: [Param("command", .string, "コマンド名"), Param("prefix", .int, "前置引数", default: .null)],
               recordable: false,
               interactive: { e, prefix, proceed in
                   e.readString(prefix.map { "\($0) M-x " } ?? "M-x ", completion: .commands(e)) { n in
                       var a: [String: Value] = ["command": .string(n.trimmingCharacters(in: .whitespaces))]
                       if let p = prefix { a["prefix"] = .int(p) }
                       proceed(a)
                   }
               }) { e, a in
            let n = a.string("command")
            if !n.isEmpty { e.run(n, prefix: a["prefix"]?.intValue) }
            return .null
        }
        define("eval-expression", doc: "JavaScript の式 code を評価する", params: [Param("code", .string, "JavaScript の式")],
               returns: "結果の文字列", interactive: ask("code", { _ in "Eval (JS): " })) { e, a in
            guard let h = e.evalHandler else { throw EditorError("未実装: eval-expression") }
            let r = h(a.string("code"))
            e.message(r); return .string(r)
        }
        define("describe-command", doc: "コマンドの説明・引数・キーを返す。対話（<f1> x・M-x）では *Help* にも出す（外の口・JS から呼んだときは窓を変えない）",
               params: [Param("name", .string, "コマンド名")], returns: "説明の文", recordable: false,
               interactive: ask("name", { _ in "Describe command: " }, completion: { .commands($0) })) { e, a in
            let t = try e.describeCommandText(a.string("name"))
            // 2026-11-29 に直した: 外から読むだけ（remote の read）で呼ばれても窓を分けない
            if e.calledInteractively { e.showHelp(t) }
            return .string(t)
        }

        // MARK: 前置引数（AD-1: universal-argument キー状態。handleKey を呼ばない）
        define("universal-argument", doc: "前置引数を始める（C-u: 4、C-u C-u: 16、C-u 数字）", recordable: false) { e, _ in
            e.prefixState = PrefixState(universal: 1, digits: "")
            e.pushUniversalArgumentState()
            e.echo = e.prefixEcho; return .null
        }
        define("digit-argument", doc: "前置引数の数字（M-0〜M-9）",
               params: [Param("digit", .int, "数字 0〜9（省略で呼んだキーの数字。キーも数字でなければ誤り）", default: .null)],
               recordable: false) { e, a in
            let d: Int
            if let explicit = a["digit"]?.intValue {
                guard (0...9).contains(explicit) else { throw EditorError("digit-argument needs a digit") }
                d = explicit
            } else if let last = e.lastKey.last, last.isASCII, let n = last.wholeNumberValue {
                d = n
            } else {
                throw EditorError("digit-argument needs a digit")
            }
            var s = e.prefixState ?? PrefixState(universal: 0, digits: "")
            s.universal = 0
            s.digits += "\(d)"
            e.prefixState = s
            e.pushUniversalArgumentState()
            e.echo = e.prefixEcho; return .null
        }
        define("negative-argument", doc: "前置引数を負にする（M--）", recordable: false) { e, _ in
            if let cur = e.prefixState, cur.digits == "-" {
                // C-u - - は符号を戻す（Emacs の negative-argument。ad1-commands §11・S-82）
                e.prefixState = nil
                _ = e.popKeyState(named: "universal-argument")
                e.echo = ""
                return .null
            }
            var s = e.prefixState ?? PrefixState(universal: 0, digits: "")
            s.universal = 0
            s.digits = s.digits.isEmpty ? "-" : (s.digits.hasPrefix("-") ? String(s.digits.dropFirst()) : "-" + s.digits)
            e.prefixState = s
            e.pushUniversalArgumentState()
            e.echo = e.prefixEcho; return .null
        }

        // MARK: AI（AD-5: 汎用の呼び出しはコア。siri などの派生は同梱の JS〈Resources/scripts/ai-presets.js〉）
        define("llm", doc: "領域を LLM に渡し、応答で置き換える。provider を省くと選んでいる提供元（llm.provider）",
               params: [Param("provider", .string, "提供元の名前（ollama・anthropic・openai・gemini・grok・apple）。省くと選んでいる提供元", default: .null)]) { e, a in
            var p: String? = nil
            if case .string(let s)? = a["provider"] { p = s }
            try e.replaceRegionWithAssistant(provider: p); return .null
        }

        registerTerminalCommands()

        // まだ口だけのもの（UI ファースト: 呼ぶと「未実装」と答える）
        registerCompletionCommands()
        registerModeCommands()
        registerCodingCommands()
        registerCoreOptions()
        registerOptionCommands()
        registerPackageCommands()
        registerDisplay()
        registerHistoryCommands()
        for name in ["transpose-chars", "capitalize-word", "upcase-word", "downcase-word",
                     "redo"] {
            defineUnimplemented(name)
        }
        registerEditingExtras()
        registerHelpCommands()
        registerMacroCommands()
        registerShellCommands()
        registerCompileCommands()
        registerDabbrev()
        registerDired()
        registerCustomize()
        registerFrameCommands()
        registerPersistCommands()
        registerCallCommand()
        registerPartialEdit()
        registerRemoteOptions()
        registerGrep()
        registerVersion()
        registerKeyStateCommands()
        registerISearchCommands()
        registerOccurHiLockAndInputMethodCommands()
        registerSupersessionCommands()
        registerMouseCommands()
        let menu = MajorMode(name: "buffer-menu-mode", lighter: "Buffer Menu",
                             doc: "C-x C-b のバッファの一覧。RET・f でその行のバッファへ、g 作り直す、q 閉じる", parent: "special-mode")
        try? defineMajorMode(menu)

        // S-01: global-set-key / local-set-key
        define("global-set-key", doc: "全体のキーマップにキー列を割り当てる",
               params: [Param("key", .string, "キー列"), Param("command", .string, "コマンド名")],
               recordable: false) { e, a in
            e.globalMap.bind(a.string("key"), a.string("command"))
            return .null
        }
        define("local-set-key", doc: "いまのメジャーモードのキーマップにキー列を割り当てる",
               params: [Param("key", .string, "キー列"), Param("command", .string, "コマンド名")],
               recordable: false) { e, a in
            guard let m = e.majorMode(of: e.currentBuffer) else { return .null }
            m.keymap.bind(a.string("key"), a.string("command"))
            return .null
        }
        // S-85 / S-48: message / set-buffer-text / set-buffer-modified-p
        define("message", doc: "エコー領域に text を出す（前の文言を置き換える）。nem.message の本体",
               params: [Param("text", .string, "エコー領域に出す文字列")],
               recordable: false) { e, a in
            e.message(a.string("text"))
            return .null
        }
        define("set-buffer-text",
               doc: "名前 name のバッファの中身を text で丸ごと置き換える（無ければ作る。いまのバッファ・窓・ポイントの選択は変えない。読み取り専用でも書く。書いた後の変更の印は、ファイルを訪れているバッファは変更あり・ファイルの無い特殊なバッファは変更なし）。nem.setBufferText の本体",
               params: [Param("name", .string, "バッファ名（無ければ作る）"), Param("text", .string, "新しい中身")],
               recordable: false) { e, a in
            let b = e.buffer(named: a.string("name")) ?? e.createBuffer(a.string("name"))
            try e.checkSupersessionForModify(b)
            let ro = b.readOnly
            b.readOnly = false
            b.delete(0..<b.count)
            b.insert(a.string("text"), at: 0)
            b.readOnly = ro
            b.modified = (b.fileURL != nil)
            return .null
        }
        define("set-buffer-modified-p",
               doc: "いまのバッファの変更の印を flag にする（true で変更あり・false で変更なし）。戻り値は flag。Emacs の set-buffer-modified-p",
               params: [Param("flag", .bool, "変更の印（true で変更あり・false で変更なし）")],
               returns: "設定した flag", returnType: "boolean", recordable: false) { e, a in
            let flag = a["flag"]?.boolValue ?? false
            e.currentBuffer.modified = flag
            return .bool(flag)
        }
        // S-91: package-user-directory と予約の 4 コマンド（implemented: false）
        define("package-user-directory",
               doc: "user package の置き場（user-scripts-directory を絶対パスにした物）を返す。フォルダは作らない",
               returns: "user-scripts-directory を絶対パスにした文字列", returnType: "string") { e, _ in
            let raw = e.stringOption("user-scripts-directory") ?? "~/.nem/scripts"
            return .string(e.expandPath(raw))
        }
        defineUnimplemented("package-menu-mark-install", doc: "未実装（パッケージ管理は予約）: インストールの印を付ける（i）")
        defineUnimplemented("package-menu-mark-delete", doc: "未実装（パッケージ管理は予約）: 削除の印を付ける（d）")
        defineUnimplemented("package-menu-mark-upgrades", doc: "未実装（パッケージ管理は予約）: 更新できるものに印を付ける（U）")
        defineUnimplemented("package-menu-execute", doc: "未実装（パッケージ管理は予約）: 印の付いた操作を実行する（x）")
    }
}
