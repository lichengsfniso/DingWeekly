// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "dingweekly-mcp",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "dingweekly-mcp", targets: ["dingweekly-mcp"])
    ],
    targets: [
        .executableTarget(
            name: "dingweekly-mcp",
            path: "Sources/dingweekly-mcp"
        )
    ]
)
