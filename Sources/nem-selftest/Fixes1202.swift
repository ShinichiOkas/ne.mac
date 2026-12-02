import Foundation
import NemCore

// nem.win の仕様の追加・変更への追従（2026-12-02。S-17・S-18・S-30・S-31・S-55・S-66・S-67）の検査。main.swift から呼ぶ
func fixes1202Tests() {
    versionTests()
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
