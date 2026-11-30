import AppKit
import NemCore

// 起動用の nem コマンドが渡す、打ったディレクトリ。エディタ（最初のバッファ）を作る前に当てる
Editor.applyLaunchDirectory(fromArguments: Array(CommandLine.arguments.dropFirst()))

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
