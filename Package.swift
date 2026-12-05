// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ai-usage-bar",
    platforms: [.macOS(.v14)],
    targets: [
        // UI を持たないロジック。CLI の起動・応答の解析・アカウント一覧・セッション検出
        .target(name: "UsageCore"),
        .executableTarget(
            name: "AIUsageBar",
            dependencies: ["UsageCore"],
            // アイコンは scripts/build-app.sh が .app の Contents/Resources へ置く（SPM のリソースバンドルは .app から探せない）
            exclude: ["Resources"]
        ),
        // Command Line Tools だけでは XCTest も swift-testing も動かないので、検査は実行ファイルにする
        .executableTarget(name: "SelfTest", dependencies: ["UsageCore"]),
    ],
    swiftLanguageModes: [.v5]
)
