import Foundation

// 外からファイルを開く口（起動用の nem コマンド・URL スキーム nemac://）。
// `open -a nem.app ファイル` は無いファイルを渡すと起動前に止まるので、起動用のコマンドは URL で渡す。
// URL で受けるのは「開く」だけ（ほかのコマンドは走らせない。Web ページから呼ばれても安全なように）。

public struct OpenRequest: Equatable {
    public let path: String
    public let line: Int?
    public let column: Int?
    public init(path: String, line: Int? = nil, column: Int? = nil) { self.path = path; self.line = line; self.column = column }
}

extension Editor {
    public static let urlScheme = "nemac"

    /// file:// か nemac://open?path=…&line=…&column=… を読む
    public static func openRequest(from url: URL) -> OpenRequest? {
        if url.isFileURL { return OpenRequest(path: url.path) }
        guard url.scheme?.lowercased() == urlScheme, url.host?.lowercased() == "open",
              let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let path = q.first(where: { $0.name == "path" })?.value, path.hasPrefix("/") else { return nil }
        func int(_ n: String) -> Int? { q.first { $0.name == n }?.value.flatMap(Int.init) }
        return OpenRequest(path: path, line: int("line"), column: int("column"))
    }

    /// プレビューで押したリンクが、同じ文書の中（#…）への移動か。base は HTML の基準の場所
    public static func isSameDocumentLink(_ url: URL, base: URL) -> Bool {
        guard url.fragment != nil, let hash = url.absoluteString.firstIndex(of: "#") else { return false }
        return url.absoluteString[..<hash] == base.absoluteString[...]
    }

    /// 起動用のコマンドが、打ったディレクトリを渡す引数（`--cwd <絶対パス>`）。
    /// `open` で起こしたアプリのカレントディレクトリは "/" になるので、引数で受け取る
    public static let launchDirectoryFlag = "--cwd"

    public static func launchDirectory(fromArguments args: [String]) -> String? {
        guard let i = args.firstIndex(of: launchDirectoryFlag), i + 1 < args.count, args[i + 1].hasPrefix("/") else { return nil }
        return args[i + 1]
    }

    /// 起動の最初（エディタを作る前）に呼ぶ。起動の口がディレクトリを渡していれば、そこをプロセスと最初のバッファのディレクトリにする。
    /// 渡されたものは "/" でもそのまま使う（無いディレクトリなら何もしない）
    public static func applyLaunchDirectory(fromArguments args: [String]) {
        guard let d = launchDirectory(fromArguments: args), FileManager.default.changeCurrentDirectoryPath(d) else { return }
        Buffer.initialDirectory = d
    }

    /// コマンドラインの引数（`+行` は次のファイルの行。Emacs と同じ）
    public static func openRequests(fromArguments args: [String], cwd: String) -> [OpenRequest] {
        var out: [OpenRequest] = []
        var line: Int?
        var skip = false
        for a in args {
            if skip { skip = false; continue }
            if a == launchDirectoryFlag { skip = true; continue }
            if a.hasPrefix("+"), let n = Int(a.dropFirst()) { line = n; continue }
            if a.hasPrefix("-") { continue }   // -NSxxx などのフラグ
            let p = a.hasPrefix("/") ? a : (cwd as NSString).appendingPathComponent(a)
            out.append(OpenRequest(path: (p as NSString).standardizingPath, line: line))
            line = nil
        }
        return out
    }

    /// 開く。無いファイルは新しいバッファ（保存でファイルができる）、ディレクトリは Dired
    @discardableResult
    public func open(_ r: OpenRequest) throws -> Buffer {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: r.path, isDirectory: &isDir), isDir.boolValue { return try dired(r.path) }
        let b = try findFile(r.path, display: switchTo)
        if let l = r.line {
            let line = max(0, min(b.lineCount - 1, l - 1))
            point = min(b.lineEnd(line), b.lineStart(line) + max(0, (r.column ?? 1) - 1))
            selectedWindow.recenterRequested = true
        }
        return b
    }
}
