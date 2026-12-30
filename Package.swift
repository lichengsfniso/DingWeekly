// swift-tools-version: 5.9
import PackageDescription
let package = Package(
name: "DingWeekly",
defaultLocalization: "zh-Hans",
platforms: [
.macOS(.v14)
],
products: [
.executable(name: "DingWeekly", targets: ["DingWeekly"])
],
targets: [
.executableTarget(
name: "DingWeekly",
path: "Sources/DingWeekly",
linkerSettings: [
.linkedFramework("AppKit"),
.linkedFramework("ApplicationServices"),
.linkedFramework("CoreGraphics"),
.linkedFramework("ScreenCaptureKit"),
.linkedFramework("Security"),
.linkedFramework("UserNotifications"),
.linkedFramework("Vision"),
]
)
]
)
