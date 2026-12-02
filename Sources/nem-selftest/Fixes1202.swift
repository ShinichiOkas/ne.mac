import Foundation
import NemCore

// nem.win の仕様の追加・変更への追従（2026-12-02。S-17・S-18・S-30・S-31・S-55・S-66・S-67）の検査。main.swift から呼ぶ
func fixes1202Tests() {
    versionTests()
    isearchRepeatTests()
}

// S-55: isearch の連打（features.md §9）
private func isearchRepeatTests() {
    // 失敗した後にもう一度 C-s を押すと先頭から回り込む
    do {
        let e = fresh()
        e.insertText("abc abc"); e.point = 0
        e.feedKeys("C-s"); e.insertText("abc")
        check(e.point == 3, "isearch first match (\(e.point))")
        e.feedKeys("C-s"); check(e.point == 7, "isearch second match (\(e.point))")
        e.feedKeys("C-s"); check(e.isearch?.failing == true && e.point == 7, "isearch fails at the end")
        e.feedKeys("C-s"); check(e.isearch?.failing == false && e.point == 3, "C-s after failing wraps to the top (\(e.point) \(String(describing: e.isearch?.failing)))")
        e.feedKeys("RET")
    }
    // 後ろへも: 失敗した後の C-r は末尾から回り込む
    do {
        let e = fresh()
        e.insertText("abc abc")
        e.feedKeys("C-r"); e.insertText("abc")
        check(e.point == 4, "isearch backward first (\(e.point))")
        e.feedKeys("C-r"); check(e.point == 0, "isearch backward second (\(e.point))")
        e.feedKeys("C-r"); check(e.isearch?.failing == true, "isearch backward fails at the top")
        e.feedKeys("C-r"); check(e.isearch?.failing == false && e.point == 4, "C-r after failing wraps to the end (\(e.point))")
        e.feedKeys("RET")
    }
    // 正規表現の後ろ向きの連打は同じ一致に当たらない
    do {
        let e = fresh()
        e.insertText("ab ab ab")
        e.feedKeys("C-M-r"); e.insertText("ab")
        check(e.point == 6, "regexp isearch backward first (\(e.point))")
        e.feedKeys("C-M-r"); check(e.point == 3, "regexp isearch backward repeat moves to the previous match (\(e.point))")
        e.feedKeys("C-M-r"); check(e.point == 0, "regexp isearch backward repeat again (\(e.point))")
        e.feedKeys("RET")
    }
    // 正規表現の前向きの連打・失敗の後の回り込み
    do {
        let e = fresh()
        e.insertText("x1 x2"); e.point = 0
        e.feedKeys("C-M-s"); e.insertText("x[0-9]")
        e.feedKeys("C-M-s"); check(e.point == 5, "regexp isearch forward repeat (\(e.point))")
        e.feedKeys("C-M-s"); check(e.isearch?.failing == true, "regexp isearch forward fails")
        e.feedKeys("C-M-s"); check(e.point == 2 && e.isearch?.failing == false, "regexp isearch wraps after failing (\(e.point))")
        e.feedKeys("RET")
    }
}

/// リポジトリの根（このファイルから 3 つ上）
private let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

// S-66・S-67: M-x version と版の表記
private func versionTests() {
    // 番号は version.txt・Info.plist・nem-mcp の serverInfo・中核の定数で同じ
    let txt = (try? String(contentsOf: repoRoot.appendingPathComponent("version.txt"), encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    check(!txt.isEmpty && txt == NemVersion.number, "version.txt matches NemVersion.number (\(txt) \(NemVersion.number))")
    check(txt.split(separator: ".").count == 3 && txt.split(separator: ".").allSatisfy { Int($0) != nil }, "version is major.minor.patch (\(txt))")
    let plist = (try? Data(contentsOf: repoRoot.appendingPathComponent("Resources/Info.plist")))
        .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    check(plist?["CFBundleShortVersionString"] as? String == txt, "Info.plist version matches version.txt")
    let mcp = (try? String(contentsOf: repoRoot.appendingPathComponent("Sources/nem-mcp/main.swift"), encoding: .utf8)) ?? ""
    check(mcp.contains("\"serverInfo\": [\"name\": \"nem\", \"version\": \"\(txt)\"]"), "nem-mcp serverInfo.version matches version.txt")

    // 文面（W-34 の ①〜④）
    let run = NemVersion.Stamp(version: "0.1.1", commit: "abc1234", time: "2026-12-02 00:32:10")
    let loc = "/Users/x/Applications/nem.app"
    check(NemVersion.text(running: run, placed: .stamp(run), location: loc)
          == "nem 0.1.1 (abc1234, 2026-12-02 00:32) 置かれた版と同じ /Users/x/Applications/nem.app", "version: same")
    let newer = NemVersion.Stamp(version: "0.1.2", commit: "def5678-dirty", time: "2026-12-02 00:32:11")
    check(NemVersion.text(running: run, placed: .stamp(newer), location: loc)
          == "この起動より新しい版が置かれています（0.1.2 (def5678（未コミットの変更あり）, 2026-12-02 00:32)）。閉じて起動し直してください 起動中: 0.1.1 (abc1234, 2026-12-02 00:32) /Users/x/Applications/nem.app",
          "version: newer placed (compares seconds)")
    let older = NemVersion.Stamp(version: "0.1.0", commit: "unknown", time: "2026-12-01 09:00:00")
    check(NemVersion.text(running: run, placed: .stamp(older), location: loc)
          == "この起動と違う版（起動中より前のビルド）が置かれています（0.1.0 (commit 不明, 2026-12-01 09:00)）。閉じて起動し直してください 起動中: 0.1.1 (abc1234, 2026-12-02 00:32) /Users/x/Applications/nem.app",
          "version: older placed")
    check(NemVersion.text(running: run, placed: .unreadable("版の情報を読めません"), location: loc)
          == "nem 0.1.1 (abc1234, 2026-12-02 00:32)・置かれている版は読めません（版の情報を読めません） /Users/x/Applications/nem.app",
          "version: unreadable")
    check(!NemVersion.text(running: run, placed: .stamp(run), location: loc).contains("最新"), "version never says latest")

    // コマンド: 戻り値は文字列。対話で呼ぶとエコーに同じ文、構造化ではエコーに出さない
    let e = fresh()
    e.message("")
    let r = (try? e.call("version"))?.stringValue ?? ""
    check(r.hasPrefix("nem ") || r.hasPrefix("この起動"), "version returns the text (\(r))")
    check(e.echo == "", "version called structurally does not echo (\(e.echo))")
    e.run("version")
    check(e.echo == r, "M-x version echoes the same text (\(e.echo))")
    check(e.returnType(of: e.commands["version"]!) == "string", "version returnType string")
}
