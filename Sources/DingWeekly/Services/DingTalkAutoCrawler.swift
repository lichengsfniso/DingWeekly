import DingWeeklyCore
import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import ScreenCaptureKit

struct CrawlerLayout: Sendable {
let windowFrame: CGRect
let sessionRect: CGRect
let headerRect: CGRect
let chatPaneRect: CGRect
}

struct CrawlerProgress: Sendable {
let sessionIndex: Int
let sessionTotal: Int
let groupName: String
let page: Int
let messageCount: Int
let stoppedReason: String?
}

/// M3：全自动寻窗、最近会话巡检、平滑滚屏与逐屏文本采集
/// 采集策略：优先通过辅助功能树（AX）直接读取消息文本（毫秒级、零错字、无需截图与 OCR）；
/// AX 读不到时自动回退 ScreenCaptureKit + Apple Vision 离线 OCR。
/// 线程约定：全部状态（cancelled / 回调 / 窗口遍历）收口到主 actor，避免跨线程访问 AX/SCWindow。
@MainActor
final class DingTalkAutoCrawler {
static let shared = DingTalkAutoCrawler()

private var cancelled = false
var onProgress: (@MainActor (CrawlerProgress) -> Void)?
var onMessages: (@MainActor ([ChatMessage], String) -> Void)?

func cancel() { cancelled = true }

/// 主入口：巡检最近会话，按指定起止日期采集
func runFullAutoExtraction(settings: AppSettings, window: DateBoundary) async throws -> Int {
cancelled = false
VisionOCRService.shared.resetDeduplication()
guard VisionOCRService.shared.accessibilityTrusted else {
throw NSError(domain: "DingWeekly", code: 403, userInfo: [
NSLocalizedDescriptionKey: "请先授予「辅助功能」权限，用于自动切换会话与滚动。"
])
}
guard let app = await findOrLaunchDingTalk() else {
throw NSError(domain: "DingWeekly", code: 404, userInfo: [
NSLocalizedDescriptionKey: "未找到钉钉客户端，请确认已安装 DingTalk.app。"
])
}
app.activate(options: [.activateIgnoringOtherApps])
try await Task.sleep(nanoseconds: 600_000_000)

let layout = self.layout(for: app, settings: settings)
let scheduledList = MessageEvaluator.splitList(settings.scheduledGroups)
let singleCurrent = scheduledList.isEmpty && !settings.autoScanAllRecentChats
let sessions = await detectRecentSessions(app: app, layout: layout, settings: settings)

let targets: [String]
if !scheduledList.isEmpty {
targets = scheduledList
} else if settings.autoScanAllRecentChats {
targets = Array(sessions.prefix(max(1, settings.maxSessionsPerScan)))
} else {
targets = [sessions.first ?? "当前会话"]
}
guard !targets.isEmpty else {
throw NSError(domain: "DingWeekly", code: 405, userInfo: [
NSLocalizedDescriptionKey: "未识别到可巡检的会话，请在设置中填写「定时巡检指定群」，或先用「单帧诊断」校准。"
])
}

var total = 0
for (idx, group) in targets.enumerated() {
if cancelled { break }
if MessageEvaluator.isIgnoredSession(group, settings: settings) { continue }
if !singleCurrent {
await selectSession(named: group, app: app, layout: layout)
try await Task.sleep(nanoseconds: 450_000_000)
}
let count = await captureCurrentSession(
group: group,
settings: settings,
window: window,
sessionIndex: idx,
sessionTotal: targets.count,
app: app
)
total += count
}
self.onProgress?(CrawlerProgress(
sessionIndex: targets.count, sessionTotal: targets.count,
groupName: "", page: 0, messageCount: total,
stoppedReason: self.cancelled ? "已手动中止" : nil
))
return total
}

/// 采集当前打开的会话（也用于单群采集）
func captureCurrentSession(
group: String,
settings: AppSettings,
window: DateBoundary,
sessionIndex: Int = 0,
sessionTotal: Int = 1,
app: NSRunningApplication? = nil
) async -> Int {
guard let scWindow = await findDingTalkSCWindow() else { return 0 }
VisionOCRService.shared.resetDeduplication()
let maxPages = max(1, settings.defaultMaxPages)
var collected = 0
var seenHashes = Set<String>()
var unchangedPages = 0
let startMouse = CGEvent(source: nil)?.location

let windowFrame = scWindow.frame
let ratio = CGFloat(min(0.45, max(0.12, settings.chatPaneWidthRatio)))
let header = CGFloat(max(28, min(160, settings.chatPaneHeaderHeight)))
// 相对窗口左上角的逻辑点裁切区：剔除左侧会话栏与顶部栏，避免把列表文字识别成聊天内容
let ocrCrop = CGRect(
x: windowFrame.width * ratio,
y: header,
width: max(80, windowFrame.width * (1 - ratio)),
height: max(80, windowFrame.height - header)
)
let currentApp = app ?? NSWorkspace.shared.runningApplications.first {
($0.bundleIdentifier?.lowercased() ?? "").contains("dingtalk")
}
// 用与 ScreenCaptureKit 同一个窗口 frame 计算 AX 消息区，保证 AX 快通道与 OCR 裁切区对齐
let currentLayout = currentApp.map { self.layout(for: $0, settings: settings, preferredWindowFrame: windowFrame) }

for page in 1...maxPages {
if cancelled { break }
// 鼠标急停保护：用户移动鼠标超过 120px 即中止，避免抢光标（取不到事件源时不误判）
if let startMouse, let nowMouse = CGEvent(source: nil)?.location,
hypot(nowMouse.x - startMouse.x, nowMouse.y - startMouse.y) > 120 {
self.onProgress?(CrawlerProgress(
sessionIndex: sessionIndex, sessionTotal: sessionTotal, groupName: group,
page: page, messageCount: collected, stoppedReason: "检测到鼠标操作，已自动让出控制权"
))
break
}
do {
// 1) 快通道：AX 文本树直读（毫秒级、零错字）
var blocks: [OCRBlock]
var cropRect: CGRect? = ocrCrop
var imageScale: CGFloat = 1
if let currentApp, let currentLayout,
let axBlocks = readMessageBlocksViaAX(app: currentApp, layout: currentLayout), !axBlocks.isEmpty {
blocks = axBlocks
cropRect = nil
} else {
// 2) 回退通道：整窗截图 + 离线 OCR
let image = try await VisionOCRService.shared.captureWindow(scWindow)
imageScale = windowFrame.width > 0 ? CGFloat(image.width) / windowFrame.width : 1
blocks = try await VisionOCRService.shared.recognize(image: image)
}
let result = VisionOCRService.shared.parseFrame(
blocks, window: window, settings: settings, groupHint: group,
cropInWindow: cropRect, imageScale: imageScale
)
let batchId = UUID().uuidString
let messages = result.items.map { item in
ChatMessage(
batchId: batchId, sourceGroup: group, sender: item.sender,
msgTime: item.msgTime, content: item.content,
contentHash: MessageEvaluator.contentHash(
sender: item.sender, msgTime: item.msgTime, content: item.content
)
)
}
if !messages.isEmpty {
let newCount = messages.reduce(0) { $0 + (seenHashes.insert($1.contentHash).inserted ? 1 : 0) }
if newCount > 0 {
collected += messages.count
unchangedPages = 0
self.onMessages?(messages, group)
} else {
// 本屏解析出的消息全部是本会话已见过的（滚轮没生效/到顶回弹），累计熔断计数
unchangedPages += 1
}
}
self.onProgress?(CrawlerProgress(
sessionIndex: sessionIndex, sessionTotal: sessionTotal, groupName: group,
page: page, messageCount: collected, stoppedReason: nil
))
if result.hitLowerBoundary || result.items.isEmpty { break }
if unchangedPages >= 3 {
self.onProgress?(CrawlerProgress(
sessionIndex: sessionIndex, sessionTotal: sessionTotal, groupName: group,
page: page, messageCount: collected, stoppedReason: "连续 \(unchangedPages) 屏无新增内容，已提前结束"
))
break
}
scrollDingTalkChat(direction: settings.defaultDirection, in: windowFrame)
try await Task.sleep(nanoseconds: 300_000_000)
} catch {
self.onProgress?(CrawlerProgress(
sessionIndex: sessionIndex, sessionTotal: sessionTotal, groupName: group,
page: page, messageCount: collected, stoppedReason: error.localizedDescription
))
break
}
}
return collected
}

// MARK: - 寻窗与布局

func findOrLaunchDingTalk() async -> NSRunningApplication? {
let apps = NSWorkspace.shared.runningApplications
if let running = apps.first(where: { ($0.bundleIdentifier?.lowercased() ?? "").contains("dingtalk") }) {
return running
}
let candidates = [
"/Applications/DingTalk.app",
"/Applications/钉钉.app",
"/System/Applications/DingTalk.app"
]
for path in candidates where FileManager.default.fileExists(atPath: path) {
_ = NSWorkspace.shared.open(URL(fileURLWithPath: path))
for _ in 0..<30 {
try? await Task.sleep(nanoseconds: 500_000_000)
if let launched = NSWorkspace.shared.runningApplications
.first(where: { ($0.bundleIdentifier?.lowercased() ?? "").contains("dingtalk") }) {
return launched
}
}
}
return nil
}

func findDingTalkSCWindow() async -> SCWindow? {
guard let content = try? await SCShareableContent.excludingDesktopWindows(
false, onScreenWindowsOnly: true
) else { return nil }
return content.windows.first { window in
let id = window.owningApplication?.bundleIdentifier.lowercased() ?? ""
return id.contains("dingtalk")
&& window.frame.width > 600 && window.frame.height > 400
}
}

/// 根据钉钉窗口推算会话栏 / 标题栏 / 消息区。
/// 坐标系统一为「全局左上角原点」，与 AX / CGEvent / SCWindow.frame 保持一致，避免点击 y 轴翻转。
/// - Parameter preferredWindowFrame: 传入时优先使用（例如 captureCurrentSession 里已拿到的 SCWindow.frame），
///   使 AX 通道的消息区与 OCR 裁切区基于同一窗口，不再各用各的窗口坐标。
func layout(for app: NSRunningApplication, settings: AppSettings, preferredWindowFrame: CGRect? = nil) -> CrawlerLayout {
let frame: CGRect
if let preferredWindowFrame, preferredWindowFrame.width > 100, preferredWindowFrame.height > 100 {
frame = preferredWindowFrame
} else if let resolved = mainAXWindowFrame(for: app) {
frame = resolved
} else if let screen = NSScreen.main {
frame = CGRect(x: 0, y: 0, width: screen.frame.width, height: screen.frame.height)
} else {
frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
}
let ratio = CGFloat(min(0.45, max(0.12, settings.chatPaneWidthRatio)))
let header = CGFloat(max(28, min(160, settings.chatPaneHeaderHeight)))
let sessionWidth = max(220, frame.width * ratio)
let sessionRect = CGRect(x: frame.minX, y: frame.minY, width: sessionWidth, height: frame.height)
let headerRect = CGRect(x: frame.minX + sessionWidth, y: frame.minY, width: frame.width - sessionWidth, height: header)
let chatPaneRect = CGRect(
x: frame.minX + sessionWidth, y: frame.minY + header,
width: frame.width - sessionWidth, height: frame.height - header
)
return CrawlerLayout(windowFrame: frame, sessionRect: sessionRect, headerRect: headerRect, chatPaneRect: chatPaneRect)
}

/// 取面积最大的 AX 窗口 frame（避开隐藏辅助窗/小浮窗），坐标系为全局左上原点
private func mainAXWindowFrame(for app: NSRunningApplication) -> CGRect? {
let axApp = AXUIElementCreateApplication(app.processIdentifier)
var windowsValue: CFTypeRef?
guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsValue) == .success,
let axWindows = windowsValue as? [AXUIElement] else { return nil }
let frames = axWindows.compactMap { element -> CGRect? in
guard let pos = axAttributePoint(element, kAXPositionAttribute),
let size = axAttributeSize(element, kAXSizeAttribute),
size.width > 100, size.height > 100 else { return nil }
return CGRect(x: pos.x, y: pos.y, width: size.width, height: size.height)
}
return frames.max { $0.width * $0.height < $1.width * $1.height }
}

