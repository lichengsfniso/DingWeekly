import Foundation

// MARK: - 归档模型

struct WeekDoc {
    let url: URL
    let weekKey: String
    let dateRange: String
    let generatedAt: String
    let groups: [String]
    let title: String
    let body: String
    let appendix: String
    let raw: String
}

// MARK: - 归档读取

func archiveRoot() -> URL {
    if let env = ProcessInfo.processInfo.environment["DINGWEEKLY_ARCHIVE_DIR"], !env.isEmpty {
        let p = (env as NSString).expandingTildeInPath
        return URL(fileURLWithPath: p, isDirectory: true)
    }
    return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/DingWeeklyArchive", isDirectory: true)
}

func stripFrontmatter(_ text: String) -> String {
    let lines = text.components(separatedBy: .newlines)
    guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return text }
    if let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return text
}

func frontmatterValue(_ text: String, key: String) -> String? {
    guard let line = text.components(separatedBy: .newlines).first(where: { $0.hasPrefix("\(key):") }) else { return nil }
    return String(line.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
}

func parseGroups(_ text: String) -> [String] {
    guard let raw = frontmatterValue(text, key: "groups") else { return [] }
    let inside = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    return inside.components(separatedBy: ",")
        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        .filter { !$0.isEmpty }
}

func splitAppendix(_ body: String) -> (body: String, appendix: String) {
    if let r = body.range(of: "## 聊天附录") {
        return (
            String(body[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines),
            String(body[r.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
    return (body.trimmingCharacters(in: .whitespacesAndNewlines), "")
}

func loadDocs() -> [WeekDoc] {
    let root = archiveRoot()
    guard let enumerator = FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
    ) else { return [] }

    var docs: [WeekDoc] = []
    for case let url as URL in enumerator where url.pathExtension.lowercased() == "md" {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let weekKey = url.deletingPathExtension().lastPathComponent
        let stripped = stripFrontmatter(text)
        let (body, appendix) = splitAppendix(stripped)
        let firstLine = body.components(separatedBy: .newlines).first(where: { $0.hasPrefix("# ") }).map { String($0.dropFirst(2)) } ?? weekKey
        docs.append(WeekDoc(
            url: url,
            weekKey: weekKey,
            dateRange: frontmatterValue(text, key: "date_range") ?? weekKey,
            generatedAt: frontmatterValue(text, key: "generated_at") ?? "",
            groups: parseGroups(text),
            title: firstLine,
            body: body,
            appendix: appendix,
            raw: text
        ))
    }
    return docs.sorted { $0.weekKey < $1.weekKey }
}

func normalizeWeekKey(_ raw: String) -> String {
    let up = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    if let w = up.firstIndex(of: "W") {
        let year = up[..<w].trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))
        let week = up[up.index(after: w)...].trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))
        if let y = Int(year), let n = Int(week) {
            return String(format: "%04d-W%02d", y, n)
        }
    }
    return up
}

func parseDate(_ s: String?) -> Date? {
    guard let s, !s.isEmpty else { return nil }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.date(from: s.trimmingCharacters(in: .whitespaces))
}

func weekBounds(_ doc: WeekDoc) -> (start: Date?, end: Date?) {
    let parts = doc.dateRange.components(separatedBy: "~")
    guard parts.count == 2 else { return (nil, nil) }
    return (parseDate(parts[0]), parseDate(parts[1]))
}

// MARK: - 工具参数

func intArg(_ args: [String: Any], _ key: String, default def: Int, min: Int, max: Int) -> Int {
    let v = (args[key] as? Int) ?? Int((args[key] as? Double) ?? Double(def))
    return Swift.max(min, Swift.min(max, v))
}

func boolArg(_ args: [String: Any], _ key: String, default def: Bool) -> Bool {
    (args[key] as? Bool) ?? def
}

func stringArrayArg(_ args: [String: Any], _ key: String) -> [String] {
    (args[key] as? [String]) ?? []
}

// MARK: - 工具实现

let isoFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

func toolListWeeks(_ args: [String: Any]) -> String {
    let docs = loadDocs()
    let limit = intArg(args, "limit", default: 52, min: 1, max: 500)
    let wantYear = args["year"] as? Int
    let filtered = docs.filter { doc in
        guard let wantYear else { return true }
        return doc.weekKey.hasPrefix(String(format: "%04d-", wantYear))
    }
    if filtered.isEmpty {
        return "归档目录 \(archiveRoot().path) 下没有匹配的周报文件。"
    }
    let picked = Array(filtered.suffix(limit))
    var lines = ["共 \(filtered.count) 篇归档（显示最近 \(picked.count) 篇）：", ""]
    for d in picked {
        let groups = d.groups.isEmpty ? "-" : d.groups.prefix(4).joined(separator: "、") + (d.groups.count > 4 ? " 等\(d.groups.count)个" : "")
        lines.append("- \(d.weekKey) | \(d.dateRange) | 正文 \(d.body.count) 字 | 群: \(groups)")
    }
    return lines.joined(separator: "\n")
}

func toolGetWeek(_ args: [String: Any]) -> (String, Bool) {
    let raw = (args["week_key"] as? String) ?? ""
    guard !raw.isEmpty else { return ("缺少参数 week_key（例如 2026-W52）", true) }
    let key = normalizeWeekKey(raw)
    let docs = loadDocs()
    guard let doc = docs.first(where: { $0.weekKey.uppercased() == key || $0.weekKey.uppercased() == raw.uppercased() }) else {
        let avail = docs.suffix(8).map(\.weekKey).joined(separator: "、")
        return ("未找到 \(key)。可用周次示例：\(avail.isEmpty ? "无" : avail)", true)
    }
    var out = "# \(doc.title)\n\n"
    out += "> week: \(doc.weekKey) | date_range: \(doc.dateRange) | 群: \(doc.groups.joined(separator: "、"))\n\n"
    out += doc.body
    if boolArg(args, "include_appendix", default: false), !doc.appendix.isEmpty {
        out += "\n\n---\n\n" + doc.appendix
    }
    return (out, false)
}

func snippet(_ line: String, query: String, maxLen: Int = 180) -> String {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.count <= maxLen { return trimmed }
    guard let r = trimmed.range(of: query, options: .caseInsensitive) else {
        return String(trimmed.prefix(maxLen)) + "…"
    }
    let pad = Swift.max(0, (maxLen - query.count) / 2)
    let lo = trimmed.index(r.lowerBound, offsetBy: -pad, limitedBy: trimmed.startIndex) ?? trimmed.startIndex
    let hi = trimmed.index(r.upperBound, offsetBy: pad, limitedBy: trimmed.endIndex) ?? trimmed.endIndex
    var out = String(trimmed[lo..<hi])
    if lo > trimmed.startIndex { out = "…" + out }
    if hi < trimmed.endIndex { out = out + "…" }
    return out
}

/// 把聊天附录按「### 群名」切成 (群名, 段落内容)
func appendixSections(_ appendix: String) -> [(String, String)] {
    var result: [(String, String)] = []
    var currentName: String? = nil
    var buf: [String] = []
    func flush() {
        if let name = currentName { result.append((name, buf.joined(separator: "\n"))) }
        buf = []
    }
    for line in appendix.components(separatedBy: .newlines) {
        if line.hasPrefix("### ") {
            flush()
            currentName = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        } else if currentName != nil {
            buf.append(line)
        }
    }
    flush()
    return result
}

func toolSearch(_ args: [String: Any]) -> (String, Bool) {
    let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard query.count >= 1 else { return ("缺少参数 query", true) }
    let scope = (args["scope"] as? String) ?? "all"
    let groupsFilter = Set(stringArrayArg(args, "groups").map { $0.lowercased() })
    let from = parseDate(args["from"] as? String)
    let to = parseDate(args["to"] as? String)
    let limit = intArg(args, "limit", default: 20, min: 1, max: 200)
    let context = intArg(args, "context", default: 0, min: 0, max: 3)

    var hits: [(doc: WeekDoc, section: String, lineNo: Int, text: String, ctx: [String])] = []
    for doc in loadDocs() {
        if from != nil || to != nil {
            // 区间相交：week.start <= to 且 week.end >= from
            let (s, e) = weekBounds(doc)
            if let e, let from, e < from { continue }
            if let s, let to, s > to { continue }
        }

        var sections: [(String, String)] = []
        // 指定了 groups 时，只搜附录里对应群的段落，避免把别的群的消息一起带出来
        if (scope == "all" || scope == "report"), groupsFilter.isEmpty {
            sections.append(("周报正文", doc.body))
        }
        if (scope == "all" || scope == "appendix"), !doc.appendix.isEmpty {
            if groupsFilter.isEmpty {
                sections.append(("聊天附录", doc.appendix))
            } else {
                for (groupName, content) in appendixSections(doc.appendix) {
                    let gl = groupName.lowercased()
                    if groupsFilter.contains(where: { gl.contains($0) || $0.contains(gl) }) {
                        sections.append(("附录·\(groupName)", content))
                    }
                }
            }
        }

        for (sectionName, content) in sections {
            let lines = content.components(separatedBy: .newlines)
            for (idx, line) in lines.enumerated() where line.range(of: query, options: .caseInsensitive) != nil {
                var ctxLines: [String] = []
                if context > 0 {
                    let lo = Swift.max(0, idx - context)
                    let hi = Swift.min(lines.count - 1, idx + context)
                    for j in lo...hi where j != idx {
                        let t = lines[j].trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { ctxLines.append((j < idx ? "↑ " : "↓ ") + snippet(t, query: query, maxLen: 140)) }
                    }
                }
                hits.append((doc, sectionName, idx + 1, snippet(line, query: query), ctxLines))
            }
        }
    }

    if hits.isEmpty {
        return ("未找到包含「\(query)」的记录（归档目录：\(archiveRoot().path)）。", false)
    }
    let shown = Array(hits.prefix(limit))
    var out = ["命中 \(hits.count) 处" + (hits.count > shown.count ? "（显示前 \(shown.count) 处）" : "") + "：", ""]
    for h in shown {
        out.append("- [\(h.doc.weekKey) | \(h.section) L\(h.lineNo)] \(h.text)")
        for c in h.ctx { out.append("    \(c)") }
    }
    return (out.joined(separator: "\n"), false)
}

func toolGetRange(_ args: [String: Any]) -> (String, Bool) {
    let from = parseDate(args["from"] as? String)
    let to = parseDate(args["to"] as? String)
    guard from != nil || to != nil else { return ("至少提供 from 或 to（格式 YYYY-MM-DD）", true) }
    let includeAppendix = boolArg(args, "include_appendix", default: false)
    let matched = loadDocs().filter { doc in
        let (s, e) = weekBounds(doc)
        if let from, let e, e < from { return false }
        if let to, let s, s > to { return false }
        return true
    }
    guard !matched.isEmpty else { return ("该时间范围内没有归档周报。", true) }
    let blocks = matched.map { doc -> String in
        var block = "### \(doc.dateRange)（\(doc.weekKey)）\n\(doc.body)"
        if includeAppendix, !doc.appendix.isEmpty { block += "\n\n" + doc.appendix }
        return block
    }
    let firstKey = matched.first?.weekKey ?? ""
    let lastKey = matched.last?.weekKey ?? ""
    return ("共 \(matched.count) 篇周报（\(firstKey) ~ \(lastKey)），可直接用于月度/季度复盘：\n\n" + blocks.joined(separator: "\n\n"), false)
}

// MARK: - DingWeekly 素材库（store.json）与 WorkBuddy 协作写回

let storeDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f
}()

