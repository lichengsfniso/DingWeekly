import DingWeeklyCore
import SwiftUI
import AppKit

struct MainWorkspaceView: View {
@Bindable var store: WorkStore
@MyState private var selectedTab = 0
@MyState private var searchText = ""
@MyState private var selectedGroup: String? = nil

var body: some View {
VStack(spacing: 0) {
// 顶部工具栏
HStack(spacing: 12) {
Text("钉钉周报工作台")
.font(.title3.weight(.semibold))
StatusBadge(text: store.isOCRunning ? "采集中" : (store.isGenerating ? "生成中" : "就绪"),
color: store.isOCRunning ? .orange : (store.isGenerating ? .blue : AppTheme.success))
Spacer()
Text(store.statusText)
.font(.caption)
.foregroundStyle(.secondary)
.lineLimit(1)
Button {
if store.isOCRunning { store.stopExtraction() } else { store.startFullAutoExtraction() }
} label: {
Label(store.isOCRunning ? "停止采集" : "全自动采集", systemImage: store.isOCRunning ? "stop.circle" : "play.circle.fill")
}
.buttonStyle(.borderedProminent)
.tint(Color(red: 0, green: 0.659, blue: 0.349))
Button {
Task { await store.captureSingleFrame() }
} label: { Label("单帧诊断", systemImage: "viewfinder") }
.buttonStyle(.bordered)
.controlSize(.small)
}
.padding(.horizontal, 16)
.padding(.vertical, 12)
.background(AppTheme.windowBackground)

Divider()

Picker("", selection: $selectedTab) {
Text("工作台").tag(0)
Text("历史复盘").tag(1)
Text("OCR 校准").tag(2)
}
.pickerStyle(.segmented)
.padding(.horizontal, 16)
.padding(.vertical, 8)

if let err = store.lastError {
HStack {
Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AppTheme.warning)
Text(err).font(.caption).lineLimit(2)
Spacer()
Button("关闭") { store.lastError = nil }.buttonStyle(.plain).font(.caption)
}
.padding(.horizontal, 16)
.padding(.vertical, 6)
.background(AppTheme.warning.opacity(0.1))
}

Divider()

switch selectedTab {
case 0: workspaceColumns
case 1: RetrospectiveView(store: store)
default: diagnosticPanel
}
}
.frame(minWidth: 1000, minHeight: 660)
.background(AppTheme.windowBackground)
.onChange(of: store.settings) { _, _ in store.persist() }
}

// MARK: - 三栏工作台

private var workspaceColumns: some View {
HStack(spacing: 0) {
// 左栏：群汇总
VStack(alignment: .leading, spacing: 8) {
HStack {
Text("会话 (\(store.groupSummaries.count))").font(.headline)
Spacer()
Button("清空") { store.clearMessages() }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
}
Text(rangeDescription)
.font(.caption2)
.foregroundStyle(.secondary)
ScrollView {
LazyVStack(alignment: .leading, spacing: 4) {
ForEach(store.groupSummaries) { g in
HStack(spacing: 6) {
Button {
selectedGroup = (selectedGroup == g.name) ? nil : g.name
} label: {
VStack(alignment: .leading, spacing: 2) {
Text(g.name).font(.subheadline).lineLimit(1)
Text("相关 \(g.relevantCount) / 共 \(g.totalCount)")
.font(.caption2).foregroundStyle(.secondary)
}
}
.buttonStyle(.plain)
.frame(maxWidth: .infinity, alignment: .leading)
Button {
store.toggleGroupExclusion(g.name)
} label: {
Image(systemName: g.isExcluded ? "eye.slash" : "eye")
.foregroundStyle(g.isExcluded ? AppTheme.danger : .secondary)
}
.buttonStyle(.plain)
.help(g.isExcluded ? "取消排除该群" : "整群排除")
}
.padding(8)
.background(selectedGroup == g.name ? AppTheme.secondaryBackground : .clear)
.clipShape(RoundedRectangle(cornerRadius: 8))
}
}
}
}
.padding(12)
.frame(width: 220)
.background(AppTheme.controlBackground)

Divider()

// 中栏：消息明细
VStack(alignment: .leading, spacing: 8) {
HStack {
Text("消息素材 (\(store.messages.count))").font(.headline)
Spacer()
}
TextField("搜索发言人、群名或内容…", text: $searchText)
.textFieldStyle(.roundedBorder)
ScrollView {
LazyVStack(alignment: .leading, spacing: 6) {
ForEach(filteredMessages) { ev in
let m = ev.message
VStack(alignment: .leading, spacing: 4) {
HStack {
Text(m.sourceGroup).font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.accent)
Text(m.sender).font(.caption.weight(.medium))
Spacer()
Text(m.msgTime).font(.caption2).foregroundStyle(.secondary)
StatusBadge(text: ev.isRelevant ? "相关" : "已过滤", color: ev.isRelevant ? AppTheme.success : .secondary)
}
Text(m.content).font(.subheadline).lineLimit(4)
HStack {
Button(ev.message.manualOverride == true ? "已保留" : "保留") { store.setManualOverride(messageID: m.id, true) }
.buttonStyle(.plain).font(.caption2).foregroundStyle(AppTheme.success)
Button(ev.message.manualOverride == false ? "已排除" : "排除") { store.setManualOverride(messageID: m.id, false) }
.buttonStyle(.plain).font(.caption2).foregroundStyle(AppTheme.danger)
Button("恢复自动") { store.setManualOverride(messageID: m.id, nil) }
.buttonStyle(.plain).font(.caption2).foregroundStyle(.secondary)
}
}
.padding(10)
.background(AppTheme.controlBackground)
.overlay(RoundedRectangle(cornerRadius: 8).stroke(AppTheme.separator, lineWidth: 0.6))
.clipShape(RoundedRectangle(cornerRadius: 8))
}
}
}
}
.padding(12)
.frame(minWidth: 340, maxWidth: 420)
.background(AppTheme.windowBackground)

Divider()

// 右栏：周报
VStack(alignment: .leading, spacing: 10) {
HStack {
Picker("风格", selection: $store.reportStyle) {
ForEach(ReportStyle.allCases) { Text($0.rawValue).tag($0) }
}
.pickerStyle(.menu)
Spacer()
Button {
Task { await store.generateReport() }
} label: {
Label("生成周报", systemImage: "sparkles")
}
.buttonStyle(.borderedProminent)
.tint(Color(red: 0, green: 0.659, blue: 0.349))
.disabled(store.isGenerating)
}
MarkdownReportView(
report: store.latestReport,
onEditAndSave: { store.saveEditedReport($0, to: store.latestArchivedFileURL ?? URL(fileURLWithPath: "")) },
fileURL: store.latestArchivedFileURL
)
}
.padding(12)
.frame(minWidth: 380)
.background(AppTheme.controlBackground)
}
}

