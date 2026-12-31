import DingWeeklyCore
import Foundation
import CoreGraphics

/// Vision OCR 返回的单个文字块
struct OCRBlock: Sendable, Equatable {
let text: String
let rect: CGRect
let confidence: Float
}

/// 单帧识别结果，同时用于诊断模式展示
struct OCRFrameResult: Sendable {
var items: [ParsedChatItem] = []
var dividerLines: [String] = []
var lineRects: [CGRect] = []
var detectedGroupTitle: String? = nil
var hitLowerBoundary: Bool = false
var skippedUpperBoundary: Int = 0
var latestMessageDate: Date? = nil
}

enum DingTalkTextParser {

/// 把 OCR 文字块按纵坐标聚类成行，再还原为「发言人 / 时间 / 内容」
static func parseFrame(
_ blocks: [OCRBlock],
window: DateBoundary,
settings: AppSettings,
referenceDate: Date = Date(),
knownSenders extraKnownSenders: Set<String> = []
) -> OCRFrameResult {
var result = OCRFrameResult()
let lines = clusterLines(blocks)
result.lineRects = lines.map(\.rect)

var currentBaseDate: Date = DateDividerParser.dayStart(referenceDate)
var currentSender: String = ""
var currentItem: ParsedChatItem? = nil
var currentDate: Date? = nil
var knownSenders = extraKnownSenders
for name in MessageEvaluator.splitList(settings.myNames) + MessageEvaluator.splitList(settings.vipContacts) {
knownSenders.insert(name)
}

for (index, line) in lines.enumerated() {
let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
guard !text.isEmpty else { continue }

// 1. 群标题识别（顶部第一行，含「(人数)」或明显群名特征）
if index == 0 && settings.autoDetectGroupTitle, let title = detectGroupTitle(text) {
result.detectedGroupTitle = title
continue
}

// 2. 日期 / 时间分隔条
if DateDividerParser.looksLikeDivider(text), let dividerDate = DateDividerParser.parseDivider(text, reference: currentBaseDate) {
result.dividerLines.append(text)
currentBaseDate = dividerDate
if window.isBeforeStart(dividerDate) {
result.hitLowerBoundary = true
break
}
continue
}

// 3. 消息起始行：形如「张三 14:20 内容」或「14:20 张三：内容」
if let parsed = parseMessageLine(text, baseDate: currentBaseDate, knownSenders: knownSenders) {
let fullDate = parsed.date ?? currentBaseDate
if window.isAfterEnd(fullDate) {
result.skippedUpperBoundary += 1
continue
}
if window.isBeforeStart(fullDate) {
result.hitLowerBoundary = true
break
}
let sender = parsed.sender.isEmpty ? currentSender : parsed.sender
if !sender.isEmpty {
currentSender = sender
knownSenders.insert(sender)
}
let item = ParsedChatItem(
sender: sender,
msgTime: DateDividerParser.formatDisplayDate(fullDate),
content: parsed.content
)
result.items.append(item)
currentItem = item
currentDate = fullDate
result.latestMessageDate = fullDate
} else if var tail = currentItem {
// 4. 多行气泡续行
let extra = text.trimmingCharacters(in: .whitespacesAndNewlines)
if !extra.isEmpty {
tail.content = tail.content + "\n" + extra
result.items[result.items.count - 1] = tail
currentItem = tail
}
_ = currentDate
}
}
return result
}

/// 解析从钉钉复制/粘贴出来的纯文本聊天记录（剪贴板通道备用）
static func parsePlainText(_ text: String, window: DateBoundary, settings: AppSettings) -> OCRFrameResult {
let rawLines = text.components(separatedBy: .newlines)
// 剪贴板文本可能出现「张三：内容」的裸冒号格式，先扫一遍候选发送者
var candidates = Set<String>()
let colonPattern = try? NSRegularExpression(pattern: #"^\s*([^\s:：]{1,24})\s*[：:]"#)
for line in rawLines {
let ns = line as NSString
if let m = colonPattern?.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length)),
m.numberOfRanges >= 2 {
candidates.insert(ns.substring(with: m.range(at: 1)))
}
}
let blocks = rawLines
.enumerated()
.map { index, line in
OCRBlock(text: line, rect: CGRect(x: 0, y: CGFloat(index * 20), width: 800, height: 18), confidence: 1)
}
return parseFrame(blocks, window: window, settings: settings, knownSenders: candidates)
}

