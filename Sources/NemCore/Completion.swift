import Foundation

/// ミニバッファの補完の表（Emacs の completing-read の collection に当たる）
public struct CompletionTable {
    /// 入力に対する候補の全体（絞り込みは前方一致で共通に行う。ファイルは入力のディレクトリの中身）
    public var candidates: (String) -> [String]
    /// 大文字・小文字を区別しない（macOS のファイル名）
    public var ignoreCase = false
    /// SPC で語の区切りまで補完する（コマンド名）。false なら SPC は空白を入れる
    public var spaceCompletes = false
    /// RET で候補に一致しない入力を受けない（M-x）
    public var requireMatch = false
    /// 一覧ではディレクトリの部分を省く（ファイル名）
    public var trimDirectory = false
    /// 使う履歴の名前（M-p・M-n）
    public var history = "minibuffer"
    /// 英字だけを打つ（入力の間 IME を切る）
    public var asciiOnly = false
    /// 入力を有効な部分へ置き換える（ファイル名補完の substitute-in-file-name）
    public var effectiveInput: ((String) -> String)? = nil

    public init(candidates: @escaping (String) -> [String], ignoreCase: Bool = false,
                spaceCompletes: Bool = false, requireMatch: Bool = false) {
        self.candidates = candidates
        self.ignoreCase = ignoreCase
        self.spaceCompletes = spaceCompletes
        self.requireMatch = requireMatch
    }

    public static func list(_ items: [String], requireMatch: Bool = false) -> CompletionTable {
        CompletionTable(candidates: { _ in items }, requireMatch: requireMatch)
    }

    /// 実装済みのコマンド名（M-x）
    static func commands(_ e: Editor) -> CompletionTable {
        CompletionTable(candidates: { [unowned e] _ in e.commands.values.filter(\.implemented).map(\.name) },
                        spaceCompletes: true, requireMatch: true).with { $0.history = "command"; $0.asciiOnly = true }
    }

    /// バッファ名
    static func buffers(_ e: Editor) -> CompletionTable {
        CompletionTable(candidates: { [unowned e] _ in e.buffers.map(\.name) }).with { $0.history = "buffer" }
    }

    /// Emacs の substitute-in-file-name（concepts.md §9.2）:
    /// 入力の途中に `/` に続いて `/`（絶対パスの始まり）や `~`（直後が末尾または `/`）が現れたら、そこから後ろだけを有効な入力とする
    public static func substituteInFileName(_ input: String) -> String {
        let chars = Array(input)
        var start = 0
        if chars.count >= 2 {
            for i in 1..<chars.count {
                if chars[i - 1] == "/" {
                    if chars[i] == "/" {
                        start = i
                    } else if chars[i] == "~" && (i + 1 == chars.count || chars[i + 1] == "/") {
                        start = i
                    }
                }
            }
        }
        return start == 0 ? input : String(chars[start...])
    }

    /// ファイル名（入力のディレクトリの中身。ディレクトリには / を付ける。~ はそのまま保つ）。
    /// 相対の入力は base から解く。directoriesOnly ならディレクトリだけ（M-x cd）
    public static func files(relativeTo base: String, directoriesOnly: Bool = false) -> CompletionTable {
        CompletionTable(candidates: { rawInput in
            let input = substituteInFileName(rawInput)
            if input == "~" { return ["~/"] }
            let dirPart: String
            if let slash = input.lastIndex(of: "/") { dirPart = String(input[...slash]) }
            else { dirPart = "" }
            let partial = String(input.dropFirst(dirPart.count))
            let expanded = (dirPart as NSString).expandingTildeInPath
            let dir = expanded.hasPrefix("/") ? expanded : (base as NSString).appendingPathComponent(expanded)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
            return names.compactMap { n in
                if n.hasPrefix(".") && !partial.hasPrefix(".") { return nil }
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(n), isDirectory: &isDir)
                if directoriesOnly && !isDir.boolValue { return nil }
                return dirPart + n + (isDir.boolValue ? "/" : "")
            }
        }, ignoreCase: true).with {
            $0.trimDirectory = true
            $0.history = "file"
            $0.effectiveInput = substituteInFileName
        }
    }

    func with(_ f: (inout CompletionTable) -> Void) -> CompletionTable { var t = self; f(&t); return t }

    // MARK: - 絞り込み

    func hasPrefix(_ s: String, _ p: String) -> Bool {
        ignoreCase ? s.lowercased().hasPrefix(p.lowercased()) : s.hasPrefix(p)
    }

    /// 入力に前方一致する候補（並べて重複を除く）
    public func matches(_ input: String) -> [String] {
        let eff = effectiveInput?(input) ?? input
        return Array(Set(candidates(input).filter { hasPrefix($0, eff) })).sorted {
            ignoreCase ? $0.lowercased() < $1.lowercased() : $0 < $1
        }
    }

    /// 候補の共通の頭
    func commonPrefix(_ xs: [String]) -> String {
        guard var p = xs.first.map(Array.init) else { return "" }
        for x in xs.dropFirst() {
            let a = Array(x)
            var n = 0
            while n < p.count && n < a.count && (ignoreCase ? p[n].lowercased() == a[n].lowercased() : p[n] == a[n]) { n += 1 }
            p = Array(p.prefix(n))
        }
        return String(p)
    }

    public func exactMatch(_ input: String, in ms: [String]) -> Bool {
        ms.contains { ignoreCase ? $0.lowercased() == input.lowercased() : $0 == input }
    }
}

