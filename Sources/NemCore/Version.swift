import Foundation

/// 版の表記（docs/spec/platform.md「版の表記」・nem.win の spec-versioning.md・S-67）と `M-x version`（S-66・W-34）。
/// 番号の元は根の version.txt。ビルドの commit と日時は scripts/build-app.sh が nem.app の Info.plist に書く
/// （NemCommit・NemBuildTime。CFBundleShortVersionString も version.txt から）。
/// 分かるのは「起動した場所に置かれている版」まで。それより後に作られた版は分からないので、最新とは言わない。
public enum NemVersion {
    /// 版の番号（大版.小版.修正番号）。version.txt・Resources/Info.plist・nem-mcp の serverInfo.version と同じ値（selftest が確かめる）。
    /// 大版.小版は対応している共通仕様の版。修正番号は実行ファイルを作り直して配るときだけ上げる（JS だけの追加・更新では上げない）
    public static let number = "0.1.1"

    /// ビルドの識別
    public struct Stamp: Equatable {
        public var version: String  // "0.1.1"
        public var commit: String   // "7f92415"・"7f92415-dirty"・"unknown"
        public var time: String     // "2026-12-02 10:11:12"（ビルドした Mac の時刻。秒まで）
        public init(version: String, commit: String, time: String) {
            self.version = version; self.commit = commit; self.time = time
        }
    }

    /// 置かれている版を読んだ結果
    public enum Placed: Equatable {
        case stamp(Stamp)
        case unreadable(String)  // 理由
    }

    static func commitText(_ commit: String) -> String {
        if commit == "unknown" || commit.isEmpty { return "commit 不明" }
        if commit.hasSuffix("-dirty"), commit.count > 6 { return String(commit.dropLast(6)) + "（未コミットの変更あり）" }
        return commit
    }

    /// 版の表記: "0.1.1 (9e8d507, 2026-12-02 00:32)"。日時は分まで出す（置き換えの検知は秒まで比べる）
    public static func stampText(_ s: Stamp) -> String {
        "\(s.version) (\(commitText(s.commit)), \(s.time.prefix(16)))"
    }

    /// `M-x version` の文（エコーと戻り値）。エコーは 1 行で右が切れるので、版と状態を前に、場所を後ろに置く
    public static func text(running: Stamp, placed: Placed, location: String) -> String {
        let own = "nem " + stampText(running)
        switch placed {
        case .unreadable(let why):
            return "\(own)・置かれている版は読めません（\(why)） \(location)"
        case .stamp(let p):
            if p == running { return "\(own) 置かれた版と同じ \(location)" }
            let other = "（\(stampText(p))）"
            let tail = " 起動中: \(stampText(running)) \(location)"
            if p.time > running.time { return "この起動より新しい版が置かれています\(other)。閉じて起動し直してください\(tail)" }
            return "この起動と違う版（起動中より前のビルド）が置かれています\(other)。閉じて起動し直してください\(tail)"
        }
    }

    // MARK: - 実行中の nem

    /// Info.plist の辞書からビルドの識別を取る。番号・commit・日時のどれかが無ければ nil
    static func stamp(fromInfo info: [String: Any]?) -> Stamp? {
        guard let info, let v = info["CFBundleShortVersionString"] as? String, let c = info["NemCommit"] as? String,
              let t = info["NemBuildTime"] as? String, !v.isEmpty, !c.isEmpty, !t.isEmpty else { return nil }
        return Stamp(version: v, commit: c, time: t)
    }

    /// nem.app の中で動いているなら、その .app の場所
    static var bundleURL: URL? {
        let u = Bundle.main.bundleURL
        return u.pathExtension == "app" ? u : nil
    }

    /// 起動した時のビルドの識別。起動の始めに一度だけ読む（Editor の初期化で。置き換えの後に読むと新しい版を名乗るので）。
    /// nem.app の外（swift run・撮影・nem-spec）では commit は不明、日時は起動した時の実行ファイルの更新日時
    public private(set) static var running: Stamp = captureRunning()

    static func captureRunning() -> Stamp {
        if bundleURL != nil, let s = stamp(fromInfo: Bundle.main.infoDictionary) { return s }
        let path = Bundle.main.executablePath ?? CommandLine.arguments.first ?? ""
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        return Stamp(version: number, commit: "unknown", time: mtime.map(timeText) ?? "")
    }

    static func timeText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }

    /// 起動した場所に今ある版（ディスクの Info.plist を読む。実行はしない）
    static func placed() -> (Placed, String) {
        guard let app = bundleURL else {
            return (.unreadable("版の番号・commit・日時の情報がありません"), Bundle.main.executablePath ?? CommandLine.arguments.first ?? "")
        }
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard FileManager.default.fileExists(atPath: app.path) else { return (.unreadable("起動した場所に nem.app がありません"), app.path) }
        guard let data = try? Data(contentsOf: plist),
              let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            return (.unreadable("版の情報を読めません"), app.path)
        }
        guard let s = stamp(fromInfo: info) else { return (.unreadable("版の番号・commit・日時の情報がありません"), app.path) }
        return (.stamp(s), app.path)
    }

    /// いまの `M-x version` の文
    public static func currentText() -> String {
        let (p, location) = placed()
        return text(running: running, placed: p, location: location)
    }
}

extension Editor {
    func registerVersion() {
        _ = NemVersion.running  // 起動の始めに読んでおく
        define("version", doc: "動いている nem の版（版の番号・ビルドした commit と日時・nem.app の場所）と、起動の後に同じ場所の nem.app が置き換えられていないかを出す。置かれている版より後に作られた版があるかは分からない",
               returns: "エコーに出す文と同じ文字列") { e, _ in
            let text = NemVersion.currentText()
            if e.calledInteractively { e.message(text) }
            return .string(text)
        }
    }
}
