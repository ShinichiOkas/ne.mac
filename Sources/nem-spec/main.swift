import Foundation
import NemCore
import NemScript
import NemAssist

// 仕様の機械出力（docs/spec の「共通の登録簿」）。
//   swift run nem-spec [出力先ディレクトリ]   既定は docs/spec/generated
//   swift run nem-spec --conformance [台本のディレクトリ] [--record]   振る舞いの台本を流す（Conformance.swift）
// 画面なしで nem の中核・同梱の JS・AI を組み立て、登録簿（コマンド・設定項目・モード・キー割り当て・顔・フック）を
// registry.json と Markdown の表に書き出す。nem.win は同じ形の JSON を出して突き合わせる（docs/spec/conformance.md）。
// 画面の側でだけ定義するコマンド（ui-key-event・ui-mouse-event。撮影の台本用）はここに出ない。

if CommandLine.arguments.dropFirst().first == "--conformance" {
    exit(runConformance(Array(CommandLine.arguments.dropFirst(2))))
}
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/spec/generated"

let e = Editor()
let js = Scripting(editor: e)
// コアが宣言した項目は、同梱の JS が環境に合わせて既定値を変えても（grep.js が rg を見つけたときの grep-command）、
// コアの宣言のまま出す（機械出力が、その機械に何が入っているかで変わらないように）
let coreOptions = e.options
if let d = Scripting.bundledModesDirectory { js.loadDirectory(d) }
Assistant.install(on: e)

// MARK: - 値を JSON に

func json(_ v: Value) -> Any { v.any }
func colorName(_ c: TermColor) -> Any {
    switch c {
    case .default: return NSNull()
    case .indexed(let i): return ["indexed": Int(i)]
    case .rgb(let r, let g, let b): return String(format: "#%02x%02x%02x", r, g, b)
    case .named(let n): return ["named": n]
    }
}
func style(_ s: CellStyle) -> [String: Any] {
    var o: [String: Any] = [:]
    if s.fg != .default { o["fg"] = colorName(s.fg) }
    if s.bg != .default { o["bg"] = colorName(s.bg) }
    for (k, on) in [("bold", s.bold), ("dim", s.dim), ("italic", s.italic), ("underline", s.underline),
                    ("inverse", s.inverse), ("strike", s.strike)] where on { o[k] = true }
    return o
}
func keymap(_ k: Keymap) -> [[String: String]] { k.flatten().map { ["key": $0.0, "command": $0.1] } }

// MARK: - 登録簿

// コマンドに割り当てたキー（全体・ミニバッファ・端末・各モード）
var keysOf: [String: [String]] = [:]
func collect(_ map: Keymap, _ ctx: String) {
    for (k, c) in map.flatten() { keysOf[c, default: []].append(ctx == "global" ? k : "\(k) (\(ctx))") }
}
collect(e.globalMap, "global")
collect(e.minibufferMap, "minibuffer")
collect(e.terminalMap, "terminal")
for m in e.majorModes.values.sorted(by: { $0.name < $1.name }) { collect(m.keymap, m.name) }
for m in e.minorModes.values.sorted(by: { $0.name < $1.name }) { collect(m.keymap, m.name) }

let commands: [[String: Any]] = e.commands.values.sorted { $0.name < $1.name }.map { c in
    var o: [String: Any] = [
        "name": c.name, "doc": c.doc, "returns": c.returns, "returnType": e.returnType(of: c), "implemented": c.implemented, "recordable": c.recordable,
        "interactive": c.interactive != nil,
        "remote": RemoteServer.neverCommands.contains(c.name) ? "never"
            : RemoteServer.readCommands.contains(c.name) ? "read" : "write",
        "params": c.params.map { p -> [String: Any] in
            var po: [String: Any] = ["name": p.name, "type": p.type.rawValue, "doc": p.doc, "required": p.required]
            if let d = p.defaultValue { po["default"] = json(d) }
            return po
        },
    ]
    if let k = keysOf[c.name] { o["keys"] = k }
    return o
}