/// 補完を 1 回試した結果
public enum CompletionResult: Equatable {
    case noMatch
    /// 入力を伸ばした（sole: 伸ばした結果が唯一の候補そのもの）
    case extended(String, sole: Bool)
    /// すでに唯一の候補そのもの
    case sole
    /// 候補の 1 つに一致しているが、ほかにも候補がある
    case completeButNotUnique([String])
    /// これ以上伸ばせない。候補が複数ある
    case ambiguous([String])
}

extension CompletionTable {
    /// TAB（word: true なら SPC。次の語の区切りまでしか伸ばさない）
    public func complete(_ input: String, word: Bool = false) -> CompletionResult {
        let eff = effectiveInput?(input) ?? input
        let substituted = (eff != input)
        let ms = matches(input)
        if ms.isEmpty { return .noMatch }
        var lcp = commonPrefix(ms)
        if word {
            // 入力の後ろで、最初の区切り（英数字でない字）までで止める
            let head = lcp.prefix(eff.count)
            var tail = ""
            for c in lcp.dropFirst(eff.count) {
                tail.append(c)
                if !(c.isLetter || c.isNumber) { break }
            }
            lcp = String(head) + tail
        }
        if lcp.count > eff.count || substituted || (ms.count == 1 && lcp != eff) {
            return .extended(lcp, sole: ms.count == 1 && lcp == ms[0])
        }
        if ms.count == 1 { return .sole }
        if exactMatch(eff, in: ms) { return .completeButNotUnique(ms) }
        return .ambiguous(ms)
    }
}

// MARK: - ミニバッファでの補完

extension Editor {
    static let completionsBufferName = "*Completions*"

    /// ミニバッファの後ろに一時的に出す文言（[No match] など）
    func minibufferFlash(_ s: String) { minibufferNote = " [\(s)]" }

    /// TAB・SPC の補完をミニバッファに当てる
    func minibufferComplete(word: Bool) {
        guard let table = minibufferCompletion, !word || table.spaceCompletes else {
            if word {
                // 補完の無いところ・ファイル名などでは SPC は空白
                pendingInsert = " "; run("self-insert-command"); pendingInsert = ""
            } else { minibufferFlash("No completions") }
            return
        }
        let input = minibufferBuffer.string
        switch table.complete(input, word: word) {
        case .noMatch:
            minibufferFlash("No match")
        case .extended(let s, let sole):
            setMinibufferText(s)
            if sole && !s.hasSuffix("/") { minibufferFlash("Sole completion") }
            if completionsShown { showCompletions(table.matches(s)) }
        case .sole:
            minibufferFlash("Sole completion")
        case .completeButNotUnique(let ms):
            minibufferFlash("Complete, but not unique")
            showCompletions(ms)
        case .ambiguous(let ms):
            showCompletions(ms)
        }
    }

    func setMinibufferText(_ s: String) {
        minibufferBuffer.setText(s)
        minibufferWindow.goto(minibufferBuffer.count)
    }

