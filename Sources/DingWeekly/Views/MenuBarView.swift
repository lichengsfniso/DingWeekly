import DingWeeklyCore
import SwiftUI
import AppKit

struct MenuBarView: View {
@Bindable var store: WorkStore
@Environment(\.openWindow) private var openWindow

var body: some View {
VStack(alignment: .leading, spacing: 10) {
HStack {
Text("钉钉周报").font(.headline)
Spacer()
StatusBadge(text: store.isOCRunning ? "采集中" : "就绪", color: store.isOCRunning ? .orange : AppTheme.success)
}
Text(store.statusText)
.font(.caption)
.foregroundStyle(.secondary)
.lineLimit(2)
.frame(maxWidth: .infinity, alignment: .leading)

Divider()

Button {
if store.isOCRunning { store.stopExtraction() } else { store.startFullAutoExtraction() }
} label: {
Label(store.isOCRunning ? "停止自动采集" : "全自动采集本周", systemImage: store.isOCRunning ? "stop.circle" : "play.circle.fill")
}
.buttonStyle(.plain)

Button {
Task { await store.captureSingleFrame() }
} label: {
Label("单帧识别诊断", systemImage: "viewfinder")
}
.buttonStyle(.plain)

Button {
Task { await store.generateReport() }
} label: {
Label("生成周报", systemImage: "doc.text")
}
.buttonStyle(.plain)
.disabled(store.isGenerating)

Divider()

Button("打开工作台") { openWindow(id: "workspace") }
.buttonStyle(.plain)

SettingsLink {
Label("偏好设置…", systemImage: "gearshape")
}
.buttonStyle(.plain)

Button {
if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
NSWorkspace.shared.open(url)
}
} label: {
Label("系统权限设置…", systemImage: "lock.shield")
}
.buttonStyle(.plain)

Divider()

Button("退出 DingWeekly") { NSApp.terminate(nil) }
.buttonStyle(.plain)
}
.padding(12)
.frame(width: 240)
}
}
