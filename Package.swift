// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "L-Grid",
    platforms: [.macOS(.v14)],
    targets: [
        // 逻辑层单独成库目标，便于写单元测试（可执行目标做测试宿主很别扭）。
        .target(
            name: "GridCore",
            path: "Sources/GridCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // 可执行目标只放入口。
        .executableTarget(
            name: "LGrid",
            dependencies: ["GridCore"],
            path: "Sources/App"
        ),
        .testTarget(
            name: "GridCoreTests",
            dependencies: ["GridCore"],
            path: "Tests/GridCoreTests"
        ),
    ]
)