    /// 候補の一覧を *Completions* に出す（ミニバッファを呼んだ窓とは別の窓に）
    func showCompletions(_ ms: [String]) {
        let b = buffer(named: Editor.completionsBufferName) ?? createBuffer(Editor.completionsBufferName)
        if b.majorMode != "completion-list-mode" { try? setMajorMode(b, "completion-list-mode") }
        // ファイル名はディレクトリの部分を省いて見せる
        let shown = ms.map { m -> String in
            if minibufferCompletion?.trimDirectory == true, let i = m.dropLast().lastIndex(of: "/") {
                return String(m[m.index(after: i)...])
            }
            return m
        }
        let width = (shown.map(\.count).max() ?? 0) + 2
        let cols = max(1, min(4, ((minibufferReturnWindow?.visibleColumns ?? 80) - 1) / max(1, width)))
        var lines = ["\(ms.count) possible completions:"]
        stride(from: 0, to: shown.count, by: cols).forEach { i in
            let row = shown[i..<min(i + cols, shown.count)]
            lines.append(row.map { $0.padding(toLength: width, withPad: " ", startingAt: 0) }.joined()
                .trimmingCharacters(in: .whitespaces))
        }
        b.setText(lines.joined(separator: "\n") + "\n")
        b.modified = false
        b.readOnly = true

        if let w = layout.windows.first(where: { $0.buffer === b }) {
            w.goto(0); return
        }
        let ret = minibufferReturnWindow ?? layout.windows[0]
        if layout.windows.count == 1 {
            let n = Window(buffer: b)
            n.visibleLines = ret.visibleLines / 2
            layout = layout.replacing(ret, with: .stacked([.leaf(ret), .leaf(n)]))
            completionsRestore = .deleteWindow(n)
        } else {
            let target = layout.windows.first { $0 !== ret } ?? ret
            completionsRestore = .showBuffer(target, target.buffer)
            target.show(b)
        }
        completionsShown = true
    }

    /// ミニバッファを閉じるときに、*Completions* を出す前の窓に戻す
    func hideCompletions() {
        guard completionsShown else { return }
        completionsShown = false
        switch completionsRestore {
        case .deleteWindow(let w)?:
            if layout.contains(w) { try? deleteWindow(w) }
        case .showBuffer(let w, let prev)?:
            if layout.contains(w), buffers.contains(where: { $0 === prev }) { w.show(prev) }
        case nil: break
        }
        completionsRestore = nil
        if let b = buffer(named: Editor.completionsBufferName), !allWindows.contains(where: { $0.buffer === b }) {
            killBuffer(b)
        }
    }

    /// RET（候補の一致が要る表では、一致しなければ補完を試し、唯一に決まれば確定する）
    func minibufferCompleteAndExit() {
        guard let table = minibufferCompletion, table.requireMatch else { exitMinibuffer(abort: false); return }
        let input = minibufferBuffer.string.trimmingCharacters(in: .whitespaces)
        let ms = table.matches(input)
        if table.exactMatch(input, in: ms) || input.isEmpty { exitMinibuffer(abort: false); return }
        switch table.complete(input) {
        case .extended(let s, let sole):
            setMinibufferText(s)
            if sole { exitMinibuffer(abort: false) } else { minibufferFlash("Incomplete"); showCompletions(table.matches(s)) }
        case .sole:
            exitMinibuffer(abort: false)
        case .noMatch:
            minibufferFlash("No match")
        case .ambiguous(let ms), .completeButNotUnique(let ms):
            minibufferFlash("Incomplete"); showCompletions(ms)
        }
    }

    func registerCompletionCommands() {
        define("minibuffer-complete", doc: "ミニバッファの入力を候補の共通の頭まで補完する。伸ばせなければ候補の一覧を出す（TAB）",
               recordable: false) { e, _ in e.minibufferComplete(word: false); return .null }
        define("minibuffer-complete-word", doc: "ミニバッファの入力を次の語の区切りまで補完する（SPC。補完の無いところでは空白を入れる）",
               recordable: false) { e, _ in e.minibufferComplete(word: true); return .null }
        define("minibuffer-completion-help", doc: "ミニバッファの入力に合う候補の一覧を *Completions* に出す（?）",
               recordable: false) { e, _ in
            guard let t = e.minibufferCompletion else { e.minibufferFlash("No completions"); return .null }
            let ms = t.matches(e.minibufferBuffer.string)
            if ms.isEmpty { e.minibufferFlash("No match") } else { e.showCompletions(ms) }
            return .null
        }
        define("completing-read-candidates", doc: "補完の候補を返す（kind: command・buffer・file）",
               params: [Param("kind", .string, "command・buffer・file"), Param("input", .string, "入力の頭", default: .string(""))],
               returns: "[候補]", recordable: false) { e, a in
            let t: CompletionTable
            switch a.string("kind") {
            case "command": t = .commands(e)
            case "buffer": t = .buffers(e)
            case "file": t = .files(relativeTo: e.currentBuffer.defaultDirectory)
            default: throw EditorError("kind は command・buffer・file のどれか: \(a.string("kind"))")
            }
            return .list(t.matches(a["input"]?.stringValue ?? "").map { .string($0) })
        }
    }
}

enum CompletionsRestore {
    case deleteWindow(Window)
    case showBuffer(Window, Buffer)
}