let options: [[String: Any]] = e.options.values.map { coreOptions[$0.name] ?? $0 }.sorted { $0.name < $1.name }.map { o in
    ["name": o.name, "type": o.type.rawValue, "default": json(o.defaultValue), "doc": o.doc,
     "scope": o.scope.rawValue, "group": o.group]
}

let rules = e.autoModeRules
let majors: [[String: Any]] = e.majorModes.values.sorted { $0.name < $1.name }.map { m in
    var o: [String: Any] = ["name": m.name, "lighter": m.lighter, "doc": m.doc, "readOnly": m.readOnly,
                            "indent": m.indent != nil, "syntax": m.syntax != nil, "preview": m.preview != nil,
                            "electricChars": m.electricChars.map(String.init).sorted(),
                            "optionDefaults": m.optionDefaults.mapValues(json),
                            "filePatterns": rules.filter { $0.mode == m.name }.map(\.pattern),
                            "keymap": keymap(m.keymap)]
    if let p = m.parent { o["parent"] = p }
    return o
}
let minors: [[String: Any]] = e.minorModes.values.sorted { $0.name < $1.name }.map { m in
    ["name": m.name, "lighter": m.lighter, "doc": m.doc, "global": m.global, "derived": m.isEnabled != nil,
     "keymap": keymap(m.keymap)]
}
let faces: [[String: Any]] = Faces.builtin.keys.sorted().map { ["name": $0, "style": style(Faces.builtin[$0]!)] }
// フックの名前（呼ぶ側が決めるので登録簿には無い。呼んでいる場所から写す）。<mode>-hook はメジャー・マイナーごと
let hooks = (["after-change-major-mode-hook", "after-save-hook", "find-file-hook"]
    + e.majorModes.keys.map { "\($0)-hook" } + e.minorModes.keys.map { "\($0)-hook" }).sorted()

let registry: [String: Any] = [
    "format": "nem-registry/1",
    "implementation": "nem.mac",
    "commands": commands,
    "options": options,
    "majorModes": majors,
    "minorModes": minors,
    "keymaps": ["global": keymap(e.globalMap), "minibuffer": keymap(e.minibufferMap), "terminal": keymap(e.terminalMap)],
    "faces": faces,
    "hooks": hooks,
    // never は「登録されていれば外から呼ばせない」もの。画面の側だけの検証用（ui-key-event など）は登録簿に無いので出さない
    "remote": ["read": RemoteServer.readCommands.sorted(),
               "never": RemoteServer.neverCommands.filter { e.commands[$0] != nil }.sorted()],
]

// MARK: - 書き出し

try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
func write(_ name: String, _ s: String) {
    try! s.write(toFile: (outDir as NSString).appendingPathComponent(name), atomically: true, encoding: .utf8)
}
let data = try JSONSerialization.data(withJSONObject: registry, options: [.prettyPrinted, .sortedKeys])
write("registry.json", String(data: data, encoding: .utf8)! + "\n")

func cell(_ s: String) -> String {
    s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>")
}
func valueText(_ v: Any?) -> String {
    guard let v else { return "" }
    if v is NSNull { return "null" }
    if let s = v as? String { return "`\"\(s)\"`" }
    if let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys]) {
        return "`" + String(data: d, encoding: .utf8)! + "`"
    }
    return "`\(v)`"
}
let header = "<!-- 生成物: swift run nem-spec で作る。手で直さない -->\n\n"