func storePath() -> URL {
    if let env = ProcessInfo.processInfo.environment["DINGWEEKLY_STORE_PATH"], !env.isEmpty {
        return URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
    }
    return URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/DingWeekly/store.json")
}

struct StoreData {
    let settings: [String: Any]
    let messages: [[String: Any]]
    let excludedGroups: [String]
}

func loadStore() -> StoreData? {
    guard let data = try? Data(contentsOf: storePath()),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return StoreData(
        settings: (obj["settings"] as? [String: Any]) ?? [:],
        messages: (obj["messages"] as? [[String: Any]]) ?? [],
        excludedGroups: (obj["excludedGroups"] as? [String]) ?? []
    )
}

func settingString(_ s: [String: Any], _ key: String) -> String { (s[key] as? String) ?? "" }
func settingInt(_ s: [String: Any], _ key: String, default def: Int) -> Int {
    if let v = s[key] as? Int { return v }
    if let v = s[key] as? Double { return Int(v) }
    return def
}
func settingBool(_ s: [String: Any], _ key: String, default def: Bool) -> Bool { (s[key] as? Bool) ?? def }

func splitList(_ raw: String) -> [String] {
    raw.components(separatedBy: CharacterSet(charactersIn: ",，\n;；"))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

func manualOverrideValue(_ msg: [String: Any]) -> Bool? {
    if let v = msg["manualOverride"] as? Bool { return v }
    if let n = msg["manualOverride"] as? NSNumber { return n.boolValue }
    return nil
}

func desensitize(_ text: String, settings: [String: Any]) -> String {
    guard settingBool(settings, "enableDesensitize", default: false) else { return text }
    var out = text
    for (pattern, replacement) in [
        (#"(?<!\d)1[3-9]\d{9}(?!\d)"#, "[手机号]"),
        (#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "[邮箱]"),
    ] {
        if let re = try? NSRegularExpression(pattern: pattern) {
            out = re.stringByReplacingMatches(in: out, options: [], range: NSRange(location: 0, length: (out as NSString).length), withTemplate: replacement)
        }
    }
    for w in splitList(settingString(settings, "sensitiveWords")) where !w.isEmpty {
        out = out.replacingOccurrences(of: w, with: "[已脱敏]")
    }
    return out
}

/// 与 App 内 MessageEvaluator.evaluate 相同的打分与上下文扩展规则
func evaluatePending(_ store: StoreData) -> [(msg: [String: Any], relevant: Bool, score: Int)] {
    let s = store.settings
    let keywords = splitList(settingString(s, "keywords"))
    let ignoreWords = splitList(settingString(s, "ignoreWords"))
    let vips = splitList(settingString(s, "vipContacts"))
    let myNames = splitList(settingString(s, "myNames"))
    let onlyMine = settingBool(s, "onlyCaptureMyOwnLines", default: false)
    let excluded = Set(store.excludedGroups)

    var rows: [(msg: [String: Any], relevant: Bool, score: Int)] = store.messages.map { msg in
        if let over = manualOverrideValue(msg) { return (msg, over, over ? 100 : -100) }
        let group = (msg["sourceGroup"] as? String) ?? ""
        if excluded.contains(group) { return (msg, false, -100) }
        let sender = (msg["sender"] as? String) ?? ""
        let content = (msg["content"] as? String) ?? ""
        var score = 0
        if !myNames.isEmpty, myNames.contains(where: { sender.contains($0) }) { score += 40 }
        if !vips.isEmpty, vips.contains(where: { sender.contains($0) }) { score += 20 }
        if keywords.contains(where: { content.contains($0) }) { score += 25 }
        if ignoreWords.contains(where: { content.contains($0) }) { score -= 45 }
        if content.count < 3 { score -= 10 }
        if onlyMine, !myNames.contains(where: { sender.contains($0) }) { score -= 100 }
        return (msg, score >= 20, score)
    }

    let before = settingInt(s, "ctxBefore", default: 2)
    let after = settingInt(s, "ctxAfter", default: 3)
    if before > 0 || after > 0 {
        var flags = rows.map(\.relevant)
        for (idx, row) in rows.enumerated() where row.relevant {
            let lo = Swift.max(0, idx - before)
            let hi = Swift.min(rows.count - 1, idx + after)
            for j in lo...hi {
                if manualOverrideValue(rows[j].msg) == false { continue }
                let g = (rows[j].msg["sourceGroup"] as? String) ?? ""
                if excluded.contains(g) { continue }
                flags[j] = true
            }
        }
        for i in rows.indices { rows[i].relevant = flags[i] }
    }
    return rows
}

func toolListPending(_ args: [String: Any]) -> (String, Bool) {
    guard let store = loadStore() else {
        return ("未找到 DingWeekly 的素材库：\(storePath().path)。请先打开 DingWeekly 完成一次采集（剪贴板/自动巡检），再重试。", true)
    }
    if store.messages.isEmpty {
        return ("素材库是空的（\(storePath().path)）。请先在 DingWeekly 里采集消息。", false)
    }
    let relevantOnly = boolArg(args, "relevant_only", default: true)
    let limit = intArg(args, "limit", default: 200, min: 1, max: 1000)
    let groupFilter = ((args["group"] as? String) ?? "").lowercased()
    let from = (args["from"] as? String)?.trimmingCharacters(in: .whitespaces)
    let to = (args["to"] as? String)?.trimmingCharacters(in: .whitespaces)
    let myNames = splitList(settingString(store.settings, "myNames"))
    let doMask = settingBool(store.settings, "enableDesensitize", default: false)

    let evaluated = evaluatePending(store)
    var filtered = evaluated.filter { row in
        let msg = row.msg
        let group = (msg["sourceGroup"] as? String) ?? ""
        if !groupFilter.isEmpty, !group.lowercased().contains(groupFilter) { return false }
        let day = String(((msg["msgTime"] as? String) ?? "").prefix(10))
        if let from, !from.isEmpty, !day.isEmpty, day < from { return false }
        if let to, !to.isEmpty, !day.isEmpty, day > to { return false }
        if relevantOnly, !row.relevant { return false }
        return true
    }
    filtered.sort { ((($0.msg["msgTime"] as? String) ?? "")) < ((($1.msg["msgTime"] as? String) ?? "")) }

    let total = evaluated.count
    let hitCount = filtered.count
    var groupCounts: [String: Int] = [:]
    for row in filtered { groupCounts[((row.msg["sourceGroup"] as? String) ?? ""), default: 0] += 1 }
    let groupText = groupCounts.sorted { $0.key < $1.key }.map { "\($0.key)(\($0.value))" }.joined(separator: "、")

    let shown = Array(filtered.prefix(limit))
    var lines: [String] = []
    lines.append("素材库共 \(total) 条；按当前筛选条件命中 \(hitCount) 条" + (relevantOnly ? "（已应用本地相关性规则：本人/重点联系人/关键词/忽略词/上下文扩展）" : "（未过滤相关性）"))
    if !groupText.isEmpty { lines.append("涉及群：\(groupText)") }
    if hitCount > shown.count { lines.append("（仅列出前 \(shown.count) 条，可调大 limit 或用 from/to/group 收窄）") }
    lines.append("")
    for (i, row) in shown.enumerated() {
        let msg = row.msg
        let group = (msg["sourceGroup"] as? String) ?? ""
        let sender = (msg["sender"] as? String) ?? ""
        let time = (msg["msgTime"] as? String) ?? ""
        var content = (msg["content"] as? String) ?? ""
        if doMask { content = desensitize(content, settings: store.settings) }
        content = content.replacingOccurrences(of: "\n", with: " ⏎ ")
        let owner = (!myNames.isEmpty && myNames.contains(where: { sender.contains($0) })) ? "【我】" : ""
        let mark = relevantOnly ? "" : (row.relevant ? "✓ " : "· ")
        lines.append("\(i + 1). \(mark)[\(group)] \(owner)\(sender) \(time)：\(content)")
    }
    return (lines.joined(separator: "\n"), false)
}

func isoWeekRange(year: Int, week: Int) -> (start: Date, end: Date)? {
    var cal = Calendar(identifier: .iso8601)
    cal.timeZone = TimeZone.current
    var comps = DateComponents()
    comps.calendar = cal
    comps.timeZone = TimeZone.current
    comps.yearForWeekOfYear = year
    comps.weekOfYear = week
    comps.weekday = 2
    guard let start = cal.date(from: comps) else { return nil }
    guard let end = cal.date(byAdding: .day, value: 6, to: start) else { return nil }
    return (start, end)
}

func dayString(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
}

func toolSaveReport(_ args: [String: Any]) -> (String, Bool) {
    let rawKey = ((args["week_key"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let key = normalizeWeekKey(rawKey)
    let report = ((args["report"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !report.isEmpty else { return ("缺少参数 report（周报正文，Markdown）", true) }
    let parts = key.components(separatedBy: "-")
    guard parts.count == 2, parts[0].count == 4, Int(parts[0]) != nil,
          parts[1].hasPrefix("W"), let week = Int(parts[1].dropFirst()), (1...53).contains(week) else {
        return ("week_key 格式不正确：\(rawKey)（应为 2026-W52 这样的 ISO 周次）", true)
    }
    let year = parts[0]
    let root = archiveRoot()
    let fm = FileManager.default
    let nested = root.appendingPathComponent(year, isDirectory: true).appendingPathComponent("\(key).md")
    let flat = root.appendingPathComponent("\(key).md")
    let existing = [nested, flat].first { fm.fileExists(atPath: $0.path) }

    let optimistic = boolArg(args, "create_if_missing", default: true)

    if let fileURL = existing {
        guard let original = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return ("读取归档失败：\(fileURL.path)", true)
        }
        let lines = original.components(separatedBy: .newlines)
        var header = ""
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            header = lines[0...endIdx].joined(separator: "\n") + "\n\n"
        }
        var appendix = ""
        if let r = original.range(of: "## 聊天附录") {
            appendix = "\n\n---\n\n" + String(original[r.lowerBound...])
        }
        let backupURL = fileURL.deletingPathExtension().appendingPathExtension("md.bak")
        try? original.write(to: backupURL, atomically: true, encoding: .utf8)
        let output = header + report + appendix + "\n"
        do {
            try output.write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            return ("写入失败：\(error.localizedDescription)", true)
        }
        var msg = ["已更新归档：\(fileURL.path)", "正文 \(report.count) 字" + (appendix.isEmpty ? "（原文件无聊天附录）" : "，已保留原聊天附录"), "改写前已备份：\(backupURL.lastPathComponent)"]
        if let s = loadStore() {
            let weekMsgs = s.messages.filter { m in
                let t = (m["msgTime"] as? String) ?? ""
                guard t.count >= 10 else { return false }
                let day = String(t.prefix(10))
                if let (start, end) = isoWeekRange(year: Int(year) ?? 0, week: week) {
                    return day >= dayString(start) && day <= dayString(end)
                }
                return false
            }
            if !weekMsgs.isEmpty { msg.append("提示：素材库里该周还有 \(weekMsgs.count) 条消息，若新录入了聊天记录可重新调用 save_report。") }
        }
        return (msg.joined(separator: "\n"), false)
    }

    guard optimistic else { return ("归档不存在：\(nested.path)（create_if_missing=false）", true) }
    guard let range = isoWeekRange(year: Int(year) ?? 0, week: week) else {
        return ("无法计算周区间：\(key)", true)
    }
    let rangeText = "\(dayString(range.start)) ~ \(dayString(range.end))"
    var groups: [String] = []
    if let s = loadStore() {
        let set = Set(s.messages.compactMap { m -> String? in
            let t = (m["msgTime"] as? String) ?? ""
            guard t.count >= 10 else { return nil }
            let day = String(t.prefix(10))
            guard day >= dayString(range.start), day <= dayString(range.end) else { return nil }
            return m["sourceGroup"] as? String
        })
        groups = set.sorted()
    }
    let front = """
    ---
    week: \(key)
    date_range: \(rangeText)
    generated_at: \(storeDateFormatter.string(from: Date()))
    groups: [\(groups.map { "\"\($0)\"" }.joined(separator: ", "))]
    ---

    # 周报 \(key)（\(rangeText)）

    \(report)
    """
    do {
        try fm.createDirectory(at: root.appendingPathComponent(year, isDirectory: true), withIntermediateDirectories: true)
        try front.write(to: nested, atomically: true, encoding: .utf8)
    } catch {
        return ("创建归档失败：\(error.localizedDescription)", true)
    }
    return ("已新建归档：\(nested.path)\n正文 \(report.count) 字，群：\(groups.isEmpty ? "未从素材库匹配到该周消息" : groups.joined(separator: "、"))", false)
}

// MARK: - MCP 协议层

let tools: [[String: Any]] = [
    [
        "name": "list_weeks",
        "description": "列出本地归档的周报（周次、日期范围、涉及群、正文字数）。用于先摸清有哪些历史周报可查。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "year": ["type": "integer", "description": "可选，只列某一 ISO 年，例如 2026"],
                "limit": ["type": "integer", "description": "最多返回篇数，默认 52，最大 500"]
            ]
        ]
    ],
    [
        "name": "get_week",
        "description": "按周次读取某一篇完整周报正文。周次格式如 2026-W52。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "week_key": ["type": "string", "description": "周次，例如 2026-W52"],
                "include_appendix": ["type": "boolean", "description": "是否附带「聊天附录」原始消息，默认 false"]
            ],
            "required": ["week_key"]
        ]
    ],
    [
        "name": "search_archive",
        "description": "在所有归档周报的正文与聊天附录中做不区分大小写的全文检索，返回命中片段及上下文。适合回答“某个项目/某件事是哪周做的、进展如何”。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "query": ["type": "string", "description": "检索词，支持中文/英文子串"],
                "scope": ["type": "string", "enum": ["all", "report", "appendix"], "description": "检索范围：all（默认）/ report 仅周报正文 / appendix 仅聊天附录"],
                "groups": ["type": "array", "items": ["type": "string"], "description": "可选，限定群名（模糊包含匹配）"],
                "from": ["type": "string", "description": "可选，起始日期 YYYY-MM-DD（按周区间相交判断）"],
                "to": ["type": "string", "description": "可选，结束日期 YYYY-MM-DD"],
                "limit": ["type": "integer", "description": "最多返回命中数，默认 20，最大 200"],
                "context": ["type": "integer", "description": "每条命中附带前后行数，默认 0，最大 3"]
            ],
            "required": ["query"]
        ]
    ],
    [
        "name": "list_pending",
        "description": "读取 DingWeekly 素材库里已采集但尚未成文的聊天记录（来自剪贴板监听与自动巡检），应用与 App 相同的本地相关性规则（本人/重点联系人/关键词/忽略词/上下文），按时间排序输出。适合在没有第三方云端 API Key 时，由 AI 助手直接基于素材撰写周报。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "from": ["type": "string", "description": "可选，起始日期 YYYY-MM-DD（按消息日期比较）"],
                "to": ["type": "string", "description": "可选，结束日期 YYYY-MM-DD"],
                "group": ["type": "string", "description": "可选，群名包含匹配"],
                "relevant_only": ["type": "boolean", "description": "是否只返回判定为相关的消息，默认 true；false 时返回全部并标注 ✓/·"],
                "limit": ["type": "integer", "description": "最多返回条数，默认 200，最大 1000"]
            ]
        ]
    ],
    [
        "name": "save_report",
        "description": "把撰写好的周报正文写回归档文件（如 ~/Documents/DingWeeklyArchive/2026/2026-W52.md）：保留 YAML frontmatter 与原「聊天附录」，改写前自动备份 .md.bak；若该周归档尚不存在则新建（groups 从素材库该周消息推断）。仅接受 2026-W52 形式的周次，不会写到归档目录之外。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "week_key": ["type": "string", "description": "周次，例如 2026-W52"],
                "report": ["type": "string", "description": "周报正文（Markdown），会原样写入标题下方"],
                "create_if_missing": ["type": "boolean", "description": "归档不存在时是否新建，默认 true"]
            ],
            "required": ["week_key", "report"]
        ]
    ],
    [
        "name": "get_range",
        "description": "按日期范围取出多篇周报正文并拼接，用于月度/季度/阶段复盘等跨周汇总。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "from": ["type": "string", "description": "起始日期 YYYY-MM-DD"],
                "to": ["type": "string", "description": "结束日期 YYYY-MM-DD"],
                "include_appendix": ["type": "boolean", "description": "是否附带聊天附录，默认 false"]
            ]
        ]
    ]
]

