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
            // Info.plist とアイコンは Scripts/build-app.sh が .app へ置く（SPM のリソースバンドルは .app から探せない）
            exclude: ["Info.plist", "Resources"]
        ),
        // swift-testing。Command Line Tools だけの環境では素の swift test が動かないので、Scripts/test.sh で流す
        .testTarget(name: "UsageCoreTests", dependencies: ["UsageCore"]),
    ],
    swiftLanguageModes: [.v5]
)
