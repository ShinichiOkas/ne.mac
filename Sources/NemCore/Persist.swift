import Foundation

// 再起動しても残すもの（~/.nem/ の下）: 名前を付けたマクロ（macros.json）・compile のコマンド（compile-commands.json）。
// 保存先はアプリが与える（stateDirectory）。撮影・検証では与えないか一時ディレクトリにして、利用者の ~/.nem に触れない。

extension Editor {
    var macrosFile: URL? { stateDirectory?.appendingPathComponent("macros.json") }
    var compileCommandsFile: URL? { stateDirectory?.appendingPathComponent("compile-commands.json") }
    var historyFile: URL? { stateDirectory?.appendingPathComponent("history.json") }

    func writeState(_ v: Value, to url: URL?) {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try v.jsonString.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            message("\(url.lastPathComponent) に書けません: \(error.localizedDescription)")
        }
    }

    func readState(_ url: URL?) -> [String: Value]? {
        guard let url, let d = try? Data(contentsOf: url), let j = try? JSONSerialization.jsonObject(with: d),
              case .object(let o)? = Value(any: j) else { return nil }
        return o
    }

    // MARK: - マクロ

    func saveNamedMacros() {
        writeState(.object(namedMacros.mapValues { m in
            .list(m.map { .object(["name": .string($0.name), "args": .object($0.args)]) })
        }), to: macrosFile)
    }

    /// 名前を付けたマクロをコマンドとして登録する
    func defineNamedMacro(_ name: String, _ m: [Invocation]) {
        namedMacros[name] = m
        define(name, doc: "キーボードマクロ（\(m.count) 個のコマンド）: " + m.map(\.name).joined(separator: " → "),
               params: [Param.count]) { e, a in
            try e.executeMacro(m, times: a.count); return .null
        }
    }

    // MARK: - 読み込み

    /// 起動時に読む（無ければ何もしない）。読めなかったファイルの名前を返す
    @discardableResult
    public func loadPersistentState() -> [String] {
        var bad: [String] = []
        if let o = readState(macrosFile) {
            for (name, v) in o {
                guard case .list(let l) = v else { bad.append("macros.json: \(name)"); continue }
                let m = l.compactMap { x -> Invocation? in
                    guard case .object(let i) = x, let n = i["name"]?.stringValue else { return nil }
                    if case .object(let args)? = i["args"] { return Invocation(n, args) }
                    return Invocation(n)
                }
                // 組み込みのコマンドと同じ名前は上書きしない
                if let c = commands[name], namedMacros[name] == nil, c.implemented { bad.append("macros.json: \(name)（既にあるコマンド）"); continue }
                defineNamedMacro(name, m)
            }
        } else if let f = macrosFile, FileManager.default.fileExists(atPath: f.path) { bad.append("macros.json") }
        // ミニバッファの履歴（保存したものが古い側、この起動で増えたものが新しい側）
        if let o = readState(historyFile) {
            for (name, v) in o {
                guard case .list(let l) = v else { continue }
                let saved = l.compactMap(\.stringValue)
                let now = minibufferHistories[name] ?? []
                var merged = saved.filter { !now.contains($0) } + now
                if merged.count > Editor.historyLimit { merged.removeFirst(merged.count - Editor.historyLimit) }
                minibufferHistories[name] = merged
            }
        } else if let f = historyFile, FileManager.default.fileExists(atPath: f.path) { bad.append("history.json") }
        if let o = readState(compileCommandsFile) {
            for (dir, v) in o { if let c = v.stringValue { compileCommands[dir] = c } }
        } else if let f = compileCommandsFile, FileManager.default.fileExists(atPath: f.path) { bad.append("compile-commands.json") }
        return bad
    }

    func registerPersistCommands() {
        define("list-kbd-macros", doc: "名前を付けたマクロの一覧を返す（*Help* にも出す）", returns: "{名前: [{name, args}]}",
               recordable: false) { e, _ in
            var t = "名前を付けたキーボードマクロ（\(e.macrosFile.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "保存しない")）\n\n"
            for (n, m) in e.namedMacros.sorted(by: { $0.key < $1.key }) {
                t += "\(n)\(e.keysFor(n).map { "  (\($0))" } ?? "")\n" + m.map { "    \($0.description)" }.joined(separator: "\n") + "\n\n"
            }
            if e.namedMacros.isEmpty { t += "（まだありません。C-x ( … C-x ) の後に M-x name-last-kbd-macro）\n" }
            e.showHelp(t)
            return .object(e.namedMacros.mapValues { .list($0.map { .object(["name": .string($0.name), "args": .object($0.args)]) }) })
        }
        define("delete-kbd-macro", doc: "名前を付けたマクロを消す（保存からも）", params: [Param("name", .string, "マクロの名前")],
               recordable: false,
               interactive: { e, _, proceed in
                   e.readString("Delete kbd macro: ", completion: .list(Array(e.namedMacros.keys), requireMatch: true)) { proceed(["name": .string($0)]) }
               }) { e, a in
            let n = a.string("name")
            guard e.namedMacros.removeValue(forKey: n) != nil else { throw EditorError("そのマクロはありません: \(n)") }
            e.commands[n] = nil
            e.saveNamedMacros()
            e.message("Deleted macro \(n)"); return .null
        }
    }
}
