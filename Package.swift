// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "nem",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "nem", targets: ["nem"]),
        .executable(name: "nem-mcp", targets: ["nem-mcp"]),
    ],
    targets: [
        // エディタの中核（AppKit に依存しない。テスト対象）
        .target(name: "NemCore"),
        // 拡張言語 JavaScript（JavaScriptCore）
        .target(name: "NemScript", dependencies: ["NemCore"],
                linkerSettings: [.linkedFramework("JavaScriptCore")]),
        // Apple Intelligence（端末内モデル。FoundationModels は CLT の SDK に含まれる）
        .target(name: "NemAssist", dependencies: ["NemCore"],
                linkerSettings: [.linkedFramework("FoundationModels")]),
        // AppKit のアプリ本体
        .executableTarget(name: "nem", dependencies: ["NemCore", "NemScript", "NemAssist"],
                          linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("WebKit")]),
        // 単体テスト（CommandLineTools には XCTest/Testing が無いので自前の実行形式で回す）
        .executableTarget(name: "nem-selftest", dependencies: ["NemCore", "NemScript", "NemAssist"]),
        // 速さの計測（release で走らせる）
        .executableTarget(name: "nem-bench", dependencies: ["NemCore", "NemScript"]),
        // 画面なしで M-x ai を走らせる（検証・自動化）
        .executableTarget(name: "nem-agent", dependencies: ["NemCore", "NemScript", "NemAssist"]),
        // 起動中の nem を MCP のツールとして見せる（AD-3。~/.nem/nem.sock につなぐ）
        .executableTarget(name: "nem-mcp"),
        // 仕様の機械出力（コマンド・設定項目・モード・キー割り当てを docs/spec/generated へ。nem.win との突き合わせ用）
        .executableTarget(name: "nem-spec", dependencies: ["NemCore", "NemScript", "NemAssist"]),
    ]
)