// commands.md
var md = header + "# コマンドの登録簿（\(commands.count) 個）\n\n"
md += "列の意味は docs/spec/commands.md。remote: read＝既定で外から呼べる／write＝remote-allow-write のときだけ／never＝外からは呼べない。"
md += "rec＝キーボードマクロに記録する。int＝対話で引数を集める。\n\n"
md += "| コマンド | キー | 引数 | 戻り値 | remote | rec | int | 説明 |\n|---|---|---|---|---|---|---|---|\n"
for c in commands {
    let params = (c["params"] as! [[String: Any]]).map { p -> String in
        let name = p["name"] as! String, t = p["type"] as! String
        return (p["required"] as! Bool) ? "**\(name)**:\(t)" : "\(name):\(t)=\(valueText(p["default"]))"
    }.joined(separator: "<br>")
    let keys = (c["keys"] as? [String] ?? []).map { "`\($0)`" }.joined(separator: " ")
    var doc = c["doc"] as! String
    if !(c["implemented"] as! Bool) { doc = "（未実装）" + doc }
    md += "| `\(c["name"]!)` | \(cell(keys)) | \(cell(params)) | \(cell("`\(c["returnType"]!)` " + (c["returns"] as! String))) | \(c["remote"]!) | "
    md += "\((c["recordable"] as! Bool) ? "✓" : "") | \((c["interactive"] as! Bool) ? "✓" : "") | \(cell(doc)) |\n"
}
write("commands.md", md)

// options.md
md = header + "# 設定項目（\(options.count) 個）\n\n| 名前 | 型 | 既定値 | 範囲 | 群 | 説明 |\n|---|---|---|---|---|---|\n"
for o in options {
    md += "| `\(o["name"]!)` | \(o["type"]!) | \(valueText(o["default"])) | \(o["scope"]!) | \(o["group"]!) | \(cell(o["doc"] as! String)) |\n"
}
write("options.md", md)

// modes.md
md = header + "# モード\n\n## メジャーモード（\(majors.count) 個）\n\n"
md += "| 名前 | 親 | 表示名 | 読取専用 | 字下げ | 色付け | プレビュー | ファイル名 | 説明 |\n|---|---|---|---|---|---|---|---|---|\n"
for m in majors {
    let pats = (m["filePatterns"] as! [String]).map { "`\($0)`" }.joined(separator: " ")
    md += "| `\(m["name"]!)` | \(m["parent"].map { "`\($0)`" } ?? "") | \(cell(m["lighter"] as! String)) | "
    md += "\((m["readOnly"] as! Bool) ? "✓" : "") | \((m["indent"] as! Bool) ? "✓" : "") | \((m["syntax"] as! Bool) ? "✓" : "") | "
    md += "\((m["preview"] as! Bool) ? "✓" : "") | \(cell(pats)) | \(cell(m["doc"] as! String)) |\n"
}
md += "\n## マイナーモード（\(minors.count) 個）\n\n| 名前 | 表示名 | 全体 | 導出 | 説明 |\n|---|---|---|---|---|\n"
for m in minors {
    md += "| `\(m["name"]!)` | \(cell(m["lighter"] as! String)) | \((m["global"] as! Bool) ? "✓" : "") | "
    md += "\((m["derived"] as! Bool) ? "✓" : "") | \(cell(m["doc"] as! String)) |\n"
}
md += "\n## 既定の顔（face）\n\n| 顔 | 見た目 |\n|---|---|\n"
for f in faces { md += "| `\(f["name"]!)` | \(valueText(f["style"])) |\n" }
md += "\n## フック\n\n" + hooks.map { "- `\($0)`" }.joined(separator: "\n") + "\n"
write("modes.md", md)

// keys.md
md = header + "# キー割り当て\n\nキーの書き方は docs/spec/keys.md。\n"
func table(_ title: String, _ map: Keymap) {
    let rows = map.flatten()
    guard !rows.isEmpty else { return }
    md += "\n## \(title)\n\n| キー | コマンド |\n|---|---|\n"
    for (k, c) in rows { md += "| `\(cell(k))` | `\(c)` |\n" }
}
table("全体（global）", e.globalMap)
table("ミニバッファ", e.minibufferMap)
table("端末（char モード）", e.terminalMap)
for m in e.majorModes.values.sorted(by: { $0.name < $1.name }) { table("メジャーモード \(m.name)", m.keymap) }
for m in e.minorModes.values.sorted(by: { $0.name < $1.name }) { table("マイナーモード \(m.name)", m.keymap) }
write("keys.md", md)

print("nem-spec: \(commands.count) commands, \(options.count) options, \(majors.count)+\(minors.count) modes → \(outDir)")
