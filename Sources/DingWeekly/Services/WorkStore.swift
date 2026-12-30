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
}

// MARK: - 持久化

func persist() {
let payload = PersistedPayload(
settings: settings, messages: messages,
latestReport: latestReport, excludedGroups: excludedGroups
)
guard let data = try? JSONEncoder().encode(payload) else { return }
try? data.write(to: storeURL, options: .atomic)
}

private func restore() {
guard let data = try? Data(contentsOf: storeURL),
let payload = try? JSONDecoder().decode(PersistedPayload.self, from: data) else { return }
settings = payload.settings
messages = payload.messages
latestReport = payload.latestReport
excludedGroups = payload.excludedGroups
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
Task {
do {
let count = try await crawler.runFullAutoExtraction(settings: snapshot, window: window)
statusText = "自动采集完成，共 \(count) 条消息"
schedule.notifyCompletion(title: "钉钉周报采集完成", body: "本次共采集 \(count) 条消息，可打开工作台生成周报。")
persist()
} catch {
lastError = error.localizedDescription
statusText = "采集失败：\(error.localizedDescription)"
schedule.notifyCompletion(title: "钉钉周报采集失败", body: error.localizedDescription)
}
isOCRunning = false
schedule.stopCaffeinate()
}
}

func stopExtraction() {
crawler.cancel()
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
let text = try await ai.generateWeeklyReport(
messages: evaluated, settings: settings, style: reportStyle, dateRange: rangeText
)
latestReport = text
if settings.enableAutoArchive && !text.hasPrefix("所选时间范围内") {
latestArchivedFileURL = try ArchiveService.saveWeeklyReport(
report: text, messages: messages, settings: settings, window: window
)
reloadArchives()
}
statusText = "周报已生成"
persist()
} catch {
lastError = error.localizedDescription
statusText = "生成失败：\(error.localizedDescription)"
}
isGenerating = false
}

func generateRetrospective(scope: RetrospectiveScope) async {
guard !isGenerating else { return }
isGenerating = true
lastError = nil
statusText = "正在生成\(scope.rawValue)…"
do {
retrospectiveText = try await ai.generateRetrospective(
weekFiles: archivedWeeks, scope: scope, settings: settings
)
statusText = "\(scope.rawValue)已生成"
} catch {
lastError = error.localizedDescription
statusText = "复盘失败：\(error.localizedDescription)"
}
isGenerating = false
}

func reloadArchives() { archivedWeeks = ArchiveService.loadArchivedWeeks(settings: settings) }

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