private var filteredMessages: [EvaluatedMessage] {
store.evaluatedMessages.filter { ev in
if let selectedGroup, ev.message.sourceGroup != selectedGroup { return false }
guard !searchText.isEmpty else { return true }
let haystack = "\(ev.message.sourceGroup) \(ev.message.sender) \(ev.message.content)"
return haystack.localizedCaseInsensitiveContains(searchText)
}
}

private var rangeDescription: String {
let w = store.effectiveWindow()
let f = DateFormatter()
f.dateFormat = "MM-dd"
let end = Calendar.current.date(byAdding: .day, value: -1, to: w.end) ?? w.start
return "采集区间：\(f.string(from: w.start)) ~ \(f.string(from: end))"
}

// MARK: - OCR 校准面板

private var diagnosticPanel: some View {
VStack(alignment: .leading, spacing: 12) {
SectionCard(title: "单帧识别与坐标校准", subtitle: "适配不同钉钉版本与屏幕缩放") {
HStack {
Button("单帧识别诊断") { Task { await store.captureSingleFrame() } }
.buttonStyle(.borderedProminent)
.tint(Color(red: 0, green: 0.659, blue: 0.349))
Spacer()
Text("自动采集时仅识别右侧消息区，左侧会话栏与顶部栏可在设置中微调占比")
.font(.caption).foregroundStyle(.secondary)
}
if let d = store.diagnostic {
HStack(spacing: 16) {
Label("文字块 \(d.blocks.count)", systemImage: "textformat")
Label("文本行 \(d.lines.count)", systemImage: "list.bullet")
Label("日期分隔 \(d.dividers.count)", systemImage: "calendar")
Label("消息 \(d.messageCount)", systemImage: "bubble.left")
}
.font(.caption)
.foregroundStyle(.secondary)
HStack(spacing: 8) {
Image(systemName: store.axNodeCount > 0 ? "bolt.fill" : "camera.viewfinder")
Text(store.axNodeCount > 0
? "AX 快通道可用：消息区读到 \(store.axNodeCount) 个文本节点，自动采集将直读文本、不再截图 OCR"
: "AX 快通道未读到消息文本，自动采集将回退截图 + 本地 OCR")
}
.font(.caption)
.foregroundStyle(store.axNodeCount > 0 ? AppTheme.success : AppTheme.secondaryText)
if !d.dividers.isEmpty {
Text("识别到的分隔条：\(d.dividers.joined(separator: " / "))")
.font(.caption2).foregroundStyle(.secondary)
}
}
if let img = store.diagnosticPreview {
Image(nsImage: img)
.resizable()
.aspectRatio(contentMode: .fit)
.frame(maxHeight: 460)
.overlay(
GeometryReader { geo in
ZStack {
if let d = store.diagnostic {
ForEach(Array(d.lines.enumerated()), id: \.offset) { _, rect in
let scaleX = geo.size.width / max(1, CGFloat(img.size.width))
let scaleY = geo.size.height / max(1, CGFloat(img.size.height))
Rectangle()
.stroke(Color(red: 0, green: 0.659, blue: 0.349).opacity(0.7), lineWidth: 1)
.frame(width: rect.width * scaleX, height: rect.height * scaleY)
.position(x: (rect.minX + rect.width / 2) * scaleX,
y: (rect.minY + rect.height / 2) * scaleY)
}
}
}
}
)
.border(AppTheme.separator)
} else {
Text("点击「单帧识别诊断」，查看当前钉钉窗口的识别结果与气泡坐标框。")
.foregroundStyle(.secondary)
.frame(maxWidth: .infinity, minHeight: 300)
}
}
.padding(16)
}
.frame(maxWidth: .infinity)
}
}
