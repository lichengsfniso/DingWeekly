import DingWeeklyCore
import SwiftUI
import AppKit

struct SettingsView: View {
@Bindable var store: WorkStore
@MyState private var apiKeyInput = ""
@MyState private var selectedTab = 0

var body: some View {
TabView(selection: $selectedTab) {
identityForm.tag(0).tabItem { Label("身份与过滤", systemImage: "person.text.rectangle") }
captureForm.tag(1).tabItem { Label("采集与日期", systemImage: "calendar") }
aiForm.tag(2).tabItem { Label("云端 AI", systemImage: "sparkles") }
scheduleForm.tag(3).tabItem { Label("定时与归档", systemImage: "clock") }
}
.frame(width: 640, height: 520)
.padding(16)
.onAppear { apiKeyInput = "" }
.onChange(of: store.settings) { _, _ in store.persist() }
}

private var identityForm: some View {
Form {
Section("身份认领") {
TextField("我的钉钉姓名（多个用逗号分隔）", text: $store.settings.myNames)
.help("用于把群聊中「我」的发言归因到个人周报")
TextField("重点联系人（逗号分隔）", text: $store.settings.vipContacts)
Toggle("仅保留本人发言", isOn: $store.settings.onlyCaptureMyOwnLines)
}
Section("本地两级过滤 · 第一级规则") {
TextField("业务关键词（逗号分隔）", text: $store.settings.keywords, axis: .vertical)
TextField("忽略词（逗号分隔）", text: $store.settings.ignoreWords, axis: .vertical)
Stepper("命中消息前 \(store.settings.ctxBefore) 条上下文", value: $store.settings.ctxBefore, in: 0...8)
Stepper("命中消息后 \(store.settings.ctxAfter) 条上下文", value: $store.settings.ctxAfter, in: 0...8)
}
Section("脱敏") {
Toggle("上传云端 AI 前自动脱敏", isOn: $store.settings.enableDesensitize)
TextField("自定义敏感词（逗号分隔）", text: $store.settings.sensitiveWords, axis: .vertical)
.help("自动替换手机号、邮箱以及此处列出的敏感词")
}
}
.formStyle(.grouped)
}

private var captureForm: some View {
Form {
Section("时间范围") {
Picker("采集模式", selection: $store.settings.captureMode) {
ForEach(CaptureMode.allCases) { Text($0.rawValue).tag($0) }
}
.pickerStyle(.segmented)
if store.settings.captureMode == .customRange {
DatePicker("开始日期", selection: $store.settings.captureStartDate, displayedComponents: .date)
DatePicker("结束日期", selection: $store.settings.captureEndDate, displayedComponents: .date)
Text("自动跳过晚于结束日期的新消息，遇到早于开始日期的日期分隔条时精准截停。")
.font(.caption).foregroundStyle(.secondary)
} else {
Stepper("回溯最近 \(store.settings.ocrLookbackDays) 天", value: $store.settings.ocrLookbackDays, in: 1...60)
}
Picker("翻页方向", selection: $store.settings.defaultDirection) {
ForEach(OCRDirection.allCases) { Text($0.rawValue).tag($0) }
}
Stepper("单会话最多识别 \(store.settings.defaultMaxPages) 屏", value: $store.settings.defaultMaxPages, in: 1...60)
}
Section("消息区裁切（提速与提准）") {
Slider(value: $store.settings.chatPaneWidthRatio, in: 0.12...0.45) {
Text("左侧会话栏占比")
} minimumValueLabel: {
Text("12%")
} maximumValueLabel: {
Text("45%")
}
Text("当前 \(Int(store.settings.chatPaneWidthRatio * 100))%：自动采集只识别右侧消息区，忽略左侧会话列表与顶部标题栏。")
.font(.caption).foregroundStyle(.secondary)
Stepper("顶部标题栏高度 \(Int(store.settings.chatPaneHeaderHeight)) pt", value: $store.settings.chatPaneHeaderHeight, in: 28...160, step: 4)
}
Section("全自动寻窗与最近会话巡检") {
Toggle("自动巡检最近会话", isOn: $store.settings.autoScanAllRecentChats)
Stepper("每次最多巡检 \(store.settings.maxSessionsPerScan) 个会话", value: $store.settings.maxSessionsPerScan, in: 1...50)
TextField("忽略的会话名（逗号分隔）", text: $store.settings.ignoredSessionNames, axis: .vertical)
TextField("定时巡检指定群（留空则巡检最近会话）", text: $store.settings.scheduledGroups, axis: .vertical)
Toggle("自动识别顶部群名", isOn: $store.settings.autoDetectGroupTitle)
Toggle("启用日期截停", isOn: $store.settings.enableDateCutoff)
}
Section("剪贴板静默监听") {
Toggle("开启剪贴板监听", isOn: $store.settings.autoCaptureClipboard)
Toggle("仅钉钉处于前台时解析", isOn: $store.settings.onlyWhenDingTalkFront)
}
}
.formStyle(.grouped)
}

private var aiForm: some View {
Form {
Section("云端 AI 提供商（OpenAI 兼容协议）") {
Picker("服务商", selection: $store.settings.provider) {
ForEach(AIProvider.allCases) { Text($0.rawValue).tag($0) }
}
.onChange(of: store.settings.provider) { _, new in
store.settings.apiBaseURL = new.defaultBaseURL
store.settings.apiModel = new.defaultModel
}
TextField("接口地址", text: $store.settings.apiBaseURL)
TextField("模型名称", text: $store.settings.apiModel)
}
Section("API Key（仅存 macOS Keychain，不写入 store.json）") {
HStack {
SecureField(store.apiKeyConfigured ? "已配置，如需更换请重新输入" : "粘贴 API Key", text: $apiKeyInput)
Button("保存") { store.saveAPIKey(apiKeyInput); apiKeyInput = "" }
.buttonStyle(.borderedProminent)
.disabled(apiKeyInput.isEmpty)
if store.apiKeyConfigured {
Button("删除", role: .destructive) { store.deleteAPIKey() }
.buttonStyle(.bordered)
}
}
Text("仅经过本地过滤与脱敏的文本会发送给云端模型，截图永不落盘、不上传。")
.font(.caption).foregroundStyle(.secondary)
}
}
.formStyle(.grouped)
}

private var scheduleForm: some View {
Form {
Section("定时任务") {
Toggle("开启定时自动采集", isOn: $store.settings.enableSchedule)
DatePicker("执行时间", selection: Binding(
get: {
var comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
comps.hour = store.settings.scheduleHour
comps.minute = store.settings.scheduleMinute
return Calendar.current.date(from: comps) ?? Date()
},
set: { date in
let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
store.settings.scheduleHour = comps.hour ?? 18
store.settings.scheduleMinute = comps.minute ?? 30
}
), displayedComponents: .hourAndMinute)
.disabled(!store.settings.enableSchedule)
Text("执行工作日：")
HStack(spacing: 10) {
ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
let label = ["日", "一", "二", "三", "四", "五", "六"][day - 1]
Button(label) {
if store.settings.scheduleWeekdays.contains(day) {
store.settings.scheduleWeekdays.removeAll { $0 == day }
} else {
store.settings.scheduleWeekdays.append(day)
}
}
.buttonStyle(.bordered)
.tint(store.settings.scheduleWeekdays.contains(day) ? Color(red: 0, green: 0.659, blue: 0.349) : .secondary)
.controlSize(.small)
}
}
Toggle("定时点锁屏时，下次解锁自动补采", isOn: $store.settings.catchUpOnUnlock)
}
Section("本地 Markdown 归档") {
Toggle("生成周报时自动归档", isOn: $store.settings.enableAutoArchive)
TextField("归档目录", text: $store.settings.archiveFolderPath)
Button("打开归档目录") {
let path = store.settings.archiveFolderPath.replacingOccurrences(of: "~", with: NSHomeDirectory())
NSWorkspace.shared.open(URL(fileURLWithPath: path))
}
.buttonStyle(.bordered)
Toggle("按年份分子目录", isOn: $store.settings.archiveGroupByYearFolder)
Toggle("归档包含聊天附录", isOn: $store.settings.archiveIncludeRawMessages)
Toggle("附录同样脱敏", isOn: $store.settings.archiveApplyDesensitize)
}
}
.formStyle(.grouped)
}
}
