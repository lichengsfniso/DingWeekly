import DingWeeklyCore
import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import SwiftUI

/// 监测 app 需要的两项 macOS 系统权限（屏幕录制 / 辅助功能）
final class PermissionMonitor: ObservableObject {
@Published private(set) var screenRecordingGranted: Bool = false
@Published private(set) var accessibilityGranted: Bool = false
@Published private(set) var lastCheckedAt: Date = Date()

var allGranted: Bool { screenRecordingGranted && accessibilityGranted }

init() {
refresh()
}

func refresh() {
screenRecordingGranted = CGPreflightScreenCaptureAccess()
accessibilityGranted = AXIsProcessTrusted()
lastCheckedAt = Date()
}

/// 触发系统授权弹窗并跳转到「屏幕录制」设置页面
func requestScreenRecording() {
_ = CGRequestScreenCaptureAccess()
openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
refresh()
}

/// 触发系统授权弹窗并跳转到「辅助功能」设置页面
func requestAccessibility() {
_ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
refresh()
}

func openSettings(_ urlString: String) {
guard let url = URL(string: urlString) else { return }
NSWorkspace.shared.open(url)
}

/// 重新启动自身，让新授权的屏幕录制权限立即生效
func relaunchApp() {
let path = Bundle.main.bundlePath
guard path.hasSuffix(".app") else { return }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
task.arguments = ["-n", path]
try? task.run()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
NSApp.terminate(nil)
}
}
}

/// 首次启动时的授权引导面板：一次只引导一件事，授权后自动打勾
struct PermissionOnboardingView: View {
@ObservedObject var permissions: PermissionMonitor
@Binding var isPresented: Bool
@MyState private var hasAnnounced = false

private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

var body: some View {
VStack(alignment: .leading, spacing: 18) {
HStack(spacing: 12) {
ZStack {
RoundedRectangle(cornerRadius: 10, style: .continuous)
.fill(AppTheme.accent.opacity(0.12))
.frame(width: 44, height: 44)
Image(systemName: "hand.raised.fill")
.font(.system(size: 20, weight: .semibold))
.foregroundStyle(AppTheme.accent)
}
VStack(alignment: .leading, spacing: 2) {
Text("还差一步：授予两项系统权限")
.font(.title3.bold())
Text("这是 macOS 的安全要求，DingWeekly 要用它们来操作钉钉窗口和读取屏幕文字。")
.font(.caption)
.foregroundStyle(.secondary)
}
Spacer()
}

VStack(spacing: 10) {
permissionRow(
title: "辅助功能",
detail: "自动切换钉钉会话、滚动聊天记录（读取文本快通道）",
symbol: "accessibility",
granted: permissions.accessibilityGranted
) {
permissions.requestAccessibility()
}

permissionRow(
title: "屏幕录制",
detail: "截取钉钉窗口做本地 OCR（辅助功能读不到时的兜底）",
symbol: "viewfinder",
granted: permissions.screenRecordingGranted
) {
permissions.requestScreenRecording()
}
}

if permissions.allGranted {
HStack(spacing: 8) {
Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.success)
Text("两项权限已就绪，重新启动应用后即可开始采集。")
.font(.callout.weight(.medium))
}
.padding(10)
.frame(maxWidth: .infinity, alignment: .leading)
.background(AppTheme.success.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
} else {
Text("点「打开设置」后会直接跳到对应的系统设置页面，把「钉钉周报」右侧的开关打开即可；回到本窗口时状态会自动刷新。")
.font(.caption)
.foregroundStyle(.secondary)
.fixedSize(horizontal: false, vertical: true)
}

Divider()

HStack(spacing: 10) {
Button("刷新状态") { permissions.refresh() }
.buttonStyle(.bordered)

Spacer()

Button("稍后再说") { isPresented = false }
.buttonStyle(.plain)
.foregroundStyle(.secondary)

if permissions.allGranted {
Button("重新启动应用") { permissions.relaunchApp() }
.buttonStyle(.borderedProminent)
.tint(AppTheme.accent)
} else if !permissions.accessibilityGranted {
Button("去授权辅助功能") {
permissions.requestAccessibility()
}
.buttonStyle(.borderedProminent)
.tint(AppTheme.accent)
} else {
Button("去授权屏幕录制") {
permissions.requestScreenRecording()
}
.buttonStyle(.borderedProminent)
.tint(AppTheme.accent)
}
}
}
.padding(24)
.frame(width: 520)
.background(AppTheme.windowBackground)
.onReceive(timer) { _ in
let before = permissions.allGranted
permissions.refresh()
if !before && permissions.allGranted && !hasAnnounced {
hasAnnounced = true
NSSound.beep()
}
}
.onAppear { permissions.refresh() }
}

@ViewBuilder
private func permissionRow(
title: String,
detail: String,
symbol: String,
granted: Bool,
action: @escaping () -> Void
) -> some View {
HStack(alignment: .center, spacing: 12) {
Image(systemName: symbol)
.font(.system(size: 18))
.frame(width: 28)
.foregroundStyle(granted ? AppTheme.success : AppTheme.accent)

VStack(alignment: .leading, spacing: 2) {
HStack(spacing: 6) {
Text(title).font(.callout.weight(.semibold))
if granted {
Label("已授权", systemImage: "checkmark.seal.fill")
.font(.caption)
.foregroundStyle(AppTheme.success)
}
}
Text(detail)
.font(.caption)
.foregroundStyle(.secondary)
.fixedSize(horizontal: false, vertical: true)
}

Spacer()

if !granted {
Button("打开设置", action: action)
.buttonStyle(.bordered)
.controlSize(.small)
} else {
Image(systemName: "checkmark.circle.fill")
.foregroundStyle(AppTheme.success)
}
}
.padding(12)
.background(AppTheme.controlBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
.overlay(
RoundedRectangle(cornerRadius: 10, style: .continuous)
.stroke(granted ? AppTheme.success.opacity(0.35) : AppTheme.separator, lineWidth: 1)
)
}
}

/// 工作台根视图：负责首次启动时弹出授权引导，并在从系统设置返回时自动刷新权限状态
struct RootWorkspaceView: View {
@Bindable var store: WorkStore
@StateObject private var permissions = PermissionMonitor()
@MyState private var showOnboarding = false

var body: some View {
MainWorkspaceView(store: store)
.sheet(isPresented: $showOnboarding) {
PermissionOnboardingView(permissions: permissions, isPresented: $showOnboarding)
}
.onAppear {
permissions.refresh()
if !permissions.allGranted {
showOnboarding = true
}
}
.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
permissions.refresh()
}
}
}
