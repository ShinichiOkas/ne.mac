import Foundation

/// ミニバッファの履歴（Emacs の minibuffer-history・extended-command-history・file-name-history など）
extension Editor {
    static let historyLimit = 100

    /// 履歴の名前ごとの中身（古い順。最新が末尾）
    public func history(_ name: String) -> [String] { minibufferHistories[name] ?? [] }

    /// 確定した入力を履歴に足す（同じものは前から除いて末尾へ）
    func addHistory(_ name: String, _ s: String) {
        guard !s.isEmpty else { return }
        var h = minibufferHistories[name] ?? []
        h.removeAll { $0 == s }
        h.append(s)
        if h.count > Editor.historyLimit { h.removeFirst(h.count - Editor.historyLimit) }
        minibufferHistories[name] = h
        saveHistories()
    }

    /// 履歴を ~/.nem/history.json に書く（savehist-mode が t で、保存先があるとき。伏せ字の入力はもともと履歴に入らない）
    func saveHistories() {
        guard boolOption("savehist-mode"), let f = historyFile else { return }
        writeState(.object(minibufferHistories.mapValues { .list($0.map { .string($0) }) }), to: f)
    }

    /// 履歴をたどる（-1: 古い方へ M-p、+1: 新しい方へ M-n）
    func minibufferHistoryMove(_ d: Int) {
        guard let name = minibufferHistoryName else { minibufferFlash("No history"); return }
        let h = history(name)
        let cur = minibufferHistoryIndex ?? h.count
        let next = cur + d
        if next < 0 || h.isEmpty && d < 0 { minibufferFlash("Beginning of history; no preceding item"); return }
        if next > h.count { minibufferFlash("End of history; no default available"); return }
        if minibufferHistoryIndex == nil { minibufferHistoryStash = minibufferBuffer.string }
        if next == h.count {
            setMinibufferText(minibufferHistoryStash)
            minibufferHistoryIndex = nil
        } else {
            setMinibufferText(h[next])
            minibufferHistoryIndex = next
        }
    }

    func registerHistoryCommands() {
        try? defineOption(Option("savehist-mode", .bool, default: .bool(true),
                                 doc: "ミニバッファの履歴（M-x・ファイル名・grep・AI の依頼など）を状態の置き場の history.json に残し、次に起動したときも M-p で使えるようにする",
                                 group: "editing"))
        define("clear-minibuffer-history", doc: "ミニバッファの履歴を消す（name を省くと全部。保存した履歴からも）",
               params: [Param("name", .string, "履歴の名前（command・file・buffer・shell-command・grep・ai など）", default: .null)],
               recordable: false,
               interactive: { e, _, proceed in
                   let names = Array(e.minibufferHistories.keys)
                   e.readString("Clear history (空で全部): ", completion: CompletionTable.list(names)) { s in
                       proceed(s.isEmpty ? [:] : ["name": .string(s)])
                   }
               }) { e, a in
            if let n = a["name"]?.stringValue { e.minibufferHistories[n] = nil } else { e.minibufferHistories = [:] }
            if let f = e.historyFile {
                if e.minibufferHistories.isEmpty { try? FileManager.default.removeItem(at: f) } else { e.saveHistories() }
            }
            e.message(a["name"]?.stringValue.map { "履歴 \($0) を消しました" } ?? "履歴をすべて消しました")
            return .null
        }
        define("previous-history-element", doc: "ミニバッファに履歴の一つ前の入力を出す（M-p・↑）", recordable: false) { e, _ in
            e.minibufferHistoryMove(-1); return .null
        }
        define("next-history-element", doc: "ミニバッファに履歴の一つ後の入力を出す（M-n・↓）", recordable: false) { e, _ in
            e.minibufferHistoryMove(1); return .null
        }
        define("minibuffer-history", doc: "ミニバッファの履歴を返す（name: command・file・buffer・minibuffer など）",
               params: [Param("name", .string, "履歴の名前", default: .string("minibuffer"))],
               returns: "[入力]（古い順）", recordable: false) { e, a in
            .list(e.history(a["name"]?.stringValue ?? "minibuffer").map { .string($0) })
        }
        for (k, c) in [("M-p", "previous-history-element"), ("M-n", "next-history-element"),
                       ("<up>", "previous-history-element"), ("<down>", "next-history-element")] {
            minibufferMap.bind(k, c)
        }
    }
}
