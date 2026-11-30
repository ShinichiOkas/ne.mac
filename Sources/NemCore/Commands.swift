import Foundation

extension Editor {
    // MARK: - 補助

    func moveVertically(_ n: Int) throws {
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
        if target < 0 { point = 0; throw EditorError("Beginning of buffer") }
        if target >= b.lineCount { point = b.count; throw EditorError("End of buffer") }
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

    /// n 語を切り取る。正なら後ろへ、負なら前へ（kill ring には前に付ける）、0 なら何もしない（Emacs の kill-word）
    func killWords(_ n: Int) throws {
        guard n != 0 else { return }
        var q = point
        for _ in 0..<abs(n) { q = n > 0 ? forwardWord(q) : backwardWord(q) }
        let r = min(q, point)..<max(q, point)
        kill(currentBuffer.delete(r), prepend: n < 0)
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

    /// 領域を LLM に渡し、応答で置き換える（M-x llm の本体。M-x siri は同梱の JS から llm {provider: "apple"} を呼ぶ）
    public func replaceRegionWithAssistant(provider: String?) throws {
        guard let h = assistantHandler else { throw EditorError("未実装: llm") }
        guard let r = regionRange(), !r.isEmpty else {
            throw EditorError("The mark is not set now, so there is no region")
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
                for w in e.allWindows where w.buffer === b && w.point.position >= start.position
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

    // MARK: - 組み込みコマンド（Builtins.swift）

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
            ("RET", "newline"), ("S-RET", "newline"), ("C-m", "newline"), ("C-j", "newline"), ("C-o", "open-line"),
            ("TAB", "indent-for-tab-command"), ("C-i", "indent-for-tab-command"),
            ("C-d", "delete-char"), ("<deletechar>", "delete-char"),
            ("DEL", "delete-backward-char"), ("C-h", "delete-backward-char"),
            ("C-k", "kill-line"), ("M-d", "kill-word"), ("M-DEL", "backward-kill-word"),
            ("C-SPC", "set-mark-command"), ("C-@", "set-mark-command"),
            ("C-w", "kill-region"), ("M-w", "kill-ring-save"), ("C-y", "yank"), ("M-y", "yank-pop"),
            ("C-/", "undo"), ("C-_", "undo"), ("C-x u", "undo"),
            ("C-g", "keyboard-quit"),
            ("C-s", "isearch-forward"), ("C-r", "isearch-backward"),
            ("C-M-s", "isearch-forward-regexp"), ("C-M-r", "isearch-backward-regexp"),
            ("M-%", "query-replace"), ("C-t", "transpose-chars"),
            ("M-c", "capitalize-word"), ("M-u", "upcase-word"), ("M-l", "downcase-word"),
            ("M-q", "fill-paragraph"), ("C-u", "universal-argument"), ("M-g g", "goto-line"), ("M-g M-g", "goto-line"), ("M--", "negative-argument"),
            ("M-x", "execute-extended-command"), ("M-:", "eval-expression"),
            // ESC ESC は M-ESC の前置き（Emacs と同じ。2026-11-29）
            ("M-ESC ESC", "keyboard-escape-quit"), ("M-ESC :", "eval-expression"),
            ("C-x C-f", "find-file"), ("C-x C-s", "save-buffer"), ("C-x C-w", "write-file"),
            ("C-x C-c", "save-buffers-kill-terminal"),
            ("C-x b", "switch-to-buffer"), ("C-x k", "kill-buffer"), ("C-x C-b", "list-buffers"),
            ("C-x h", "mark-whole-buffer"), ("C-x C-x", "exchange-point-and-mark"),
            ("C-x 2", "split-window-below"), ("C-x 3", "split-window-right"),
            ("C-x o", "other-window"), ("C-x 0", "delete-window"), ("C-x 1", "delete-other-windows"),
            ("C-x d", "dired"),
        ]
        for (k, c) in pairs { g.bind(k, c) }
        for d in 0...9 { g.bind("M-\(d)", "digit-argument") }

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