func send(_ obj: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([0x0A]))
}

func sendError(id: Any, code: Int, message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}

func handleToolCall(id: Any, params: [String: Any]) {
    let name = (params["name"] as? String) ?? ""
    let args = (params["arguments"] as? [String: Any]) ?? [:]
    let text: String
    let isError: Bool
    switch name {
    case "list_weeks":
        text = toolListWeeks(args); isError = false
    case "get_week":
        (text, isError) = toolGetWeek(args)
    case "search_archive":
        (text, isError) = toolSearch(args)
    case "get_range":
        (text, isError) = toolGetRange(args)
    case "list_pending":
        (text, isError) = toolListPending(args)
    case "save_report":
        (text, isError) = toolSaveReport(args)
    default:
        sendError(id: id, code: -32602, message: "未知工具：\(name)")
        return
    }
    send([
        "jsonrpc": "2.0",
        "id": id,
        "result": [
            "content": [["type": "text", "text": text]],
            "isError": isError
        ]
    ])
}

func handle(_ msg: [String: Any]) {
    guard let method = msg["method"] as? String else {
        if let id = msg["id"] { sendError(id: id, code: -32600, message: "无效请求") }
        return
    }
    let hasID = msg["id"] != nil
    let id = msg["id"] ?? NSNull()
    let params = (msg["params"] as? [String: Any]) ?? [:]

    // 通知不需要回复
    if method.hasPrefix("notifications/") { return }

    switch method {
    case "initialize":
        let requested = (params["protocolVersion"] as? String) ?? "2024-11-05"
        let version = ["2025-06-18", "2025-03-26", "2024-11-05"].contains(requested) ? requested : "2024-11-05"
        send([
            "jsonrpc": "2.0",
            "id": id,
            "result": [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "dingweekly-mcp", "version": "0.1.0"],
                "instructions": "只读访问 DingWeekly 的本地周报归档（Markdown 文件），并可在用户明确要求时用 save_report 写回周报正文（自动备份、保留聊天附录）。list_pending 可读取 DingWeekly 素材库中已采集的聊天记录。不访问网络。"
            ]
        ])
    case "ping":
        if hasID { send(["jsonrpc": "2.0", "id": id, "result": [String: Any]()]) }
    case "tools/list":
        send(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
    case "tools/call":
        handleToolCall(id: id, params: params)
    default:
        if hasID { sendError(id: id, code: -32601, message: "未实现的方法：\(method)") }
    }
}

// MARK: - 入口

let argv = CommandLine.arguments
for (i, a) in argv.enumerated() {
    if a == "--archive", i + 1 < argv.count {
        setenv("DINGWEEKLY_ARCHIVE_DIR", argv[i + 1], 1)
    }
    if a == "--help" || a == "-h" {
        FileHandle.standardError.write(Data("""
        dingweekly-mcp \("0.1.0") — DingWeekly 周报归档的只读 MCP 服务（stdio）
        用法：dingweekly-mcp [--archive <归档目录>]
        环境变量：DINGWEEKLY_ARCHIVE_DIR  覆盖默认归档目录 ~/Documents/DingWeeklyArchive
        工具：list_weeks / get_week / search_archive / get_range / list_pending / save_report
        日志只写 stderr，stdout 仅输出 JSON-RPC。

        """.utf8))
        exit(0)
    }
}

while let line = readLine(strippingNewline: true) {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { continue }
    guard trimmed.utf8.count <= 4_000_000 else {
        sendError(id: NSNull(), code: -32600, message: "单条消息超过 4MB 上限，已拒绝")
        continue
    }
    guard let data = trimmed.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        sendError(id: NSNull(), code: -32700, message: "JSON 解析失败")
        continue
    }
    handle(obj)
}
