// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DingWeekly",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "DingWeekly", targets: ["DingWeekly"]),
        // 共享核心：App 与 mcp-server（dingweekly-mcp）共同依赖，避免两套规则漂移
        .library(name: "DingWeeklyCore", targets: ["DingWeeklyCore"])
    ],
    targets: [
        .target(
            name: "DingWeeklyCore",
            path: "Sources/DingWeeklyCore"
        ),
        .executableTarget(
            name: "DingWeekly",
            dependencies: ["DingWeeklyCore"],
            path: "Sources/DingWeekly",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Security"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("Vision")
            ]
        )
    ]
)
