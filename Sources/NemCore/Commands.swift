import Foundation

extension Editor {
    // MARK: - 補助

    func moveVertically(_ n: Int) throws {
        let w = selectedWindow
        var goal: Int?
        if lastCommand == "next-line" || lastCommand == "previous-line" { goal = w.goalColumn }
        // バッファの端で止まっても、保つ桁は残す
        if goal == nil { w.goalColumn = nil }
        w.goalColumn = try moveLines(n, goal: goal)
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
}

extension String {
    func leftPadded(_ n: Int) -> String {
        count >= n ? self : String(repeating: " ", count: n - count) + self
    }
}
