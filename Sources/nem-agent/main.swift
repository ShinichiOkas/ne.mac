import Foundation
import NemCore
import NemScript
import NemAssist

// 画面なしで M-x ai を走らせる（検証・自動化用）。
//   swift run nem-agent <作業ディレクトリ> "<やってほしいこと>" [provider] [model]
// 終わったら *AI* の経過と、開いているバッファの一覧を出す。
let args = CommandLine.arguments
guard args.count >= 3 else {
    print("使い方: nem-agent <作業ディレクトリ> \"<やってほしいこと>\" [provider] [model]"); exit(2)
}
let e = Editor()
let js = Scripting(editor: e)
if let d = Scripting.bundledScriptsDirectory { js.loadDirectory(d) }
Assistant.install(on: e)
_ = try? e.call("cd", ["directory": .string(args[1])])
let provider = args.count > 3 ? args[3] : "ollama"
let model = args.count > 4 ? args[4] : nil
let t0 = Date()
do {
    let ag = try Assistant.startAgent(e, task: args[2], provider: provider, model: model)
    while !ag.finished && Date().timeIntervalSince(t0) < 1800 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    print(e.buffer(named: "*AI*")?.string ?? "")
    print(String(format: "--- %d 往復・%.0f 秒", ag.steps, Date().timeIntervalSince(t0)))
    print("buffers: \(e.buffers.map(\.name).joined(separator: ", "))")
} catch let err as EditorError {
    print("error: \(err.message)"); exit(1)
}
