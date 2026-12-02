import Foundation
import NemCore
import NemScript
import NemAssist

// 振る舞いの台本（docs/spec/conformance/*.json）を流す。docs/spec/conformance.md の「振る舞いの台本」。
//   swift run nem-spec --conformance [台本のディレクトリ] [--record]
// --record は、いまの nem.mac の結果を expect に書き込む（台本を作るとき。書いたら目で確かめてからコミットする）。

func runConformance(_ args: [String]) -> Int32 {
    let dir = args.first { !$0.hasPrefix("--") } ?? "docs/spec/conformance"
    let record = args.contains("--record")
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: dir).filter({ $0.hasSuffix(".json") }).sorted() else {
        print("台本のディレクトリがありません: \(dir)"); return 2
    }
    for k in ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY", "OLLAMA_HOST"] { unsetenv(k) }
    // 隔離: LLM の設定（提供元・モデル・ollama の接続先）は空の置き場から、鍵はキーチェーンを見ず setup.llmKeys だけ。
    // nem.generate の通信は偽の提供元（setup.llm の返事。無ければ 500）へ。外へは何も送らない
    let llmSuite = "nem-conformance"   // 名前を固定（走るたびに ~/Library/Preferences にファイルを増やさない）
    LLMSettings.defaults = UserDefaults(suiteName: llmSuite)!
    defer { UserDefaults.standard.removePersistentDomain(forName: llmSuite) }
    var failed = 0, passed = 0
    for name in names {
        let path = (dir as NSString).appendingPathComponent(name)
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
        if let files = (script["setup"] as? [String: Any])?["files"] as? [String: String] {
            for (f, text) in files {
                let p = (tmp as NSString).appendingPathComponent(f)
                try? fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                // "base64:" で始まれば中身はバイト列（CP932 などの文字コードの台本）
                let bytes = text.hasPrefix("base64:") ? Data(base64Encoded: String(text.dropFirst(7))) ?? Data() : Data(text.utf8)
                fm.createFile(atPath: p, contents: bytes)
            }
        }
        // 隔離: OS のクリップボードの代わりに、空から始まるメモリ上のクリップボード。
        // 利用者の状態（~/.nem・stateDirectory）は与えない。AI の鍵の環境変数は消してある（runConformance の頭）
        UserDefaults.standard.removePersistentDomain(forName: llmSuite)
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
        if let d = Scripting.bundledModesDirectory { js.loadDirectory(d) }
        Assistant.install(on: e)
        _ = try? e.call("cd", ["directory": .string(tmp)])
        e.currentBuffer.setText("")
        e.point = 0

        var ok = true
        for i in steps.indices {
            var step = steps[i]
            let label = "\(name) #\(i + 1)"
            // 文字列の中の {tmp} は一時ディレクトリに置き換える（パスを返すコマンドの比較用）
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
            if let ms = step["sleep"] as? Int {
                // 待つ（タイマー・nem.generate の完了が主ループで届く）
                let end = Date().addingTimeInterval(Double(ms) / 1000)
                while Date() < end { RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.01))) }
            } else if let keys = step["keys"] as? String {
                e.feedKeys(keys)
            } else if let text = step["type"] as? String {
                e.insertText(text)
            } else if let req = step["remote"] as? [String: Any] {
                // 外部操作の口の 1 行（ソケットに送る JSON と同じ）。応答のオブジェクトを比べる（docs/spec/remote-mcp.md）
                let srv = RemoteServer(editor: e, path: "")
                let line = (try? JSONSerialization.data(withJSONObject: retmp(req))) ?? Data()
                let got = untmp((try? JSONSerialization.jsonObject(with: srv.handle(line))) ?? NSNull())
                if record { if step["expect"] != nil { step["expect"] = got } }
                else if let want = step["expect"], !same(want, got) {
                    print("FAIL \(label): remote\n  want \(jsonText(want))\n  got  \(jsonText(got))"); ok = false
                }
            } else if let f = step["readFile"] as? String {
                // ディスクの中身をバイト列（base64）で読む。保存の文字コード・改行の確かめ用
                let got = fm.contents(atPath: (tmp as NSString).appendingPathComponent(f))?.base64EncodedString() ?? ""
                if record { step["expect"] = got }
                else if (step["expect"] as? String) != got {
                    print("FAIL \(label): readFile \(f)\n  want \(step["expect"] ?? "")\n  got  \(got)"); ok = false
                }
            } else if let cmd = step["call"] as? String {
                let raw = (step["args"].map(retmp) as? [String: Any]) ?? [:]
                guard case .object(let a)? = Value(any: raw) else { print("FAIL \(label): args が読めません"); ok = false; break }
                do {
                    let r = try e.call(cmd, a)
                    let got = untmp(r.any)
                    // 戻り値は登録簿の returnType に合うこと（必須）
                    if let c = e.commands[cmd], !Editor.value(r, matches: e.returnType(of: c)) {
                        print("FAIL \(label): \(cmd) の戻り値 \(r.jsonString) は returnType \(e.returnType(of: c)) に合いません"); ok = false
                    }
                    if record {
                        // expect の鍵がある段だけ書き込む（比べたくない段〈日時・大きさが入るもの〉は鍵を書かない）
                        step.removeValue(forKey: "error")
                        if step["expect"] != nil { step["expect"] = got }
                    } else if step["error"] as? Bool == true {
                        print("FAIL \(label): \(cmd) は誤りになるはず（結果 \(r.jsonString)）"); ok = false
                    } else if let want = step["expect"] {
                        if !same(want, got) {
                            print("FAIL \(label): \(cmd)\n  want \(jsonText(want))\n  got  \(jsonText(got))"); ok = false
                        }
                    }
                } catch let err as EditorError {
                    if record { step["error"] = true; step.removeValue(forKey: "expect") }
                    else if step["error"] as? Bool != true {
                        print("FAIL \(label): \(cmd) が誤り: \(err.message)"); ok = false
                    }
                } catch {
                    print("FAIL \(label): \(error)"); ok = false
                }
            }
            steps[i] = step
        }
        try? fm.removeItem(atPath: tmp)
        if ok { passed += 1 } else { failed += 1 }
        if record {
            script["steps"] = steps
            if let out = try? JSONSerialization.data(withJSONObject: script, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                fm.createFile(atPath: path, contents: out + Data("\n".utf8))
            }
        }
    }
    print("conformance: \(passed) passed, \(failed) failed (\(names.count) scripts)\(record ? " [recorded]" : "")")
    return failed == 0 ? 0 : 1
}

private func same(_ a: Any, _ b: Any) -> Bool {
    guard let x = Value(any: a), let y = Value(any: b) else { return false }
    return x == y
}

private func jsonText(_ v: Any) -> String {
    Value(any: v)?.jsonString ?? "\(v)"
}
