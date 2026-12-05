import Foundation
import NemCore
import NemScript

// 端末の速さを測る（release で: swift run -c release nem-bench）。出力の多い場面: 20 万行のスクロール・全画面の描き直し
func wait(_ until: () -> Bool, _ sec: Double = 120) {
    let d = Date().addingTimeInterval(sec)
    while !until() && Date() < d { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
}

func run(_ label: String, _ cmd: [String], done: @escaping (Buffer) -> Bool) {
    let e = Editor()
    e.selectedWindow.visibleLines = 50; e.selectedWindow.visibleColumns = 120
    var redraws = 0
    e.redisplayHandler = { redraws += 1 }
    let t0 = Date()
    guard let b = try? e.openTerminal(command: cmd) else { print("\(label): 起動できない"); return }
    wait({ done(b) })
    let t = Date().timeIntervalSince(t0)
    print(String(format: "%@: %.2f 秒（描き直しの依頼 %d 回・バッファ %d 文字・%d 行）", label, t, redraws, b.count, b.lineCount))
}

run("seq 1 200000（スクロール）", ["seq", "1", "200000"]) { $0.string.contains("[Process exited") }
// 全画面の描き直し（awk で一気に出す。シェルのループは台本そのものが遅い）
let awk = "BEGIN{for(i=1;i<=5000;i++){printf \"\\033[H\\033[2J\"; for(j=1;j<=40;j++) printf \"line %d frame %d xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\\n\", j, i}}"
run("全画面の描き直し 5000 回（約 14MB）", ["awk", awk]) { $0.string.contains("[Process exited") }
// 日本語と色（Coding agent の出力に近い）
let awk2 = "BEGIN{for(i=1;i<=50000;i++) printf \"\\033[3%dm行 %d 日本語の出力と色\\033[0m ascii text here\\n\", i%8, i}"
run("色つきの日本語 5 万行", ["awk", awk2]) { $0.string.contains("[Process exited") }

// 画面の桁の計算（描き直しのたびに走る分）。窓は 50 行 × 120 桁
func measure(_ label: String, _ times: Int, _ f: () -> Void) {
    let t0 = Date()
    for _ in 0..<times { f() }
    print(String(format: "%@: 1 回 %.2f ms", label, Date().timeIntervalSince(t0) * 1000 / Double(times)))
}

do {
    let e = Editor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    let w = e.selectedWindow
    w.visibleLines = 50; w.visibleColumns = 120
    func screen(_ name: String, _ mode: String, _ text: String) -> Buffer {
        let b = e.createBuffer(name); e.switchTo(b)
        _ = try? e.call(mode)
        b.setText(text)
        e.point = b.count / 2
        e.fontify(b, through: b.lineCount - 1)
        return b
    }
    let b = screen("long.md", "markdown-mode", String(repeating: "日本語と English の混ざった少し長めの行です。折り返します。もう少し続けます。\n", count: 10_000))
    measure("1 万行の中ほどを描く準備", 200) { e.ensurePointVisible(w) }
    measure("1 万行の中ほどで 1 字打って描く準備", 100) { b.insert("a", at: e.point); e.ensurePointVisible(w); e.fontify(b, through: b.line(of: e.point) + 50) }
    _ = screen("one.txt", "text-mode", String(repeating: "abcdefghij", count: 100_000))
    measure("100 万字の 1 行を描く準備（折り返し）", 10) { e.ensurePointVisible(w) }
    measure("100 万字の 1 行で C-n", 10) { _ = try? e.call("next-line") }
    let t = screen("table.md", "markdown-mode", "| a | b | c |\n|---|---|---|\n" + String(repeating: "| りんご | 赤い果物 | 100 |\n", count: 2_000))
    measure("2000 行の表を描く準備", 100) { e.ensurePointVisible(w) }
    measure("2000 行の表で 1 字打って描く準備", 20) { t.insert("a", at: e.point); e.ensurePointVisible(w) }
}

// C の字下げ（cIndent はバッファの先頭から読み直す。RET・TAB のときだけ走る）
do {
    let e = Editor()
    let js = Scripting(editor: e)
    if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
    if let old = ProcessInfo.processInfo.environment["NEM_BENCH_JS"] { _ = e.loadFileHandler?(old) }
    for functions in [100, 1_000] {
        let b = e.createBuffer("indent\(functions).c")
        e.switchTo(b)
        // 行の内容がどれも違うようにする（cIndent は同じ内容の行の字句を覚えて使い回すため）
        b.setText((0..<functions).map { n in
            "static int f\(n)(int a\(n), char *s) {\n    if (a\(n) > 0 &&\n        s[\(n)] == '{') {\n        printf(\"%d\\n\", a\(n));  /* ( \(n) */\n    }\n    switch (a\(n)) {\n    case \(n):\n        return \(n);\n    }\n}\n" }.joined())
        _ = try? e.call("c-mode")
        e.point = b.lineStart(b.lineCount - 4)
        measure("C \(b.lineCount - 1) 行の末尾で最初の TAB（字下げ）", 1) { _ = try? e.call("indent-for-tab-command") }
        measure("C \(b.lineCount - 1) 行の末尾で 2 回目からの TAB（字下げ）", 10) { _ = try? e.call("indent-for-tab-command") }
        measure("C \(b.lineCount - 1) 行の末尾で 1 字打ってから TAB（字下げ）", 10) { b.insert(" ", at: b.lineEnd(b.lineCount - 4)); _ = try? e.call("indent-for-tab-command") }
        measure("C \(b.lineCount - 1) 行の先頭の近くを直してから末尾で TAB（字下げ）", 10) {
            b.insert(" ", at: b.lineEnd(1)); e.point = b.lineStart(b.lineCount - 4); _ = try? e.call("indent-for-tab-command") }
        e.point = b.lineStart(8)
        measure("C \(b.lineCount - 1) 行の先頭の近くで TAB（字下げ）", 10) { _ = try? e.call("indent-for-tab-command") }
    }
}
