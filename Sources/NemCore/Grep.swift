import Foundation

// M-x grep（人にも Coding agent にも）。走らせて結果を *grep* に出し、C-x ` / RET で結果の場所へ飛ぶ（compile の仕組みを使う）。
// どのコマンドを走らせるかは grep-command（既定は macOS にある grep）。ripgrep などを使うかは環境次第なので JS（Resources/scripts/grep.js）が決める。

extension Editor {
    static let grepBufferName = "*grep*"
    static let defaultGrepCommand = "grep -rnHI --exclude-dir=.git -e"

    /// シェルに渡せるように引用する
    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    func registerGrep() {
        try? defineOption(Option("grep-command", .string, default: .string(Editor.defaultGrepCommand),
                                 doc: "M-x grep が走らせるコマンド（後ろに探す語と場所が付く。ripgrep なら rg -n --no-heading --color=never -e）",
                                 group: "grep"))
        let mode = MajorMode(name: "grep-mode", lighter: "Grep", doc: "M-x grep の結果。RET・C-c C-c で場所へ、n / p で次・前の結果、g でもう一度",
                             parent: "compilation-mode")
        // 色付けの規則は同梱の grep.js が nem.setModeSyntax で宣言する（AD-5）
        var syn = SyntaxRules(); syn.numbers = false
        mode.syntax = syn
        try? defineMajorMode(mode)

        define("grep", doc: "ファイルの中を探して結果を *grep* に出す（C-x ` で次の結果へ）。pattern を渡すと待って結果の行（ファイル:行:本文）を返す（AI・MCP 向け）",
               params: [Param("pattern", .string, "探す語（grep-command の書き方。既定の grep なら基本正規表現）", default: .null),
                        Param("directory", .string, "探す場所（省略でいまのディレクトリ）", default: .null),
                        Param("command", .string, "走らせるコマンドの全体（省略で grep-command ＋ pattern ＋ .）", default: .null),
                        Param("limit", .int, "返す行の数の上限（pattern を渡したとき）", default: .int(200))],
               returns: "pattern を渡したとき: 結果の行と件数",
               interactive: { e, _, proceed in
                   let base = (e.stringOption("grep-command") ?? Editor.defaultGrepCommand) + " "
                   e.readString("Run grep (like this): ", initial: base, history: "grep") { s in
                       proceed(["command": .string(s.hasSuffix(" .") || s.contains(" -- ") ? s : s + " .")])
                   }
               }) { e, a in
            let dir = a["directory"]?.stringValue.map { e.expandPath($0) } ?? e.workingBuffer.defaultDirectory
            let base = e.stringOption("grep-command") ?? Editor.defaultGrepCommand
            let command: String
            if let c = a["command"]?.stringValue { command = c }
            else if let p = a["pattern"]?.stringValue { command = base + " " + Editor.shellQuote(p) + " ." }
            else { throw EditorError("pattern か command が要ります") }
            let rerun: (Editor) throws -> Void = { e in
                try e.runInCompilationBuffer(command, in: dir, bufferName: Editor.grepBufferName, mode: "grep-mode", label: "Grep") { e in
                    _ = try e.call("grep", ["command": .string(command), "directory": .string(dir)])
                }
            }
            // 対話（M-x grep）・command だけ: 裏で走らせて *grep* に流す
            guard a["pattern"] != nil else { try rerun(e); return .null }
            // 構造化（AI・MCP）: 待って結果を返し、同じ結果を *grep* にも出す（何を探したかが人にも見える）
            // 2026-11-29 に直した: directory で走らせる・shell-command-timeout で止めたことを返す・件数は対話の grep と同じく結果の行（ファイル:行:）だけ数える
            let r = try e.runShell(command, timeout: e.shellTimeout, directory: dir)
            let limit = max(1, a["limit"]?.intValue ?? 200)
            let b = e.buffer(named: Editor.grepBufferName) ?? e.createBuffer(Editor.grepBufferName)
            if b.majorMode != "grep-mode" { try? e.setMajorMode(b, "grep-mode") }
            b.defaultDirectory = dir
            b.revertHandler = rerun
            b.readOnly = true
            let head = "-*- grep; directory: \((dir as NSString).abbreviatingWithTildeInPath) -*-\n\n\(command)\n"
            // BSD grep が出す先頭の "./" を省いて OS 間でパス表記を揃える
            let cleanedOutput = r.output.components(separatedBy: "\n").map { line in
                line.hasPrefix("./") ? String(line.dropFirst(2)) : line
            }.joined(separator: "\n")
            b.setText(head + cleanedOutput + (cleanedOutput.hasSuffix("\n") || cleanedOutput.isEmpty ? "" : "\n"))
            let headLines = head.filter { $0 == "\n" }.count
            let hits = e.compilationErrors(in: b).filter { $0.line >= headLines }.map { b.lineText($0.line) }
            let secs = Int(e.shellTimeout)
            let missingHint = (r.status != 0 && hits.isEmpty) ? Editor.missingCommandHint(for: command, in: dir) : nil
            let isFailure = r.status > 1 || (r.status != 0 && missingHint != nil)
            let how = r.timedOut ? "interrupted (timed out after \(secs) s)" :
                hits.isEmpty ? (!isFailure ? "finished with no matches found" : "exited abnormally with code \(r.status)")
                             : "finished with \(hits.count) match\(hits.count == 1 ? "" : "es") found"
            b.withInhibitReadOnly {
                b.insert("\nGrep \(how)\n", at: b.count)
                if let hint = missingHint { b.insert(hint + "\n", at: b.count) }
            }
            b.modified = false
            e.errorBufferName = Editor.grepBufferName
            e.compilationErrorLine = nil
            let cut = r.timedOut ? "\n（時間切れ: \(secs) 秒で止めました。途中までの結果。shell-command-timeout で延ばせます）" : ""
            if r.timedOut { e.message("Grep timed out（\(secs) 秒で止めました）") }
            else if isFailure {
                let prefix = missingHint.map { $0 + "\n" } ?? ""
                throw EditorError("\(prefix)grep が失敗しました（終了コード \(r.status)）: \(r.output.prefix(300))")
            }
            if hits.isEmpty { return .string("（見つかりません）" + cut) }
            return .string(hits.prefix(limit).joined(separator: "\n") + (hits.count > limit ? "\n…ほか \(hits.count - limit) 件" : "") + "\n（\(hits.count) 件）" + cut)
        }
    }
}