/// 巡检左侧会话栏内的会话标题（按 y 坐标排序，只取落在会话栏区域内的文本节点）
func detectRecentSessions(app: NSRunningApplication, layout: CrawlerLayout, settings: AppSettings) async -> [String] {
let axApp = AXUIElementCreateApplication(app.processIdentifier)
var found: [(name: String, y: CGFloat)] = []
collectSessionNames(from: axApp, within: layout.sessionRect, depth: 0, maxDepth: 12, into: &found)
let cleaned = found
.sorted { $0.y < $1.y }
.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
.filter { !$0.isEmpty && $0.count <= 40 && !MessageEvaluator.isIgnoredSession($0, settings: settings) }
var unique: [String] = []
for name in cleaned where !unique.contains(name) { unique.append(name) }
return unique
}

private func collectSessionNames(
from element: AXUIElement,
within rect: CGRect,
depth: Int,
maxDepth: Int,
into result: inout [(name: String, y: CGFloat)]
) {
guard depth < maxDepth, result.count < 80 else { return }
var roleValue: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
let role = roleValue as? String, role == "AXStaticText" || role == "AXTextField" {
var title: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &title) == .success,
let text = title as? String, !text.isEmpty,
let frame = axFrame(of: element),
rect.intersects(frame) || rect.contains(CGPoint(x: frame.midX, y: frame.midY)) {
result.append((text, frame.minY))
}
}
var children: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
let list = children as? [AXUIElement] {
for child in list {
collectSessionNames(from: child, within: rect, depth: depth + 1, maxDepth: maxDepth, into: &result)
}
}
}

