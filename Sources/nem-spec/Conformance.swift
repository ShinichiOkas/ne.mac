import Foundation
import NemCore
import NemScript
import NemAssist

// 振る舞いの台本（docs/spec/conformance/*.json）を流す。docs/spec/conformance.md の「振る舞いの台本」。
//   swift run nem-spec --conformance [台本のディレクトリ|ファイル] [--record] [--coverage <path>]
// --record は、いまの nem.mac の結果を expect に書き込む（台本を作るとき。書いたら目で確かめてからコミットする）。
// --coverage <path> は、setup の外の段で本体に入ったコマンドを `<name>\t<1|0>`（1=確かめた）で書き出す。

func runConformance(_ args: [String]) -> Int32 {
    var record = false
    var coveragePath: String? = nil
    var target: String? = nil
    var idx = 0
    while idx < args.count {
        let a = args[idx]
        if a == "--record" {
            record = true
        } else if a == "--coverage", idx + 1 < args.count {
            idx += 1
            coveragePath = args[idx]
        } else if !a.hasPrefix("--"), target == nil {
            target = a
        }
        idx += 1
    }
    let dirOrFile = target ?? "docs/spec/conformance"
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: dirOrFile, isDirectory: &isDir) else {
        print("台本のディレクトリがありません: \(dirOrFile)"); return 2
    }
    let files: [(name: String, path: String)]
    if isDir.boolValue {
        guard let names = try? fm.contentsOfDirectory(atPath: dirOrFile).filter({ $0.hasSuffix(".json") }).sorted() else {
            print("台本のディレクトリが読めません: \(dirOrFile)"); return 2
        }
        files = names.map { ($0, (dirOrFile as NSString).appendingPathComponent($0)) }
    } else {
        files = [((dirOrFile as NSString).lastPathComponent, dirOrFile)]
    }

    for k in ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY", "OLLAMA_HOST"] { unsetenv(k) }
    // 隔離: LLM の設定（提供元・モデル・ollama の接続先）は空の置き場から、鍵はキーチェーンを見ず setup.llmKeys だけ。
    // nem.generate の通信は偽の提供元（setup.llm の返事。無ければ 500）へ。外へは何も送らない
    LLMSettings.memoryOnly = true
    LLMSettings.resetMemoryStore()
    defer { LLMSettings.memoryOnly = false; LLMSettings.resetMemoryStore() }

    var failed = 0, passed = 0
    var allRan: Set<String> = []
    var allVerified: Set<String> = []

    for (name, path) in files {
        guard let data = fm.contents(atPath: path),
              var script = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var steps = script["steps"] as? [[String: Any]] else {
            print("FAIL \(name): 読めません"); failed += 1; continue
        }
        // 台本ごとに新しいエディタ・空の *scratch*・一時ディレクトリ（setup.files を置く）
        // 一時ディレクトリの名前は台本の名前（拡張子なし）。Dired のバッファ名などが両版で同じになるように
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("nem-conf-\(getpid())/\((name as NSString).deletingPathExtension)")
        try? fm.removeItem(atPath: tmp)
        try? fm.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        if let filesMap = (script["setup"] as? [String: Any])?["files"] as? [String: String] {
            for (f, text) in filesMap {
                let p = (tmp as NSString).appendingPathComponent(f)
                try? fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                // "base64:" で始まれば中身はバイト列（CP932 などの文字コードの台本）
                let bytes = text.hasPrefix("base64:") ? Data(base64Encoded: String(text.dropFirst(7))) ?? Data() : Data(text.utf8)
                fm.createFile(atPath: p, contents: bytes)
            }
        }
        // 隔離: OS のクリップボードの代わりに、空から始まるメモリ上のクリップボード。
        // 利用者の状態（~/.nem・stateDirectory）は与えない。AI の鍵の環境変数は消してある（runConformance の頭）
        LLMSettings.resetMemoryStore()
        let setup = script["setup"] as? [String: Any] ?? [:]
        let llmKeys = setup["llmKeys"] as? [String: String] ?? [:]
        LLMSettings.keyOverride = { llmKeys[$0.rawValue] }
        let fakeLLM = FakeLLM(replies: (setup["llm"] as? [String: [[String: Any]]]) ?? [:])
        Generate.transport = fakeLLM.transport
        let e = Editor()
        var clip: String? = nil
        e.clipboardWrite = { clip = $0 }
        e.clipboardRead = { clip }
        let js = Scripting(editor: e)
        if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
        Assistant.install(on: e)
        _ = try? e.call("cd", ["directory": .string(tmp)])
        e.currentBuffer.setText("")
        e.point = 0

        // setup 終了後から本体に入ったコマンドを数える
        var currentEntered: Set<String> = []
        e.onCommandEntered = { cmdName in
            currentEntered.insert(cmdName)
        }

        var ok = true
        var scriptRan: Set<String> = []
        var scriptVerified: Set<String> = []

        func untmp(_ v: Any) -> Any {
            if let s = v as? String { return s.replacingOccurrences(of: tmp, with: "{tmp}") }
            if let l = v as? [Any] { return l.map(untmp) }
            if let o = v as? [String: Any] { return o.mapValues(untmp) }
            return v
        }
        func retmp(_ v: Any) -> Any {
            if let s = v as? String { return s.replacingOccurrences(of: "{tmp}", with: tmp) }
            if let l = v as? [Any] { return l.map(retmp) }
            if let o = v as? [String: Any] { return o.mapValues(retmp) }
            return v
        }

        /// call / readFile / remote を実行して検証する（段本体と check 項目の共通処理）
        func runAction(_ obj: inout [String: Any], label: String, prefix: String) -> (ok: Bool, verifies: Bool) {
            if let req = obj["remote"] as? [String: Any] {
                let srv = RemoteServer(editor: e, path: "")
                let line = (try? JSONSerialization.data(withJSONObject: retmp(req))) ?? Data()
                let got = untmp((try? JSONSerialization.jsonObject(with: srv.handle(line))) ?? NSNull())
                if record {
                    if obj["expect"] != nil { obj["expect"] = got }
                    return (true, obj["expect"] != nil)
                }
                if let want = obj["expect"] {
                    if !same(want, got) {
                        print("FAIL \(label): \(prefix)remote\n  want \(jsonText(want))\n  got  \(jsonText(got))")
                        return (false, false)
                    }
                    return (true, true)
                }
                return (true, false)
            }
            if let f = obj["readFile"] as? String {
                let got = fm.contents(atPath: (tmp as NSString).appendingPathComponent(f))?.base64EncodedString() ?? ""
                if record {
                    obj["expect"] = got
                    return (true, true)
                }
                if obj["expect"] != nil {
                    if (obj["expect"] as? String) != got {
                        print("FAIL \(label): \(prefix)readFile \(f)\n  want \(obj["expect"] ?? "")\n  got  \(got)")
                        return (false, false)
                    }
                    return (true, true)
                }
                return (true, false)
            }
            if let cmd = obj["call"] as? String {
                let raw = (obj["args"].map(retmp) as? [String: Any]) ?? [:]
                guard case .object(let a)? = Value(any: raw) else {
                    print("FAIL \(label): \(prefix)args が読めません")
                    return (false, false)
                }
                let retType = e.commands[cmd].map { e.returnType(of: $0) }
                do {
                    let r = try e.call(cmd, a)
                    let got = untmp(r.any)
                    // 戻り値は登録簿の returnType に合うこと（必須）
                    if let rt = retType, !Editor.value(r, matches: rt) {
                        print("FAIL \(label): \(prefix)\(cmd) の戻り値 \(r.jsonString) は returnType \(rt) に合いません")
                        return (false, false)
                    }
                    if record {
                        obj.removeValue(forKey: "error")
                        if obj["expect"] != nil { obj["expect"] = got }
                        return (true, obj["expect"] != nil)
                    }
                    if obj["error"] as? Bool == true {
                        print("FAIL \(label): \(prefix)\(cmd) は誤りになるはず（結果 \(r.jsonString)）")
                        return (false, false)
                    }
                    if let want = obj["expect"] {
                        if !same(want, got) {
                            print("FAIL \(label): \(prefix)\(cmd)\n  want \(jsonText(want))\n  got  \(jsonText(got))")
                            return (false, false)
                        }
                        // 戻り値が null だけのコマンドへの "expect": null は確かめに数えない
                        let isNullOnlyExpect = (want is NSNull) && (retType == "null")
                        return (true, !isNullOnlyExpect)
                    }
                    return (true, false)
                } catch let err as EditorError {
                    if record {
                        obj["error"] = true
                        obj.removeValue(forKey: "expect")
                        return (true, true)
                    }
                    if obj["error"] as? Bool != true {
                        print("FAIL \(label): \(prefix)\(cmd) が誤り: \(err.message)")
                        return (false, false)
                    }
                    return (true, true)
                } catch {
                    print("FAIL \(label): \(prefix)\(error)")
                    return (false, false)
                }
            }
            print("FAIL \(label): \(prefix)未知の段の形")
            return (false, false)
        }

        for i in steps.indices {
            var step = steps[i]
            let label = "\(name) #\(i + 1)"
            currentEntered.removeAll()
            var stepOK = true
            var stepVerifies = false

            if let ms = step["sleep"] as? Int {
                if step["expect"] != nil {
                    print("FAIL \(label): sleep に expect は書けません"); stepOK = false
                }
                if step["error"] != nil {
                    print("FAIL \(label): sleep に error は書けません"); stepOK = false
                }
                if stepOK {
                    let end = Date().addingTimeInterval(Double(ms) / 1000)
                    while Date() < end { RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.01))) }
                }
            } else if let keys = step["keys"] as? String {
                if step["expect"] != nil {
                    print("FAIL \(label): keys に expect は書けません"); stepOK = false
                }
                if stepOK {
                    let wantErr = (step["error"] as? Bool == true)
                    do {
                        try e.feedKeysChecked(keys)
                        if wantErr {
                            print("FAIL \(label): keys は誤りになるはず: \(keys)"); stepOK = false
                        }
                    } catch let err as EditorError {
                        if wantErr {
                            stepVerifies = true
                        } else {
                            print("FAIL \(label): keys が誤り: \(err.message)"); stepOK = false
                        }
                    } catch {
                        print("FAIL \(label): keys が誤り: \(error)"); stepOK = false
                    }
                }
            } else if let text = step["type"] as? String {
                if step["expect"] != nil {
                    print("FAIL \(label): type に expect は書けません"); stepOK = false
                }
                if step["error"] != nil {
                    print("FAIL \(label): type に error は書けません"); stepOK = false
                }
                if stepOK {
                    e.insertText(text)
                }
            } else if let ev = step["event"] as? String {
                if step["expect"] != nil {
                    print("FAIL \(label): event に expect は書けません"); stepOK = false
                }
                if step["error"] != nil {
                    print("FAIL \(label): event に error は書けません"); stepOK = false
                }
                if stepOK {
                    let ctx = (step["context"].map(retmp) as? [String: Any]) ?? [:]
                    if case .object(let args)? = Value(any: ctx) {
                        e.handleEvent(ev, context: args)
                    } else {
                        print("FAIL \(label): event の context が読めません"); stepOK = false
                    }
                }
            } else {
                let res = runAction(&step, label: label, prefix: "")
                if !res.ok { stepOK = false }
                if res.verifies { stepVerifies = true }
            }

            let bodyEntered = currentEntered
            scriptRan.formUnion(bodyEntered)

            // check 配列（どの段にも付けられる）
            var checkEnteredVerified: Set<String> = []
            if let checksAny = step["check"] {
                if var checks = checksAny as? [[String: Any]] {
                    var anyCheckVerified = false
                    for k in checks.indices {
                        var item = checks[k]
                        let pfx = "check[\(k)]: "
                        if item["keys"] != nil || item["type"] != nil || item["event"] != nil || item["sleep"] != nil {
                            print("FAIL \(label): \(pfx)check に keys/type/event/sleep は書けません")
                            stepOK = false
                            continue
                        }
                        if item["expect"] == nil && item["error"] == nil {
                            print("FAIL \(label): \(pfx)expect か error が要ります")
                            stepOK = false
                            continue
                        }
                        currentEntered.removeAll()
                        let res = runAction(&item, label: label, prefix: pfx)
                        checks[k] = item
                        scriptRan.formUnion(currentEntered)
                        if !res.ok {
                            stepOK = false
                        } else if res.verifies {
                            anyCheckVerified = true
                            checkEnteredVerified.formUnion(currentEntered)
                        }
                    }
                    if anyCheckVerified { stepVerifies = true }
                    step["check"] = checks
                } else {
                    print("FAIL \(label): check は配列でなければなりません"); stepOK = false
                }
            }

            if !stepOK {
                ok = false
            } else {
                if stepVerifies { scriptVerified.formUnion(bodyEntered) }
                scriptVerified.formUnion(checkEnteredVerified)
            }
            steps[i] = step
        }
        e.onCommandEntered = nil
        try? fm.removeItem(atPath: tmp)
        allRan.formUnion(scriptRan)
        if ok {
            passed += 1
            allVerified.formUnion(scriptVerified)
        } else {
            failed += 1
        }
        if record {
            script["steps"] = steps
            if let out = try? JSONSerialization.data(withJSONObject: script, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                fm.createFile(atPath: path, contents: out + Data("\n".utf8))
            }
        }
    }
    if let covPath = coveragePath {
        var lines: [String] = []
        for cmd in allRan.union(allVerified).sorted() {
            lines.append("\(cmd)\t\(allVerified.contains(cmd) ? 1 : 0)")
        }
        let content = lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
        try? content.write(toFile: covPath, atomically: true, encoding: .utf8)
    }
    print("conformance: \(passed) passed, \(failed) failed (\(files.count) scripts)\(record ? " [recorded]" : "")")
    return failed == 0 ? 0 : 1
}

private func same(_ a: Any, _ b: Any) -> Bool {
    guard let x = Value(any: a), let y = Value(any: b) else { return false }
    return x == y
}

private func jsonText(_ v: Any) -> String {
    Value(any: v)?.jsonString ?? "\(v)"
}
