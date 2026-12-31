import Foundation
import CryptoKit

/// 消息相关性打分、上下文扩展与去重（App 与 mcp-server 共用的唯一实现）
public enum MessageEvaluator {

    public static func contentHash(sender: String, msgTime: String, content: String) -> String {
        let normalized = [sender, msgTime, content]
            .map { $0.components(separatedBy: .whitespacesAndNewlines).joined() }
            .joined(separator: "|")
        let digest = SHA256.hash(data: Data(normalized.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(16))
    }

    public static func splitList(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",，\n;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func isIgnoredSession(_ name: String, settings: AppSettings) -> Bool {
        let lower = name.lowercased()
        return splitList(settings.ignoredSessionNames).contains { lower.contains($0.lowercased()) }
    }

    /// 对全量消息打分并扩展上下文，返回带相关性标记的结果
    public static func evaluate(_ messages: [ChatMessage], settings: AppSettings, excludedGroups: [String]) -> [EvaluatedMessage] {
        let keywords = splitList(settings.keywords)
        let ignoreWords = splitList(settings.ignoreWords)
        let vips = splitList(settings.vipContacts)
        let myNames = splitList(settings.myNames)
        let excluded = Set(excludedGroups)

        let scored: [EvaluatedMessage] = messages.map { msg in
            if let override = msg.manualOverride {
                return EvaluatedMessage(message: msg, isRelevant: override, score: override ? 100 : -100, reasons: ["人工标记"])
            }
            if excluded.contains(msg.sourceGroup) {
                return EvaluatedMessage(message: msg, isRelevant: false, score: -100, reasons: ["群已排除"])
            }
            var score = 0
            var reasons: [String] = []
            if !myNames.isEmpty && myNames.contains(where: { msg.sender.contains($0) }) {
                score += 40
                reasons.append("本人发言")
            }
            if !vips.isEmpty && vips.contains(where: { msg.sender.contains($0) }) {
                score += 20
                reasons.append("重点联系人")
            }
            if let hit = keywords.first(where: { msg.content.contains($0) }) {
                score += 25
                reasons.append("关键词：\(hit)")
            }
            if let hit = ignoreWords.first(where: { msg.content.contains($0) }) {
                score -= 45
                reasons.append("忽略词：\(hit)")
            }
            if msg.content.count < 3 {
                score -= 10
                reasons.append("内容过短")
            }
            if settings.onlyCaptureMyOwnLines && !myNames.contains(where: { msg.sender.contains($0) }) {
                score -= 100
                reasons.append("仅保留本人发言")
            }
            return EvaluatedMessage(message: msg, isRelevant: score >= 20, score: score, reasons: reasons)
        }

        // 上下文扩展：把命中消息前后 N 条也标记为相关
        var flags = scored.map(\.isRelevant)
        if settings.ctxBefore > 0 || settings.ctxAfter > 0 {
            for (idx, item) in scored.enumerated() where item.isRelevant {
                let from = max(0, idx - settings.ctxBefore)
                let to = min(scored.count - 1, idx + settings.ctxAfter)
                for j in from...to {
                    // 人工排除或整群排除的消息不允许被上下文扩展重新拉回
                    if scored[j].message.manualOverride == false { continue }
                    if excluded.contains(scored[j].message.sourceGroup) { continue }
                    flags[j] = true
                }
            }
        }
        return zip(scored, flags).map { item, keep in
            EvaluatedMessage(message: item.message, isRelevant: keep, score: item.score, reasons: item.reasons)
        }
    }

    public static func groupSummaries(_ evaluated: [EvaluatedMessage], excludedGroups: [String]) -> [GroupSummary] {
        let grouped = Dictionary(grouping: evaluated) { $0.message.sourceGroup }
        let excluded = Set(excludedGroups)
        return grouped.keys.sorted().map { name in
            let items = grouped[name] ?? []
            return GroupSummary(
                name: name,
                totalCount: items.count,
                relevantCount: items.filter(\.isRelevant).count,
                isExcluded: excluded.contains(name)
            )
        }
    }
}
