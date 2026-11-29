import Foundation
import NemCore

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
