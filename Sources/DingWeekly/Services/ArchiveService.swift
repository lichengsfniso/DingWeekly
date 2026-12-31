import DingWeeklyCore
import Foundation

/// M7 & M8：本地 Markdown 归档、周文件解析与历史复盘扫描
enum ArchiveService {

static func archiveRoot(settings: AppSettings) -> URL {
let path = settings.archiveFolderPath.replacingOccurrences(of: "~", with: NSHomeDirectory())
return URL(fileURLWithPath: path)
}

static func isoWeek(for date: Date) -> (year: Int, week: Int) {
let cal = Calendar(identifier: .iso8601)
return (cal.component(.yearForWeekOfYear, from: date), cal.component(.weekOfYear, from: date))
}

static func weekKey(date: Date) -> String {
let (y, w) = isoWeek(for: date)
return String(format: "%04d-W%02d", y, w)
}

@discardableResult
static func saveWeeklyReport(
report: String,
messages: [ChatMessage],
settings: AppSettings,
window: DateBoundary
) throws -> URL {
let root = archiveRoot(settings: settings)
let (year, _) = isoWeek(for: window.start)
let key = weekKey(date: window.start)
let folder = settings.archiveGroupByYearFolder ? root.appendingPathComponent("\(year)") : root
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let fileURL = folder.appendingPathComponent("\(key).md")

let groups = Array(Set(messages.map(\.sourceGroup))).sorted()
let fmt = DateFormatter()
fmt.dateFormat = "yyyy-MM-dd"
let rangeText = "\(fmt.string(from: window.start)) ~ \(fmt.string(from: Calendar.current.date(byAdding: .day, value: -1, to: window.end) ?? window.start))"

var content = """
---
week: \(key)
date_range: \(rangeText)
generated_at: \(DateDividerParser.formatDisplayDate(Date()))
groups: [\(groups.map { "\"\($0)\"" }.joined(separator: ", "))]
---

# 周报 \(key)（\(rangeText)）

\(report)
"""
if settings.archiveIncludeRawMessages {
content += "\n\n---\n\n## 聊天附录\n"
for group in groups {
content += "\n### \(group)\n"
let items = messages.filter { $0.sourceGroup == group }
.sorted { $0.msgTime < $1.msgTime }
for item in items {
let line = "\(item.sender) \(item.msgTime)：\(item.content)"
content += "\n- \(settings.archiveApplyDesensitize ? CloudAIService.shared.desensitize(line, settings: settings) : line)"
}
}
}
try content.write(to: fileURL, atomically: true, encoding: .utf8)
return fileURL
}

/// 递归扫描归档目录，剥离 YAML 与聊天附录，仅保留周报正文
static func loadArchivedWeeks(settings: AppSettings) -> [ArchivedWeekFile] {
let root = archiveRoot(settings: settings)
guard let enumerator = FileManager.default.enumerator(
at: root, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
) else { return [] }
var results: [ArchivedWeekFile] = []
for case let url as URL in enumerator where url.pathExtension.lowercased() == "md" {
guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
let body = stripAppendix(stripFrontmatter(text))
let fullChars = text.count
let stem = url.deletingPathExtension().lastPathComponent
let (year, week) = parseWeekKey(stem)
let range = extractFrontmatterValue(text, key: "date_range") ?? stem
let groups = extractGroups(text)
results.append(ArchivedWeekFile(
fileURL: url,
weekKey: stem,
year: year,
week: week,
months: monthsInRange(range),
dateRange: range,
groups: groups,
reportBodyOnly: body,
fullFileChars: fullChars
))
}
return results.sorted { $0.weekKey < $1.weekKey }
}

static func stripFrontmatter(_ text: String) -> String {
let lines = text.components(separatedBy: .newlines)
guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return text }
if let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
}
return text
}

static func stripAppendix(_ text: String) -> String {
if let range = text.range(of: "## 聊天附录") {
return String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
}
return text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 在保留聊天附录的前提下回写周报正文
static func updateReportBody(fileURL: URL, newBody: String) throws {
let original = try String(contentsOf: fileURL, encoding: .utf8)
var header = ""
let lines = original.components(separatedBy: .newlines)
if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
header = lines[0...end].joined(separator: "\n") + "\n\n"
}
let appendix: String
if let range = original.range(of: "## 聊天附录") {
appendix = "\n\n---\n\n" + String(original[range.lowerBound...])
} else { appendix = "" }
let output = header + newBody.trimmingCharacters(in: .whitespacesAndNewlines) + appendix + "\n"
try output.write(to: fileURL, atomically: true, encoding: .utf8)
}

// MARK: - 内部解析

private static func extractFrontmatterValue(_ text: String, key: String) -> String? {
guard let line = text.components(separatedBy: .newlines).first(where: { $0.hasPrefix("\(key):") }) else { return nil }
return line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
}

private static func extractGroups(_ text: String) -> [String] {
guard let raw = extractFrontmatterValue(text, key: "groups") else { return [] }
let inside = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
return inside.components(separatedBy: ",")
.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
.filter { !$0.isEmpty }
}

private static func parseWeekKey(_ stem: String) -> (year: Int, week: Int) {
let parts = stem.split(separator: "-")
let y = parts.first.flatMap { Int($0) } ?? Calendar.current.component(.year, from: Date())
let w = parts.last.flatMap { Int($0.drop(while: { $0 == "W" })) } ?? 1
return (y, w)
}

private static func monthsInRange(_ range: String) -> Set<Int> {
let nums = range.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
let f = DateFormatter()
f.dateFormat = "yyyy-MM-dd"
let dates = range.components(separatedBy: "~").compactMap { part -> Date? in
f.date(from: part.trimmingCharacters(in: .whitespaces))
}
guard dates.count == 2 else { return Set(nums.compactMap { (1...12).contains($0) ? $0 : nil }) }
var months = Set<Int>()
var cursor = Calendar.current.startOfDay(for: dates[0])
let end = Calendar.current.startOfDay(for: dates[1])
while cursor <= end {
months.insert(Calendar.current.component(.month, from: cursor))
guard let next = Calendar.current.date(byAdding: .day, value: 1, to: cursor) else { break }
cursor = next
}
return months
}
}
