import DingWeeklyCore
import Foundation
import AppKit
import Observation
import UserNotifications

/// M5：全局状态中心、两级过滤、持久化与业务流程编排
@MainActor
@Observable
final class WorkStore {
var settings: AppSettings = AppSettings()
var messages: [ChatMessage] = []
var latestReport: String = ""
var excludedGroups: [String] = []
var isOCRunning: Bool = false
var isGenerating: Bool = false
var statusText: String = "就绪"
var progress: CrawlerProgress? = nil
var reportStyle: ReportStyle = .project
var diagnostic: OCRDiagnosticSnapshot? = nil
var diagnosticPreview: NSImage? = nil
var archivedWeeks: [ArchivedWeekFile] = []
var latestArchivedFileURL: URL? = nil
var axNodeCount: Int = 0
var retrospectiveText: String = ""
var lastError: String? = nil
var apiKeyConfigured: Bool = false

// 所有非 UI 服务实例标记 @ObservationIgnored 并在 init() 中初始化，禁止 @Observable 中使用 lazy var
@ObservationIgnored private var clipboardWatcher: ClipboardWatcher? = nil
@ObservationIgnored private let crawler: DingTalkAutoCrawler
@ObservationIgnored private let ai: CloudAIService
@ObservationIgnored private let schedule: ScheduleManager
@ObservationIgnored private let storeURL: URL
@ObservationIgnored private var extractionTask: Task<Void, Never>? = nil
@ObservationIgnored private var lastBackupAt: Date = .distantPast
@ObservationIgnored private var archivePollTask: Task<Void, Never>? = nil
@ObservationIgnored private var lastArchiveSignature: String = ""
@ObservationIgnored private var streamBuffer: String = ""
@ObservationIgnored private var lastStreamFlush: Date = .distantPast
@ObservationIgnored private var streamedAny: Bool = false

init() {
let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
let dir = support.appendingPathComponent("DingWeekly", isDirectory: true)
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
self.storeURL = dir.appendingPathComponent("store.json")
self.crawler = DingTalkAutoCrawler.shared
self.ai = CloudAIService.shared
self.schedule = ScheduleManager.shared


restore()
apiKeyConfigured = !(ai.loadAPIKey() ?? "").isEmpty
bindServices()
self.clipboardWatcher = ClipboardWatcher { [weak self] in self?.settings ?? AppSettings() }
self.clipboardWatcher?.start()
schedule.start(settingsProvider: { [weak self] in self?.settings ?? AppSettings() }, onTrigger: { [weak self] in
self?.runFullAutoExtraction()
}, onScheduledRun: { [weak self] key in
guard let self else { return }
self.settings.lastScheduledRunDate = key
self.persist()
})
schedule.requestNotificationPermission()
reloadArchives()
lastArchiveSignature = archiveSignature()
startArchivePolling()
}

// MARK: - 持久化

func persist() {
let payload = PersistedPayload(
settings: settings, messages: messages,
latestReport: latestReport, excludedGroups: excludedGroups
)
do {
let data = try JSONEncoder().encode(payload)
// 备份节流：每 5 分钟最多保留一份 .bak，避免低配机器上每次写盘都翻倍 I/O
if FileManager.default.fileExists(atPath: storeURL.path),
Date().timeIntervalSince(lastBackupAt) > 300 {
let backupURL = storeURL.appendingPathExtension("bak")
try? FileManager.default.removeItem(at: backupURL)
try? FileManager.default.copyItem(at: storeURL, to: backupURL)
lastBackupAt = Date()
}
try data.write(to: storeURL, options: .atomic)
} catch {
lastError = "状态保存失败：\(error.localizedDescription)"
}
}

private func applyPayload(_ payload: PersistedPayload) {
settings = payload.settings
messages = payload.messages
latestReport = payload.latestReport
excludedGroups = payload.excludedGroups
}

private func restore() {
let backupURL = storeURL.appendingPathExtension("bak")
if let data = try? Data(contentsOf: storeURL) {
if let payload = try? JSONDecoder().decode(PersistedPayload.self, from: data) {
applyPayload(payload)
return
}
// 主文件损坏：隔离现场，再尝试从 .bak 恢复
let corruptURL = storeURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
try? FileManager.default.moveItem(at: storeURL, to: corruptURL)
if let bak = try? Data(contentsOf: backupURL), let payload = try? JSONDecoder().decode(PersistedPayload.self, from: bak) {
applyPayload(payload)
lastError = "store.json 损坏，已隔离并自动从备份恢复"
} else {
lastError = "store.json 损坏且无可用备份，已隔离为 \(corruptURL.lastPathComponent)"
}
return
}
// 主文件不存在但存在备份时尝试恢复
if let bak = try? Data(contentsOf: backupURL), let payload = try? JSONDecoder().decode(PersistedPayload.self, from: bak) {
applyPayload(payload)
}
}

private func bindServices() {
clipboardWatcher?.onCapturedText = { [weak self] text in
Task { @MainActor in self?.ingestPlainText(text) }
}
crawler.onMessages = { [weak self] newMessages, group in
self?.append(newMessages, group: group)
}
crawler.onProgress = { [weak self] p in
guard let self else { return }
self.progress = p
if let reason = p.stoppedReason {
self.statusText = "\(p.groupName)：\(reason)（共 \(p.messageCount) 条）"
} else {
self.statusText = "巡检 \(p.sessionIndex + 1)/\(p.sessionTotal) · \(p.groupName) · 第 \(p.page) 屏 · \(p.messageCount) 条"
}
}
}

// MARK: - 采集

func startFullAutoExtraction() { runFullAutoExtraction() }

func runFullAutoExtraction() {
guard !isOCRunning else { return }
isOCRunning = true
lastError = nil
let snapshot = settings
let window = DateDividerParser.effectiveWindow(settings: snapshot)
statusText = "正在自动巡检钉钉最近会话…"
schedule.startCaffeinate()
extractionTask = Task { @MainActor [weak self] in
guard let self else { return }
defer {
self.isOCRunning = false
self.schedule.stopCaffeinate()
self.extractionTask = nil
}
do {
let count = try await self.crawler.runFullAutoExtraction(settings: snapshot, window: window)
self.statusText = "自动采集完成，共 \(count) 条消息"
self.schedule.notifyCompletion(title: "钉钉周报采集完成", body: "本次共采集 \(count) 条消息，可打开工作台生成周报。")
self.persist()
} catch is CancellationError {
self.statusText = "已取消采集"
} catch {
self.lastError = error.localizedDescription
self.statusText = "采集失败：\(error.localizedDescription)"
self.schedule.notifyCompletion(title: "钉钉周报采集失败", body: error.localizedDescription)
}
}
}

func stopExtraction() {
crawler.cancel()
extractionTask?.cancel()
statusText = "正在停止…"
}

/// 单帧测试识别：用于实机校准 OCR 与版面坐标
func captureSingleFrame() async {
guard let scWindow = await crawler.findDingTalkSCWindow() else {
lastError = "未找到钉钉窗口，请先打开钉钉。"
return
}
do {
let image = try await VisionOCRService.shared.captureWindow(scWindow)
let blocks = try await VisionOCRService.shared.recognize(image: image)
let window = DateDividerParser.effectiveWindow(settings: settings)
let result = VisionOCRService.shared.parseFrame(blocks, window: window, settings: settings)
diagnostic = VisionOCRService.shared.lastDiagnostic
diagnosticPreview = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
axNodeCount = crawler.probeAXMessageNodes(settings: settings)
statusText = "单帧识别：\(blocks.count) 个文字块 → \(result.items.count) 条消息（仅诊断，未入库；AX 文本节点 \(axNodeCount) 个）"
} catch {
lastError = error.localizedDescription
statusText = "单帧识别失败：\(error.localizedDescription)"
}
}

func ingestPlainText(_ text: String) {
let window = DateDividerParser.effectiveWindow(settings: settings)
let result = DingTalkTextParser.parsePlainText(text, window: window, settings: settings)
let batchId = UUID().uuidString
let group = result.detectedGroupTitle ?? "剪贴板导入"
let parsed = result.items.map { item in
ChatMessage(
batchId: batchId, sourceGroup: group, sender: item.sender,
msgTime: item.msgTime, content: item.content,
contentHash: MessageEvaluator.contentHash(sender: item.sender, msgTime: item.msgTime, content: item.content)
)
}
append(parsed, group: group)
statusText = "剪贴板导入 \(parsed.count) 条消息"
}

private func append(_ newMessages: [ChatMessage], group: String) {
guard !newMessages.isEmpty else { return }
var existing = Set(messages.map(\.contentHash))
for msg in newMessages where !existing.contains(msg.contentHash) {
messages.append(msg)
existing.insert(msg.contentHash)
}
persist()
}

// MARK: - AI 与归档

// 流式输出节流：整段补齐的部分先攒着，约 80ms 或遇到换行再推给界面，避免每个 token 都重绘 Markdown
private func applyStreamDelta(_ delta: String, toReport: Bool) {
streamBuffer += delta
streamedAny = true
if Date().timeIntervalSince(lastStreamFlush) > 0.08 || delta.contains("\n") {
if toReport {
latestReport = streamBuffer
} else {
retrospectiveText = streamBuffer
}
lastStreamFlush = Date()
}
}

func generateReport() async {
guard !isGenerating else { return }
isGenerating = true
lastError = nil
statusText = "正在生成周报…"
let window = DateDividerParser.effectiveWindow(settings: settings)
let evaluated = MessageEvaluator.evaluate(messages, settings: settings, excludedGroups: excludedGroups)
let fmt = DateFormatter()
fmt.dateFormat = "yyyy-MM-dd"
let rangeText = "\(fmt.string(from: window.start)) ~ \(fmt.string(from: Calendar.current.date(byAdding: .day, value: -1, to: window.end) ?? window.start))"
do {
if !apiKeyConfigured {
// 无云端 API Key：不调用任何第三方模型，仅归档素材骨架，正文交给 WorkBuddy（MCP）撰写
let placeholder = "> ⏳ 周报正文待生成：当前未配置云端 API Key。\n> 可让 WorkBuddy 通过 dingweekly MCP 读取本周素材（list_pending）并写回正文（save_report）。"
latestReport = placeholder
if settings.enableAutoArchive {
latestArchivedFileURL = try ArchiveService.saveWeeklyReport(
report: placeholder, messages: messages, settings: settings, window: window
)
reloadArchives()
}
statusText = "素材已归档，等待 WorkBuddy 撰写正文"
persist()
isGenerating = false
return
}
latestReport = ""
streamBuffer = ""
streamedAny = false
lastStreamFlush = .distantPast
let text = try await ai.generateWeeklyReport(
messages: evaluated, settings: settings, style: reportStyle, dateRange: rangeText,
onDelta: { [weak self] delta in self?.applyStreamDelta(delta, toReport: true) }
)
latestReport = text
streamBuffer = ""
if settings.enableAutoArchive && !text.hasPrefix("所选时间范围内") {
latestArchivedFileURL = try ArchiveService.saveWeeklyReport(
report: text, messages: messages, settings: settings, window: window
)
reloadArchives()
}
statusText = "周报已生成"
persist()
} catch {
if streamedAny {
lastError = "生成中断：\(error.localizedDescription)"
statusText = "生成中断，已保留已生成的部分内容"
} else {
lastError = error.localizedDescription
statusText = "生成失败：\(error.localizedDescription)"
}
streamBuffer = ""
}
isGenerating = false
}

func generateRetrospective(scope: RetrospectiveScope) async {
guard !isGenerating else { return }
isGenerating = true
lastError = nil
statusText = "正在生成\(scope.rawValue)…"
do {
if !apiKeyConfigured {
retrospectiveText = "> ⏳ 复盘待生成：当前未配置云端 API Key。\n> 可让 WorkBuddy 通过 dingweekly MCP 的 get_range 读取所选周次的归档，生成复盘后再用 save_report 写回对应周报。"
statusText = "复盘需由 WorkBuddy 生成（未配置 API Key）"
isGenerating = false
return
}
retrospectiveText = ""
streamBuffer = ""
streamedAny = false
lastStreamFlush = .distantPast
retrospectiveText = try await ai.generateRetrospective(
weekFiles: archivedWeeks, scope: scope, settings: settings,
onDelta: { [weak self] delta in self?.applyStreamDelta(delta, toReport: false) }
)
streamBuffer = ""
statusText = "\(scope.rawValue)已生成"
} catch {
if streamedAny {
lastError = "复盘中断：\(error.localizedDescription)"
statusText = "复盘中断，已保留已生成的部分内容"
} else {
lastError = error.localizedDescription
statusText = "复盘失败：\(error.localizedDescription)"
}
streamBuffer = ""
}
isGenerating = false
}

func reloadArchives() { archivedWeeks = ArchiveService.loadArchivedWeeks(settings: settings) }

/// 归档目录指纹：文件数 + 最新修改时间（只读元数据，成本极低）
private func archiveSignature() -> String {
let root = ArchiveService.archiveRoot(settings: settings)
guard let en = FileManager.default.enumerator(
at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
) else { return "0|0" }
var count = 0
var latest: TimeInterval = 0
for case let url as URL in en where url.pathExtension.lowercased() == "md" {
count += 1
if let d = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970, d > latest {
latest = d
}
}
return "\(count)|\(latest)"
}

private func startArchivePolling() {
archivePollTask?.cancel()
archivePollTask = Task { @MainActor [weak self] in
while !Task.isCancelled {
try? await Task.sleep(nanoseconds: 4_000_000_000)
guard let self else { return }
self.refreshArchivesIfChanged()
}
}
}

/// 归档被外部改动（例如 WorkBuddy 通过 MCP 写回周报正文）后，自动刷新列表并同步工作台正文
func refreshArchivesIfChanged() {
let sig = archiveSignature()
guard sig != lastArchiveSignature else { return }
lastArchiveSignature = sig
reloadArchives()
guard let url = latestArchivedFileURL?.standardizedFileURL,
let week = archivedWeeks.first(where: { $0.fileURL.standardizedFileURL == url }) else { return }
if week.reportBodyOnly != latestReport {
latestReport = week.reportBodyOnly
statusText = "已同步外部写入的周报正文"
}
}

func saveEditedReport(_ body: String, to fileURL: URL) {
do {
try ArchiveService.updateReportBody(fileURL: fileURL, newBody: body)
latestReport = body
reloadArchives()
statusText = "已回写归档文件"
} catch {
lastError = error.localizedDescription
}
}

// MARK: - 交互与设置

var evaluatedMessages: [EvaluatedMessage] {
MessageEvaluator.evaluate(messages, settings: settings, excludedGroups: excludedGroups)
}

var groupSummaries: [GroupSummary] {
MessageEvaluator.groupSummaries(evaluatedMessages, excludedGroups: excludedGroups)
}

func toggleGroupExclusion(_ name: String) {
if excludedGroups.contains(name) {
excludedGroups.removeAll { $0 == name }
} else {
excludedGroups.append(name)
}
persist()
}

func setManualOverride(messageID: UUID, _ value: Bool?) {
guard let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }
messages[idx].manualOverride = value
persist()
}

func clearMessages() {
messages.removeAll()
latestReport = ""
latestArchivedFileURL = nil
persist()
statusText = "已清空素材库"
}

func saveAPIKey(_ key: String) {
do {
try ai.saveAPIKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
apiKeyConfigured = true
lastError = nil
statusText = "API Key 已保存到 Keychain"
} catch {
lastError = error.localizedDescription
}
}

func deleteAPIKey() {
ai.deleteAPIKey()
apiKeyConfigured = false
statusText = "已删除 API Key"
}

func effectiveWindow() -> DateBoundary {
DateDividerParser.effectiveWindow(settings: settings)
}
}
