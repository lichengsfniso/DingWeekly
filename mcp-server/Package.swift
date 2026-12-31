// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "dingweekly-mcp",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "dingweekly-mcp", targets: ["dingweekly-mcp"])
    ],
    dependencies: [
        // 复用 App 的领域模型 / 相关性打分 / 脱敏实现（位于仓库根目录）
        .package(path: "..")
    ],
    targets: [
        .executableTarget(
            name: "dingweekly-mcp",
            dependencies: [
                .product(name: "DingWeeklyCore", package: "DingWeekly")
            ],
            path: "Sources/dingweekly-mcp"
        )
    ]
)
