// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ne",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ne", targets: ["ne"]),
        .executable(name: "ne-mcp", targets: ["ne-mcp"]),
    ],
    targets: [
        // エディタの中核（AppKit に依存しない。テスト対象）
        .target(name: "NECore"),
        // 拡張言語 JavaScript（JavaScriptCore）
        .target(name: "NEScript", dependencies: ["NECore"],
                linkerSettings: [.linkedFramework("JavaScriptCore")]),
        // Apple Intelligence（端末内モデル。FoundationModels は CLT の SDK に含まれる）
        .target(name: "NEAssist", dependencies: ["NECore"],
                linkerSettings: [.linkedFramework("FoundationModels")]),
        // AppKit のアプリ本体
        .executableTarget(name: "ne", dependencies: ["NECore", "NEScript", "NEAssist"],
                          linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("WebKit")]),
        // 単体テスト（CommandLineTools には XCTest/Testing が無いので自前の実行形式で回す）
        .executableTarget(name: "ne-selftest", dependencies: ["NECore", "NEScript", "NEAssist"]),
        // 速さの計測（release で走らせる）
        .executableTarget(name: "ne-bench", dependencies: ["NECore"]),
        // 画面なしで M-x ai を走らせる（検証・自動化）
        .executableTarget(name: "ne-agent", dependencies: ["NECore", "NEScript", "NEAssist"]),
        // 起動中の ne を MCP のツールとして見せる（AD-3。~/.ne/ne.sock につなぐ）
        .executableTarget(name: "ne-mcp"),
    ]
)