/// 按 y 坐标把 OCR 块聚合成文本行
static func clusterLines(_ blocks: [OCRBlock], tolerance: CGFloat = 9) -> [(text: String, rect: CGRect)] {
let sorted = blocks
.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
.sorted { $0.rect.midY < $1.rect.midY }

var clusters: [[OCRBlock]] = []
for block in sorted {
if let last = clusters.last, let lastY = last.first?.rect.midY,
abs(block.rect.midY - lastY) <= tolerance {
clusters[clusters.count - 1].append(block)
} else {
clusters.append([block])
}
}
return clusters.map { group in
let ordered = group.sorted { $0.rect.minX < $1.rect.minX }
let joined = ordered.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
.joined(separator: " ")
let minX = ordered.map(\.rect.minX).min() ?? 0
let maxX = ordered.map(\.rect.maxX).max() ?? 0
let minY = ordered.map(\.rect.minY).min() ?? 0
let maxY = ordered.map(\.rect.maxY).max() ?? 0
return (joined, CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
}
}

/// 解析一行消息，提取时间、发言人和正文
/// - Parameter knownSenders: 已确认的发言人（我的姓名、重点联系人、上文出现过的发送者）；
///   无时间的「某人：内容」格式仅当发送者在集合中才采纳，避免把正文里的冒号误切成新消息
static func parseMessageLine(
_ line: String,
baseDate: Date,
knownSenders: Set<String> = []
) -> (sender: String, content: String, date: Date?)? {
let ns = line as NSString
let range = NSRange(location: 0, length: ns.length)

// 格式 A：「张三 14:20 内容」
let patternA = #"^\s*([^\s:：\d]{1,24})\s+(\d{1,2}:\d{2})\s*[：:]?\s*(.*)$"#
if let regex = try? NSRegularExpression(pattern: patternA),
let m = regex.firstMatch(in: line, options: [], range: range), m.numberOfRanges >= 4 {
let sender = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
let hm = ns.substring(with: m.range(at: 2))
let content = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
let date = dateFromHM(hm, baseDate: baseDate)
return (sender, content, date)
}

// 格式 B：「14:20 张三：内容」或「14:20 内容」
let patternB = #"^\s*(\d{1,2}:\d{2})\s*(?:([^\s:：]{1,24})\s*[：:]\s*)?(.*)$"#
if let regex = try? NSRegularExpression(pattern: patternB),
let m = regex.firstMatch(in: line, options: [], range: range), m.numberOfRanges >= 4 {
let hm = ns.substring(with: m.range(at: 1))
let sender = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
let content = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
let date = dateFromHM(hm, baseDate: baseDate)
return (sender, content, date)
}

// 格式 C：「张三：内容」（无时间，继承当前日期；仅当发言人为已知人员时启用）
let patternC = #"^\s*([^\s:：]{1,24})\s*[：:]\s*(.+)$"#
if let regex = try? NSRegularExpression(pattern: patternC),
let m = regex.firstMatch(in: line, options: [], range: range), m.numberOfRanges >= 3 {
let sender = ns.substring(with: m.range(at: 1))
if knownSenders.contains(sender) {
return (sender, ns.substring(with: m.range(at: 2)), nil)
}
}
return nil
}

static func detectGroupTitle(_ text: String) -> String? {
let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
guard t.count >= 2, t.count <= 60 else { return nil }
let pattern = #"(.+?)\s*[\(（]\s*\d+\s*[\)）]"#
if let regex = try? NSRegularExpression(pattern: pattern),
let m = regex.firstMatch(in: t, options: [], range: NSRange(location: 0, length: (t as NSString).length)),
m.numberOfRanges >= 2 {
return (t as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
}
return nil
}

private static func dateFromHM(_ hm: String, baseDate: Date) -> Date? {
let parts = hm.split(separator: ":").compactMap { Int($0) }
guard parts.count == 2 else { return nil }
return DateDividerParser.calendar().date(
bySettingHour: parts[0], minute: parts[1], second: 0, of: baseDate
)
}
}
