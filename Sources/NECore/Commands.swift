import Foundation

extension Editor {
    // MARK: - 補助

    func moveVertically(_ n: Int) {
        let w = selectedWindow, b = w.buffer
        let l = b.line(of: point)
        let goal: Int
        if lastCommand == "next-line" || lastCommand == "previous-line", let g = w.goalColumn {
            goal = g
        } else {
            goal = b.column(of: point)
        }
        w.goalColumn = goal
        let target = l + n
        if target < 0 { point = 0; signal(EditorError("Beginning of buffer")); return }
        if target >= b.lineCount { point = b.count; signal(EditorError("End of buffer")); return }
        point = min(b.lineStart(target) + goal, b.lineEnd(target))
    }

    func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }

    func forwardWord(_ from: Int) -> Int {
        let b = currentBuffer
        var p = from
        while let c = b.char(at: p), !isWordChar(c) { p += 1 }
        while let c = b.char(at: p), isWordChar(c) { p += 1 }
        return p
    }

    func backwardWord(_ from: Int) -> Int {
        let b = currentBuffer
        var p = from
        while p > 0, let c = b.char(at: p - 1), !isWordChar(c) { p -= 1 }
        while p > 0, let c = b.char(at: p - 1), isWordChar(c) { p -= 1 }
        return p
    }

    /// kill-ring に入れる。直前も kill なら連結する
    func kill(_ text: String, prepend: Bool = false) {
        let continuing = lastCommand.map { ["kill-line", "kill-region", "kill-word", "backward-kill-word"].contains($0) } ?? false
        if continuing, !killRing.isEmpty {
            killRing[killRing.count - 1] = prepend ? text + killRing.last! : killRing.last! + text
        } else {
            killRing.append(text)
            if killRing.count > 60 { killRing.removeFirst() }
        }
        clipboardWrite?(killRing.last!)
        lastClipboardRead = killRing.last!
    }

    func regionRange() -> Range<Int>? {
        guard let m = currentBuffer.mark else { return nil }
        return min(m.position, point)..<max(m.position, point)
    }

    func deleteRegion(_ r: Range<Int>) -> String { currentBuffer.delete(r) }

    func insertAtPoint(_ s: String) {
        let p = point
        let n = currentBuffer.insert(s, at: p)
        point = p + n
    }

    /// 領域を LLM に渡し、応答で置き換える（M-x siri・M-x llm の本体）
    public func replaceRegionWithAssistant(provider: String?) {
        guard let h = assistantHandler else { notImplemented(provider == "apple" ? "siri" : "llm"); return }
        guard let r = regionRange(), !r.isEmpty else {
            signal(EditorError("The mark is not set now, so there is no region")); return
        }
        let b = currentBuffer
        let prompt = b.text(r)
        let label = assistantLabel?(provider) ?? (provider ?? "LLM")
        // 応答を待つ間に編集されても追従するよう、範囲を目印で持つ
        let start = b.makeMarker(r.lowerBound)
        let end = b.makeMarker(r.upperBound, advancesOnInsert: true)
        b.markActive = false
        message("\(label) に問い合わせ中…")
        h(provider, prompt) { [weak self] result in
            guard let e = self else { return }
            switch result {
            case .success(let text):
                b.undoBoundary()
                b.delete(start.position..<end.position)
                let n = b.insert(text, at: start.position)
                b.undoBoundary()
                for w in e.layout.windows where w.buffer === b && w.point.position >= start.position
                    && w.point.position <= start.position + n {
                    w.goto(start.position + n)
                }
                e.message("\(label): 置き換えました（C-/ で元に戻す）")
            case .failure(let err):
                e.signal(EditorError("\(label): \(err)"))
            }
            e.redisplayHandler?()
        }
    }

    // MARK: - 組み込みコマンド

    func registerBuiltinCommands() {
        // 移動
        defineCommand("forward-char") { e in
            if e.point >= e.currentBuffer.count { e.signal(EditorError("End of buffer")) } else { e.point += 1 }
        }
        defineCommand("backward-char") { e in
            if e.point <= 0 { e.signal(EditorError("Beginning of buffer")) } else { e.point -= 1 }
        }
        defineCommand("next-line") { $0.moveVertically(1) }
        defineCommand("previous-line") { $0.moveVertically(-1) }
        defineCommand("move-beginning-of-line") { e in
            e.point = e.currentBuffer.lineStart(e.currentBuffer.line(of: e.point))
        }
        defineCommand("move-end-of-line") { e in
            e.point = e.currentBuffer.lineEnd(e.currentBuffer.line(of: e.point))
        }
        defineCommand("beginning-of-buffer") { e in
            e.currentBuffer.mark = e.currentBuffer.makeMarker(e.point)
            e.point = 0
        }
        defineCommand("end-of-buffer") { e in
            e.currentBuffer.mark = e.currentBuffer.makeMarker(e.point)
            e.point = e.currentBuffer.count
        }
        defineCommand("forward-word") { e in e.point = e.forwardWord(e.point) }
        defineCommand("backward-word") { e in e.point = e.backwardWord(e.point) }
        defineCommand("scroll-up-command") { e in
            let w = e.selectedWindow
            w.scroll(byLines: max(1, w.visibleLines - 2))
        }
        defineCommand("scroll-down-command") { e in
            let w = e.selectedWindow
            w.scroll(byLines: -max(1, w.visibleLines - 2))
        }
        defineCommand("recenter-top-bottom") { e in e.selectedWindow.recenterRequested = true }

        // 挿入・削除
        defineCommand("self-insert-command") { e in e.insertAtPoint(e.pendingInsert) }
        defineCommand("newline") { e in e.insertAtPoint("\n") }
        defineCommand("open-line") { e in
            let p = e.point
            e.currentBuffer.insert("\n", at: p)
            e.point = p
        }
        defineCommand("indent-for-tab-command") { e in e.insertAtPoint("\t") }
        defineCommand("delete-char") { e in
            if e.point >= e.currentBuffer.count { e.signal(EditorError("End of buffer")); return }
            e.currentBuffer.delete(e.point..<(e.point + 1))
        }
        defineCommand("delete-backward-char") { e in
            if e.point <= 0 { e.signal(EditorError("Beginning of buffer")); return }
            let p = e.point
            e.currentBuffer.delete((p - 1)..<p)
        }
        defineCommand("kill-line") { e in
            let b = e.currentBuffer
            let p = e.point
            let end = b.lineEnd(b.line(of: p))
            if p >= b.count { e.signal(EditorError("End of buffer")); return }
            let r = p == end ? p..<(p + 1) : p..<end
            e.kill(b.delete(r))
        }
        defineCommand("kill-word") { e in
            let r = e.point..<e.forwardWord(e.point)
            e.kill(e.currentBuffer.delete(r))
        }
        defineCommand("backward-kill-word") { e in
            let r = e.backwardWord(e.point)..<e.point
            e.kill(e.currentBuffer.delete(r), prepend: true)
        }

        // マークと領域
        defineCommand("set-mark-command") { e in
            e.currentBuffer.mark = e.currentBuffer.makeMarker(e.point)
            e.currentBuffer.markActive = true
            e.message("Mark set")
        }
        defineCommand("exchange-point-and-mark") { e in
            guard let m = e.currentBuffer.mark else { e.signal(EditorError("No mark set in this buffer")); return }
            let p = e.point
            e.point = m.position
            m.position = p
            e.currentBuffer.markActive = true
        }
        defineCommand("mark-whole-buffer") { e in
            e.currentBuffer.mark = e.currentBuffer.makeMarker(e.currentBuffer.count)
            e.currentBuffer.markActive = true
            e.point = 0
        }
        defineCommand("kill-region") { e in
            guard let r = e.regionRange() else { e.signal(EditorError("The mark is not set now, so there is no region")); return }
            e.kill(e.deleteRegion(r))
            e.currentBuffer.markActive = false
        }
        defineCommand("kill-ring-save") { e in
            guard let r = e.regionRange() else { e.signal(EditorError("The mark is not set now, so there is no region")); return }
            e.kill(e.currentBuffer.text(r))
            e.lastCommand = nil  // 連結させない
            e.currentBuffer.markActive = false
            e.message("Saved text from region")
        }
        defineCommand("yank") { e in
            // 他のアプリでコピーされたものがあれば優先する
            if let clip = e.clipboardRead?(), clip != e.lastClipboardRead, !clip.isEmpty {
                e.killRing.append(clip)
                e.lastClipboardRead = clip
            }
            guard let t = e.killRing.last else { e.signal(EditorError("Kill ring is empty")); return }
            e.currentBuffer.mark = e.currentBuffer.makeMarker(e.point)
            e.insertAtPoint(t)
        }
        defineCommand("undo") { e in
            let b = e.currentBuffer
            // 連続した undo は 1 つずつ遡る（取り消しの取り消しは未実装）
            if let p = b.undoOnce() {
                e.point = p
                e.message("Undo")
            } else {
                e.signal(EditorError("No further undo information"))
            }
        }
        defineCommand("keyboard-quit") { e in
            e.pendingKeys.removeAll()
            e.currentBuffer.markActive = false
            if e.minibufferActive && e.selectedWindow === e.minibufferWindow {
                e.exitMinibuffer(abort: true)
            } else {
                e.message("Quit")
            }
            e.beepHandler?()
        }

        // ファイル
        defineCommand("find-file") { e in
            let dir = e.currentBuffer.fileURL?.deletingLastPathComponent().path
                ?? FileManager.default.homeDirectoryForCurrentUser.path
            let initial = (dir as NSString).abbreviatingWithTildeInPath + "/"
            e.readString("Find file: ", initial: initial) { path in
                do { e.switchTo(try e.findFile(path)) } catch let err as EditorError { e.signal(err) } catch { e.signal(EditorError("\(error)")) }
            }
        }
        defineCommand("save-buffer") { e in
            let b = e.currentBuffer
            if b.fileURL == nil { e.run("write-file"); return }
            if !b.modified { e.message("(No changes need to be saved)"); return }
            do { try e.save(b) } catch let err as EditorError { e.signal(err) } catch { e.signal(EditorError("\(error)")) }
        }
        defineCommand("write-file") { e in
            let b = e.currentBuffer
            let initial = ((b.fileURL?.deletingLastPathComponent().path ?? FileManager.default.homeDirectoryForCurrentUser.path) as NSString).abbreviatingWithTildeInPath + "/"
            e.readString("Write file: ", initial: initial) { path in
                let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
                b.fileURL = url
                b.name = e.uniqueBufferName(url.lastPathComponent)
                do { try e.save(b) } catch let err as EditorError { e.signal(err) } catch { e.signal(EditorError("\(error)")) }
            }
        }
        defineCommand("save-buffers-kill-terminal") { e in
            let dirty = e.buffers.filter { $0.modified && $0.fileURL != nil }
            if dirty.isEmpty { e.quitHandler?(); return }
            e.readString("Modified buffers exist (\(dirty.map(\.name).joined(separator: ", "))); exit anyway? (yes or no) ") { ans in
                if ans.lowercased().hasPrefix("y") { e.quitHandler?() } else { e.message("") }
            }
        }

        // バッファ
        defineCommand("switch-to-buffer") { e in
            let def = e.otherBuffer()?.name ?? "*scratch*"
            e.readString("Switch to buffer (default \(def)): ") { name in
                let n = name.isEmpty ? def : name
                e.switchTo(e.buffer(named: n) ?? e.createBuffer(n))
            }
        }
        defineCommand("kill-buffer") { e in
            let cur = e.currentBuffer.name
            e.readString("Kill buffer (default \(cur)): ") { name in
                guard let b = e.buffer(named: name.isEmpty ? cur : name) else {
                    e.signal(EditorError("No such buffer: \(name)")); return
                }
                e.killBuffer(b)
            }
        }
        defineCommand("list-buffers") { e in
            var lines = [" MR Buffer                Size  File", " -- ------                ----  ----"]
            for b in e.buffers {
                let flag = (b === e.currentBuffer ? "." : " ") + (b.modified ? "*" : " ")
                let name = b.name.padding(toLength: 20, withPad: " ", startingAt: 0)
                let size = String(b.count).leftPadded(6)
                lines.append(" \(flag) \(name) \(size)  \(b.fileURL?.path ?? "")")
            }
            let list = e.buffer(named: "*Buffer List*") ?? e.createBuffer("*Buffer List*")
            list.setText(lines.joined(separator: "\n") + "\n")
            list.modified = false
            // Emacs と同じく、もう一方の窓に出す
            if e.layout.windows.count == 1 { e.splitWindow(sideBySide: false) }
            let target = e.layout.windows.first { $0 !== e.selectedWindow } ?? e.selectedWindow
            target.show(list)
        }

        // 窓
        defineCommand("split-window-below") { $0.splitWindow(sideBySide: false) }
        defineCommand("split-window-right") { $0.splitWindow(sideBySide: true) }
        defineCommand("other-window") { $0.otherWindow() }
        defineCommand("delete-window") { e in
            do { try e.deleteWindow(e.selectedWindow) } catch let err as EditorError { e.signal(err) } catch {}
        }
        defineCommand("delete-other-windows") { $0.deleteOtherWindows() }

        // 検索
        defineCommand("isearch-forward") { $0.isearchStart(forward: true) }
        defineCommand("isearch-backward") { $0.isearchStart(forward: false) }

        // ミニバッファ
        defineCommand("exit-minibuffer") { $0.exitMinibuffer(abort: false) }
        defineCommand("minibuffer-complete") { e in
            e.message("未実装: minibuffer-complete（補完）")
        }
        defineCommand("execute-extended-command") { e in
            e.readString("M-x ") { name in
                let n = name.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                e.run(n)
            }
        }
        defineCommand("eval-expression") { e in
            e.readString("Eval (JS): ") { src in
                guard let h = e.evalHandler else { e.notImplemented("eval-expression"); return }
                e.message(h(src))
            }
        }
        defineCommand("siri", doc: "領域を Apple Intelligence（端末内モデル）に渡し、応答で置き換える") { e in
            e.replaceRegionWithAssistant(provider: "apple")
        }
        defineCommand("llm", doc: "領域を選んだ LLM に渡し、応答で置き換える") { e in
            e.replaceRegionWithAssistant(provider: nil)
        }
        defineCommand("describe-key-briefly") { e in e.notImplemented("describe-key-briefly") }

        // まだ口だけのもの（UI ファースト: 呼ぶと「未実装」と答える）
        for name in ["universal-argument", "query-replace", "transpose-chars", "capitalize-word",
                     "upcase-word", "downcase-word", "fill-paragraph", "yank-pop", "redo",
                     "goto-line", "dired", "shell", "describe-function"] {
            defineUnimplemented(name)
        }
    }

    // MARK: - 既定のキー割り当て

    func installDefaultKeymap() {
        let g = globalMap
        let pairs: [(String, String)] = [
            ("C-f", "forward-char"), ("<right>", "forward-char"),
            ("C-b", "backward-char"), ("<left>", "backward-char"),
            ("C-n", "next-line"), ("<down>", "next-line"),
            ("C-p", "previous-line"), ("<up>", "previous-line"),
            ("C-a", "move-beginning-of-line"), ("<home>", "move-beginning-of-line"),
            ("C-e", "move-end-of-line"), ("<end>", "move-end-of-line"),
            ("M-<", "beginning-of-buffer"), ("M->", "end-of-buffer"),
            ("M-f", "forward-word"), ("M-b", "backward-word"),
            ("C-v", "scroll-up-command"), ("<next>", "scroll-up-command"),
            ("M-v", "scroll-down-command"), ("<prior>", "scroll-down-command"),
            ("C-l", "recenter-top-bottom"),
            ("RET", "newline"), ("C-m", "newline"), ("C-j", "newline"), ("C-o", "open-line"),
            ("TAB", "indent-for-tab-command"), ("C-i", "indent-for-tab-command"),
            ("C-d", "delete-char"), ("<deletechar>", "delete-char"),
            ("DEL", "delete-backward-char"), ("C-h", "delete-backward-char"),
            ("C-k", "kill-line"), ("M-d", "kill-word"), ("M-DEL", "backward-kill-word"),
            ("C-SPC", "set-mark-command"), ("C-@", "set-mark-command"),
            ("C-w", "kill-region"), ("M-w", "kill-ring-save"), ("C-y", "yank"), ("M-y", "yank-pop"),
            ("C-/", "undo"), ("C-_", "undo"), ("C-x u", "undo"),
            ("C-g", "keyboard-quit"),
            ("C-s", "isearch-forward"), ("C-r", "isearch-backward"),
            ("M-%", "query-replace"), ("C-t", "transpose-chars"),
            ("M-c", "capitalize-word"), ("M-u", "upcase-word"), ("M-l", "downcase-word"),
            ("M-q", "fill-paragraph"), ("C-u", "universal-argument"), ("M-g g", "goto-line"),
            ("M-x", "execute-extended-command"), ("M-:", "eval-expression"),
            ("C-x C-f", "find-file"), ("C-x C-s", "save-buffer"), ("C-x C-w", "write-file"),
            ("C-x C-c", "save-buffers-kill-terminal"),
            ("C-x b", "switch-to-buffer"), ("C-x k", "kill-buffer"), ("C-x C-b", "list-buffers"),
            ("C-x h", "mark-whole-buffer"), ("C-x C-x", "exchange-point-and-mark"),
            ("C-x 2", "split-window-below"), ("C-x 3", "split-window-right"),
            ("C-x o", "other-window"), ("C-x 0", "delete-window"), ("C-x 1", "delete-other-windows"),
            ("C-x d", "dired"),
        ]
        for (k, c) in pairs { g.bind(k, c) }

        minibufferMap.bind("RET", "exit-minibuffer")
        minibufferMap.bind("C-m", "exit-minibuffer")
        minibufferMap.bind("C-j", "exit-minibuffer")
        minibufferMap.bind("TAB", "minibuffer-complete")
        minibufferMap.bind("C-g", "keyboard-quit")
    }
}

extension String {
    func leftPadded(_ n: Int) -> String {
        count >= n ? self : String(repeating: " ", count: n - count) + self
    }
}
