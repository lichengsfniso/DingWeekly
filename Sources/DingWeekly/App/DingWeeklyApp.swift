import DingWeeklyCore
import AppKit
import SwiftUI

/// 保证作为标准 macOS App 运行：启动台、Dock、⌘Tab 均可见，同时保留菜单栏快捷入口
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
func applicationDidFinishLaunching(_ notification: Notification) {
NSApp.setActivationPolicy(.regular)
NSApp.activate(ignoringOtherApps: true)
}
func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
false
}
}

@main
struct DingWeeklyApp: App {
@NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
@MyState private var store = WorkStore()
var body: some Scene {
// 1. 顶部菜单栏快捷入口（macOS 14 兼容图标 doc.text）
MenuBarExtra(
"钉钉周报",
systemImage: store.isOCRunning ? "viewfinder.circle.fill" : "doc.text"
) {
MenuBarView(store: store)
}
.menuBarExtraStyle(.window)
// 2. 启动台 / Dock 打开后显示的主工作台
Window("钉钉周报工作台", id: "workspace") {
RootWorkspaceView(store: store)
}
.defaultSize(width: 1120, height: 720)
.windowStyle(.hiddenTitleBar)
// 3. 原生偏好设置窗口
Settings {
SettingsView(store: store)
}
}
}