// MARK: - AX 文本通道（快通道）

/// 通过辅助功能树直接读取消息区文字，返回 nil 表示钉钉未暴露可读文本节点（需回退 OCR）
func readMessageBlocksViaAX(app: NSRunningApplication, layout: CrawlerLayout) -> [OCRBlock]? {
let axApp = AXUIElementCreateApplication(app.processIdentifier)
var nodes: [OCRBlock] = []
collectMessageBlocks(from: axApp, within: layout.chatPaneRect, depth: 0, maxDepth: 12, into: &nodes)
guard nodes.count >= 3 else { return nil }
return nodes
}

/// 供「单帧诊断」判断本机钉钉是否支持 AX 文本通道
func probeAXMessageNodes(settings: AppSettings) -> Int {
guard let app = NSWorkspace.shared.runningApplications
.first(where: { ($0.bundleIdentifier?.lowercased() ?? "").contains("dingtalk") }) else { return 0 }
let layout = self.layout(for: app, settings: settings)
return readMessageBlocksViaAX(app: app, layout: layout)?.count ?? 0
}

private func collectMessageBlocks(
from element: AXUIElement,
within rect: CGRect,
depth: Int,
maxDepth: Int,
into result: inout [OCRBlock]
) {
guard depth < maxDepth, result.count < 400 else { return }
var roleValue: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
let role = roleValue as? String, role == "AXStaticText" {
var valueRef: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
let text = valueRef as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
let frame = axFrame(of: element),
rect.contains(CGPoint(x: frame.midX, y: frame.midY)) {
let normalized = text.replacingOccurrences(of: "\n", with: " ")
result.append(OCRBlock(text: normalized, rect: frame, confidence: 1))
}
}
var children: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
let list = children as? [AXUIElement] {
for child in list {
collectMessageBlocks(from: child, within: rect, depth: depth + 1, maxDepth: maxDepth, into: &result)
}
}
}

