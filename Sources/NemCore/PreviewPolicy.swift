import Foundation
import UniformTypeIdentifiers

/// プレビューの窓が開くもの・返すもの（features.md §18・追跡表 S-31。nem.win と同じ範囲）。
/// 表示側（Sources/nem/Preview.swift）が使う。AppKit・WebKit に依存しない（selftest で確かめる）
public enum PreviewPolicy {
    /// 頁の基準の場所の形: nem-preview://local/<バッファのディレクトリ>/。相対の参照はこの下に解け、表示側が画像と CSS だけを返す
    public static let scheme = "nem-preview"

    /// ディレクトリ → 頁の基準の URL
    public static func baseURL(directory: String) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "local"
        c.path = directory.hasSuffix("/") ? directory : directory + "/"
        return c.url ?? URL(string: "\(scheme)://local/")!
    }

    /// 基準の形の URL（と file:）→ ファイルの道。ほかは nil
    public static func localPath(_ url: URL) -> String? {
        switch url.scheme?.lowercased() {
        case scheme?, "file":
            let p = (url.path as NSString).standardizingPath
            return p.isEmpty ? nil : p
        default: return nil
        }
    }

    /// 相対の参照で返すもの（画像と CSS）の MIME。ほかは nil（返さない）
    public static func resourceMIME(path: String) -> String? {
        let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "svg": "image/svg+xml",
                     "webp": "image/webp", "bmp": "image/bmp", "ico": "image/x-icon", "avif": "image/avif",
                     "heic": "image/heic", "tif": "image/tiff", "tiff": "image/tiff", "css": "text/css"]
        return types[(path as NSString).pathExtension.lowercased()]
    }

    /// 開くと中身が実行されうる種類（アプリ・スクリプト・インストーラ・場所の書類など）
    static let dangerousExtensions: Set<String> = [
        "app", "command", "tool", "terminal", "sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "py", "pyc", "pl", "rb", "php",
        "js", "mjs", "jxa", "scpt", "scptd", "applescript", "osa", "workflow", "action", "jar", "pkg", "mpkg", "dmg",
        "prefpane", "saver", "qlgenerator", "plugin", "bundle", "kext", "appex", "xpc", "framework", "dylib", "so",
        "webloc", "inetloc", "fileloc", "url", "ftploc", "afploc", "mobileconfig", "configprofile", "installer",
        "exe", "bat", "cmd", "com", "msi", "ps1", "vbs", "wsf", "lnk", "reg", "scr",
    ]

    /// 実行されない種類か（拡張子が無いものは実行されうるので偽）
    public static func isSafeToOpen(path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, !dangerousExtensions.contains(ext) else { return false }
        if let t = UTType(filenameExtension: ext),
           [.executable, .application, .applicationBundle, .script, .package, .bundle].contains(where: { t.conforms(to: $0) }) {
            return false
        }
        return true
    }

    /// リンクを押したときに OS の既定のアプリ・ブラウザで開く先。http・https・mailto と、在って・ディレクトリでなく・実行されない種類の
    /// ローカルのファイルだけ。ほかは nil（何も開かない）
    public static func openTarget(_ url: URL) -> URL? {
        switch url.scheme?.lowercased() {
        case "http"?, "https"?, "mailto"?: return url
        default: break
        }
        guard let path = localPath(url) else { return nil }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), !dir.boolValue, isSafeToOpen(path: path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}
