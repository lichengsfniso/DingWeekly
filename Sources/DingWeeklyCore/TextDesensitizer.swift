import Foundation

/// 上传 / 归档前的文本脱敏（手机号、邮箱、自定义敏感词），App 与 mcp-server 共用
public enum TextDesensitizer {

    public static func desensitize(_ text: String, settings: AppSettings) -> String {
        guard settings.enableDesensitize else { return text }
        var output = text
        output = replaceMatches(in: output, pattern: #"(?<!\d)1[3-9]\d{9}(?!\d)"#, with: "[手机号]")
        output = replaceMatches(in: output, pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, with: "[邮箱]")
        let words = MessageEvaluator.splitList(settings.sensitiveWords)
        for word in words where !word.isEmpty {
            output = output.replacingOccurrences(of: word, with: "[已脱敏]")
        }
        return output
    }

    private static func replaceMatches(in text: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        return regex.stringByReplacingMatches(
            in: text, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: replacement
        )
    }
}