// MARK: - 交互模拟

private func selectSession(named name: String, app: NSRunningApplication, layout: CrawlerLayout) async {
let axApp = AXUIElementCreateApplication(app.processIdentifier)
if let element = findStaticText(named: name, in: axApp, within: layout.sessionRect, depth: 0, maxDepth: 12) {
let pressed = AXUIElementPerformAction(element, kAXPressAction as CFString)
if pressed == .success { return }
if let frame = axFrame(of: element) {
postClick(at: CGPoint(x: frame.midX, y: frame.midY))
return
}
}
// 兜底：点击会话栏上部（需配合坐标校准）
let point = CGPoint(x: layout.sessionRect.midX, y: layout.sessionRect.minY + 140)
postClick(at: point)
}

private func findStaticText(
named name: String,
in element: AXUIElement,
within rect: CGRect,
depth: Int,
maxDepth: Int
) -> AXUIElement? {
guard depth < maxDepth else { return nil }
var roleValue: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
let role = roleValue as? String, role == "AXStaticText" {
var title: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &title) == .success,
let text = title as? String, text.trimmingCharacters(in: .whitespacesAndNewlines) == name {
if let frame = axFrame(of: element), rect.intersects(frame) {
return element
}
}
}
var children: CFTypeRef?
if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
let list = children as? [AXUIElement] {
for child in list {
if let hit = findStaticText(named: name, in: child, within: rect, depth: depth + 1, maxDepth: maxDepth) { return hit }
}
}
return nil
}

private func scrollDingTalkChat(direction: OCRDirection, in frame: CGRect) {
let center = CGPoint(x: frame.minX + frame.width * 0.7, y: frame.minY + frame.height * 0.55)
let delta: Int32 = direction == .up ? 6 : -6 // 向上翻历史 / 向下回最新
guard let event = CGEvent(mouseEventSource: nil, mouseType: .scrollWheel, mouseCursorPosition: center, mouseButton: .left) else { return }
event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(delta))
event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(delta))
event.post(tap: .cghidEventTap)
}

private func postClick(at point: CGPoint) {
let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
down?.post(tap: .cghidEventTap)
up?.post(tap: .cghidEventTap)
}

private func axFrame(of element: AXUIElement) -> CGRect? {
guard let point = axAttributePoint(element, kAXPositionAttribute),
let size = axAttributeSize(element, kAXSizeAttribute),
size.width > 0, size.height > 0 else { return nil }
return CGRect(origin: point, size: size)
}

private func axAttributePoint(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
var value: CFTypeRef?
guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
let raw = value, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
let axValue = unsafeBitCast(raw, to: AXValue.self)
var point = CGPoint.zero
guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
return point
}

private func axAttributeSize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
var value: CFTypeRef?
guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
let raw = value, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
let axValue = unsafeBitCast(raw, to: AXValue.self)
var size = CGSize.zero
guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
return size
}
}
