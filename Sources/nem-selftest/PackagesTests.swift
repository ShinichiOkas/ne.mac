import Foundation
import NemCore
import NemScript
import NemAssist

// パッケージ（S-71〜S-76・js-api §3.12・files-state §1.3）。前半は nem.win の tests/packages/main.cpp と同じ表（ヘッダ・要求・package-load-list）、
// 後半は起動の読み込み（built-in → user → init.js・-q・package-load-list・nem.packages/features/specVersion・list-packages・describe-package）
func packagesTests() {
    typealias P = Packages
    func reqs(_ h: P.Header) -> String { h.needs.map { "\($0.name) \($0.version)" }.joined(separator: ",") }

    // ---- 正しいヘッダ
    do {
        let h = P.parseHeader("// doctor --- LLM とチャットする\n// Author: Claude Code\n// Version: 1.0\n// Package-Requires: nem 0.1, generate 1\n"
            + "// Keywords: ai, chat\n// URL: https://example.invalid/doctor\n//\n// Commentary: 自由な文\n(function () {})();\n")
        check(h.present && h.declaredName == "doctor" && h.description == "LLM とチャットする" && h.version == "1.0"
              && reqs(h) == "nem 0.1,generate 1" && h.keywords == ["ai", "chat"] && h.url == "https://example.invalid/doctor"
              && h.author == "Claude Code" && !h.requiresBroken, "package header: full example")
    }
    // ---- 鍵の大小・続きの行・知らない鍵・CRLF
    do {
        let h = P.parseHeader("// foo --- 説明\r\n// version: 2.1.3\r\n// KEYWORDS: a,\r\n//    b, c\r\n// Unknown: x\r\n//    cont of unknown\r\n// Package-Requires: nem 0.1,\r\n//    generate 1.2\r\nvar x;\r\n")
        check(h.version == "2.1.3" && h.keywords == ["a", "b", "c"] && reqs(h) == "nem 0.1,generate 1.2", "package header: case, continuation, CRLF (\(h.keywords) \(reqs(h)))")
    }
    // ---- ヘッダ無し・1 行目だけ・知らない鍵だけ
    do {
        check(!P.parseHeader("(function(){})();\n").present, "header none")
        check(!P.parseHeader("\n// Version: 1\n").present, "header blank first")
        check(!P.parseHeader("// ただのコメント\n// もう 1 行\nvar a;\n").present, "header plain comment")
        let one = P.parseHeader("// bar --- だけ\nvar a;\n")
        check(one.present && one.description == "だけ" && one.version == nil, "header first line only")
        check(!P.parseHeader("// Foo: bar\n// Baz: 1\n").present, "header unknown keys only")
        check(!P.parseHeader("//Version: 1\n").present && !P.parseHeader("//  Version: 1\n").present, "header needs exactly one space")
        check(P.parseHeader("// a --- b\n\n// Version: 9\n").version == nil && P.parseHeader("// a --- b\nvar x;\n// Version: 9\n").version == nil,
              "header ends at the first non-// line")
    }
    // ---- 壊れた Version は null で読む・壊れた Package-Requires
    do {
        let v = P.parseHeader("// a --- b\n// Version: 1.x\n// Package-Requires: nem 0.1\n")
        check(v.version == nil && v.versionBroken && reqs(v) == "nem 0.1", "broken version is null and keeps needs")
        for bad in ["nem", "nem 0.1 extra", "nem x", "nem 0.1,, generate 1", "(emacs \"27.1\")", "nem 0.1,"] {
            let h = P.parseHeader("// a --- b\n// Package-Requires: \(bad)\n")
            check(h.requiresBroken && h.needs.isEmpty, "broken Package-Requires rejected: \(bad)")
        }
        check(!P.parseHeader("// a --- b\n// Package-Requires:\n").requiresBroken, "empty Package-Requires is fine")
    }
    // ---- 要求の判定
    do {
        check(P.featureTable.count == 12, "features count 12")
        func reason(_ t: String) -> String { P.unmetReason(P.parseHeader("// a --- b\n// Package-Requires: \(t)\n").needs, specVersion: "0.1") }
        check(reason("nem 0.1, generate 1") == "" && reason("nem 0.0") == "" && reason("generate 1.0") == "", "requirements met")
        check(reason("nem 0.2") == "nem 0.2 が要る・この nem は 0.1", "nem too new")
        check(reason("generate 1.2") == "generate 1.2 が要る・この nem は 1.0", "feature minor")
        check(reason("generate 2") == "generate 2 が要る・この nem は 1.0（大版が違う）", "feature major")
        check(reason("nosuch 1") == "nosuch 1 が要る・この nem には無い", "feature missing")
        check(reason("nem 9, nosuch 1") == "nem 9 が要る・この nem は 0.1／nosuch 1 が要る・この nem には無い", "several reasons")
        let h = P.parseHeader("// a --- b\n// Package-Requires: generate 1, buffer 1.2, buffer 1.4\n")
        check(P.unmetReason(h.needs, specVersion: "0.1", features: [("generate", "2.0"), ("buffer", "1.3")])
              == "generate 1 が要る・この nem は 2.0（大版が違う）／buffer 1.4 が要る・この nem は 1.3", "future major")
    }
    // ---- package-load-list
    do {
        check(P.loadListReason(["all"], "a") == nil && P.loadListReason(["all", "!b"], "a") == nil, "load list all")
        check(P.loadListReason(["all", "!b"], "b") == "package-load-list で除外されている", "load list excluded")
        check(P.loadListReason(["a"], "a") == nil && P.loadListReason(["a"], "b") == "package-load-list に無い", "load list named")
        check(P.loadListReason([], "a") != nil && P.loadListReason(["a", "!a"], "a") != nil && P.loadListReason(["!a"], "b") != nil, "load list edge cases")
    }
    // ---- 表の 1 行への注記
    do {
        var e = P.Entry(); e.name = "actual"
        P.fill(&e, P.parseHeader("// declared --- d\n// Version: oops\n"))
        check(e.notes == ["ヘッダの名前 declared はファイル名と違う（名前はファイル名で決まる）", "Version の形が読めない（版は不明として読む）: oops"]
              && e.version == nil, "notes from the header (\(e.notes))")
    }

    // ---- 起動の読み込み
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nem-packages-\(getpid())")
    try? fm.removeItem(at: root)
    let home = root.appendingPathComponent("home"), scripts = home.appendingPathComponent("scripts")
    try? fm.createDirectory(at: scripts.appendingPathComponent("sub"), withIntermediateDirectories: true)
    func put(_ u: URL, _ s: String) { try? s.write(to: u, atomically: true, encoding: .utf8) }
    put(scripts.appendingPathComponent("b.js"), "// b --- B の説明\n// Version: 2.0\nglobalThis.ORDER.push('b');\n")
    put(scripts.appendingPathComponent("a.js"), "globalThis.ORDER.push('a');\n")
    put(scripts.appendingPathComponent("packages.js"), "// packages --- user の同名\nglobalThis.ORDER.push('user-packages');\n")
    put(scripts.appendingPathComponent("c.js"), "// c --- 要求を満たさない\n// Package-Requires: nem 0.1, generate 1.9\nglobalThis.C = 1;\n")
    put(scripts.appendingPathComponent("d.js"), "// d --- 壊れた要求\n// Package-Requires: nem\nglobalThis.D = 1;\n")
    put(scripts.appendingPathComponent("e.js"), "globalThis.ORDER.push('e'); (;\n")
    for n in [".#x.js", "#y.js", "z.js~", "w.txt", "sub/s.js"] { put(scripts.appendingPathComponent(n), "globalThis.ORDER.push('\(n)');\n") }
    let initFile = home.appendingPathComponent("init.js")
    put(initFile, "globalThis.ORDER.push('init');\n")

    func start(quick: Bool = false, loadList: [String]? = nil) -> (Editor, Scripting) {
        let e = Editor()
        let js = Scripting(editor: e)
        Assistant.install(on: e)
        if let l = loadList { try? e.setOption("package-load-list", .list(l.map { .string($0) })) }
        _ = js.evaluate("globalThis.ORDER = [];")
        js.loadStartup(modes: Scripting.bundledModesDirectory, userScripts: scripts, initFile: initFile, quick: quick)
        return (e, js)
    }
    do {
        let (e, js) = start()
        check(js.evaluate("ORDER.join(',')") == "a,b,user-packages,init", "load order: built-in → user by name → init.js (\(js.evaluate("ORDER.join(',')")))")
        let rows = js.evaluate("JSON.stringify(nem.packages().filter(function(p){return p.origin==='user'}).map(function(p){return [p.name,p.status,p.version]}))")
        check(rows == #"[["a","loaded",null],["b","loaded","2.0"],["c","skipped",null],["d","skipped",null],["e","error",null],["packages","loaded",null]]"#,
              "user package rows (\(rows))")
        check(js.evaluate("typeof globalThis.C + typeof globalThis.D") == "undefinedundefined", "skipped packages are not evaluated")
        check(js.evaluate("nem.packages().filter(function(p){return p.name==='c'})[0].reason") == "generate 1.9 が要る・この nem は 1.0", "skipped reason")
        check(js.evaluate("nem.packages().filter(function(p){return p.name==='d'})[0].reason") == "Package-Requires の形が読めない: nem", "broken requires reason")
        check(js.evaluate("nem.packages().filter(function(p){return p.name==='packages'}).map(function(p){return p.origin}).join(',')") == "built-in,user",
              "same name: both rows")
        let keys = js.evaluate("Object.keys(nem.packages()[0]).join(',')")
        check(keys == "name,file,origin,version,description,requires,keywords,url,author,status,reason,notes", "package row keys in order (\(keys))")
        check(e.echo.contains("JS の読み込みで誤り: e.js: ") && e.echo.contains("パッケージを読み込まなかった: c（generate 1.9 が要る・この nem は 1.0）, d（Package-Requires の形が読めない: nem）"),
              "startup notice: errors then skipped packages (\(e.echo))")
        check(js.evaluate("Object.keys(nem.features()).join(',')") == "buffer,command,option,mode,hook,face,project,timer,ai-preset,platform,generate,package"
              && js.evaluate("nem.features().generate") == "1.0", "nem.features()")
        check(js.evaluate("var f=nem.features();f.buffer='9';nem.features().buffer+(f!==nem.features())") == "1.0true", "features is a new object each call")
        check(js.evaluate("nem.specVersion=1;nem.specVersion+'|'+ne.specVersion+'|'+(ne.packages===nem.packages)") == "0.1|0.1|true", "specVersion read-only, ne alias")
        let builtin = js.evaluate("nem.packages().filter(function(p){return p.origin==='built-in'}).map(function(p){return p.name+':'+p.status}).join(',')")
        check(builtin.contains("packages:loaded") && builtin.contains("doctor:loaded") && !builtin.contains("error"), "built-in rows (\(builtin))")
        let pk = js.evaluate("JSON.stringify(nem.packages().filter(function(p){return p.name==='packages'&&p.origin==='built-in'})[0].requires)")
        check(pk == #"[{"name":"nem","version":"0.1"},{"name":"package","version":"1"}]"#, "packages.js header requires (\(pk))")

        // list-packages・describe-package
        _ = try? e.call("list-packages")
        let b = e.currentBuffer
        check(b.name == "*Packages*" && b.majorMode == "package-menu-mode" && b.readOnly, "list-packages opens *Packages* (\(b.name) \(b.majorMode))")
        check(b.lineText(1).hasPrefix("名前") && b.string.contains("\nb              2.0      loaded    user      B の説明\n"), "list-packages columns (\(b.lineText(1)))")
        check(b.line(of: e.point) == 2, "list-packages puts point on the first row")
        check(e.globalMap.flatten().contains { $0.0 == "<f1> P" && $0.1 == "describe-package" }, "describe-package on <f1> P")
        var why = ""
        do { _ = try e.call("describe-package", ["name": "nope"]) } catch { why = (error as? EditorError)?.message ?? "\(error)" }
        check(why == "describe-package: 知らないパッケージ: nope", "describe-package unknown (\(why))")
        _ = try? e.call("describe-package", ["name": "c"])
        let help = e.buffer(named: "*Help*")?.string ?? ""
        check(help.hasPrefix("パッケージ c（user・skipped）") && help.contains("  理由: generate 1.9 が要る・この nem は 1.0")
              && help.contains("    ✗ generate 1.9") && help.contains("    ✓ nem 0.1"), "describe-package shows the reason (\(help.prefix(200)))")
        _ = try? e.call("describe-package", ["name": "packages"])
        check((e.buffer(named: "*Help*")?.string ?? "").components(separatedBy: "パッケージ packages（").count == 3, "describe-package shows both same-name rows")
    }
    // -q: user package は disabled・init.js は読まない・custom.json に書かない
    do {
        let (e, js) = start(quick: true)
        check(js.evaluate("ORDER.join(',')") == "", "-q reads no user package and no init.js (\(js.evaluate("ORDER.join(',')")))")
        check(js.evaluate("nem.packages().filter(function(p){return p.origin==='user'}).map(function(p){return p.status+':'+p.reason}).join(',')")
              .hasPrefix("disabled:-q で起動しているので読まない"), "-q rows are disabled")
        check(!e.echo.contains("パッケージを読み込まなかった"), "-q does not report disabled packages")
        e.customFileRefusal = "-q で起動しているので custom.json に保存しません"
        e.customFile = root.appendingPathComponent("custom.json")
        var why = ""
        do { _ = try e.call("save-options") } catch { why = (error as? EditorError)?.message ?? "" }
        check(why == "-q で起動しているので custom.json に保存しません" && !fm.fileExists(atPath: root.appendingPathComponent("custom.json").path),
              "-q refuses save-options (\(why))")
    }
    // package-load-list
    do {
        let (_, js) = start(loadList: ["all", "!b"])
        check(js.evaluate("ORDER.join(',')") == "a,user-packages,init", "package-load-list excludes b")
        check(js.evaluate("nem.packages().filter(function(p){return p.name==='b'})[0].reason") == "package-load-list で除外されている", "excluded reason")
        let (_, js2) = start(loadList: ["a"])
        check(js2.evaluate("ORDER.join(',')") == "a,init", "package-load-list names a")
        check(js2.evaluate("nem.packages().filter(function(p){return p.name==='b'})[0].reason") == "package-load-list に無い", "not-in-list reason")
    }
    // user-scripts-directory の解き方
    let nemDir = URL(fileURLWithPath: "/tmp/h/.nem")
    check(P.resolveScriptsDirectory("~/.nem/scripts", nemDirectory: nemDir).path == "/tmp/h/.nem/scripts"
          && P.resolveScriptsDirectory("js", nemDirectory: nemDir).path == "/tmp/h/.nem/js"
          && P.resolveScriptsDirectory("/opt/x", nemDirectory: nemDir).path == "/opt/x", "user-scripts-directory resolution")
    check(P.listScripts(root.appendingPathComponent("none"), skipTemporary: true).isEmpty, "missing scripts directory is not an error")
    try? fm.removeItem(at: root)
}
