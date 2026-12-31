import DingWeeklyCore
import Foundation

/// 采集时间窗口：start 含，end 不含
struct DateBoundary: Sendable, Equatable {
let start: Date
let end: Date
func contains(_ date: Date) -> Bool { date >= start && date < end }
func isAfterEnd(_ date: Date) -> Bool { date >= end }
func isBeforeStart(_ date: Date) -> Bool { date < start }
}

enum DateDividerParser {
static func calendar() -> Calendar {
var cal = Calendar.current
cal.firstWeekday = 2 // 周一为一周起点
return cal
}

static func dayStart(_ date: Date) -> Date { calendar().startOfDay(for: date) }

static func dayEndExclusive(_ date: Date) -> Date {
calendar().date(byAdding: .day, value: 1, to: dayStart(date)) ?? date
}

/// 根据 AppSettings.captureMode 计算本次采集的有效时间边界
static func effectiveWindow(settings: AppSettings) -> DateBoundary {
switch settings.captureMode {
case .customRange:
let lo = min(settings.captureStartDate, settings.captureEndDate)
let hi = max(settings.captureStartDate, settings.captureEndDate)
return DateBoundary(start: dayStart(lo), end: dayEndExclusive(hi))
case .lastNDays:
let n = max(1, settings.ocrLookbackDays)
let start = calendar().date(byAdding: .day, value: -(n - 1), to: Date()) ?? Date()
return DateBoundary(start: dayStart(start), end: dayEndExclusive(Date()))
}
}

/// 解析「HH:mm」形式的时间；返回小时与分钟
static func parseTimeOnly(_ text: String) -> (hour: Int, minute: Int)? {
let pattern = #"(?:^|\s|^\()(\d{1,2}):(\d{2})(?:\s|:|\)|$)"#
guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
let ns = text as NSString
let range = NSRange(location: 0, length: ns.length)
guard let match = regex.firstMatch(in: text, options: [], range: range),
match.numberOfRanges >= 3 else { return nil }
let h = Int(ns.substring(with: match.range(at: 1))) ?? -1
let m = Int(ns.substring(with: match.range(at: 2))) ?? -1
guard (0..<24).contains(h), (0..<60).contains(m) else { return nil }
return (h, m)
}

/// 尝试把一行 OCR 文本解析为钉钉的日期/时间分隔条
static func parseDivider(_ text: String, reference: Date = Date()) -> Date? {
let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
guard !trimmed.isEmpty else { return nil }
let cal = calendar()
let time = parseTimeOnly(trimmed)
var yyyy: Int?
var month: Int?
var day: Int?
var relativeDays: Int?

let ns = trimmed as NSString
let fullDateRegex = try? NSRegularExpression(pattern: #"(\d{4})\s*[年/\-\.]\s*(\d{1,2})\s*[月/\-\.]\s*(\d{1,2})"#)
if let m = fullDateRegex?.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: ns.length)),
m.numberOfRanges >= 4 {
yyyy = Int(ns.substring(with: m.range(at: 1)))
month = Int(ns.substring(with: m.range(at: 2)))
day = Int(ns.substring(with: m.range(at: 3)))
} else {
let shortDateRegex = try? NSRegularExpression(pattern: #"(\d{1,2})\s*月\s*(\d{1,2})\s*日?"#)
if let m = shortDateRegex?.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: ns.length)),
m.numberOfRanges >= 3 {
month = Int(ns.substring(with: m.range(at: 1)))
day = Int(ns.substring(with: m.range(at: 2)))
} else if trimmed.contains("今天") {
relativeDays = 0
} else if trimmed.contains("昨天") {
relativeDays = -1
} else if trimmed.contains("前天") {
relativeDays = -2
} else if let weekday = parseWeekday(trimmed) {
// 只写「星期三」时，取 reference 所在周（周一为起点）的对应日
let currentWeekday = cal.component(.weekday, from: reference)
let monday = cal.date(byAdding: .day, value: -(currentWeekday - 2), to: dayStart(reference)) ?? reference
let offset = weekday - 2
relativeDays = nil
let candidate = cal.date(byAdding: .day, value: offset, to: monday) ?? reference
let finalDate = applyTime(to: candidate, time: time, calendar: cal)
return finalDate
}
}

var baseDate: Date?
if let y = yyyy, let mo = month, let d = day {
var comps = DateComponents()
comps.year = y
comps.month = mo
comps.day = d
baseDate = cal.date(from: comps)
} else if let mo = month, let d = day {
let y = cal.component(.year, from: reference)
var comps = DateComponents()
comps.year = y
comps.month = mo
comps.day = d
baseDate = cal.date(from: comps)
} else if let delta = relativeDays {
baseDate = cal.date(byAdding: .day, value: delta, to: dayStart(reference))
}
guard let base = baseDate else { return nil }
return applyTime(to: base, time: time, calendar: cal)
}

/// 判断一行是否「看起来像日期分隔条」（短、居中、无对话动词）
static func looksLikeDivider(_ text: String) -> Bool {
let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
guard t.count <= 34 else { return false }
if parseDivider(t) != nil { return true }
return false
}

static func formatMessageTime(_ date: Date) -> String {
let cal = calendar()
let comps = cal.dateComponents([.hour, .minute], from: date)
return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
}

static func formatDisplayDate(_ date: Date) -> String {
let f = DateFormatter()
f.dateFormat = "yyyy-MM-dd HH:mm"
f.locale = Locale(identifier: "zh_CN")
return f.string(from: date)
}

private static func parseWeekday(_ text: String) -> Int? {
let map: [String: Int] = ["星期一": 2, "周二": 3, "星期二": 3, "周三": 4, "星期三": 4,
"周四": 5, "星期四": 5, "周五": 6, "星期五": 6, "周六": 7, "星期六": 7,
"周日": 1, "星期日": 1, "星期天": 1]
for (key, value) in map where text.contains(key) { return value }
return nil
}

private static func applyTime(to date: Date, time: (hour: Int, minute: Int)?, calendar cal: Calendar) -> Date {
guard let t = time else { return dayStart(date) }
return cal.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: date) ?? dayStart(date)
}
}
