import DingWeeklyCore
import Foundation
import Security

enum KeychainError: LocalizedError {
case saveFailed(OSStatus)
case loadFailed(OSStatus)
case deleteFailed(OSStatus)
var errorDescription: String? {
switch self {
case .saveFailed(let s): return "Keychain 保存失败: \(s)"
case .loadFailed(let s): return "Keychain 读取失败: \(s)"
case .deleteFailed(let s): return "Keychain 删除失败: \(s)"
}
}
}

enum CloudAIServiceError: LocalizedError {
case missingAPIKey
case emptyEndpoint
case requestFailed(String)
case emptyContent
var errorDescription: String? {
switch self {
case .missingAPIKey: return "尚未填写 API Key，请在「设置 → 云端 AI」中填入并保存。"
case .emptyEndpoint: return "自定义接口地址不能为空。"
case .requestFailed(let msg): return "云端 AI 请求失败：\(msg)"
case .emptyContent: return "云端 AI 返回了空内容。"
}
}
}

/// M6：云端 AI 总结引擎 + Keychain 凭据管理 + 上传前脱敏
final class CloudAIService {
static let shared = CloudAIService()
private let keychainService = "com.dingweekly.apikey"
private let keychainAccount = "default"

// MARK: - Keychain

func saveAPIKey(_ key: String) throws {
let data = Data(key.utf8)
let query: [String: Any] = [
kSecClass as String: kSecClassGenericPassword,
kSecAttrService as String: keychainService,
kSecAttrAccount as String: keychainAccount,
]
SecItemDelete(query as CFDictionary)
var add = query
add[kSecValueData as String] = data
add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
let status = SecItemAdd(add as CFDictionary, nil)
guard status == errSecSuccess else { throw KeychainError.saveFailed(status) }
}

func loadAPIKey() -> String? {
let query: [String: Any] = [
kSecClass as String: kSecClassGenericPassword,
kSecAttrService as String: keychainService,
kSecAttrAccount as String: keychainAccount,
kSecReturnData as String: true,
kSecMatchLimit as String: kSecMatchLimitOne,
]
var item: CFTypeRef?
let status = SecItemCopyMatching(query as CFDictionary, &item)
guard status == errSecSuccess, let data = item as? Data else { return nil }
return String(data: data, encoding: .utf8)
}

func deleteAPIKey() {
let query: [String: Any] = [
kSecClass as String: kSecClassGenericPassword,
kSecAttrService as String: keychainService,
kSecAttrAccount as String: keychainAccount,
]
_ = SecItemDelete(query as CFDictionary)
}

// MARK: - 脱敏

/// 统一走 DingWeeklyCore.TextDesensitizer，App 与 mcp-server 规则一致
func desensitize(_ text: String, settings: AppSettings) -> String {
TextDesensitizer.desensitize(text, settings: settings)
}

/// 控制发送给模型的聊天记录体积：超长时优先保留得分高的消息，再恢复原始时间顺序
private func buildTranscript(lines: [String], scores: [Int]) -> String {
let maxChars = 18000
let total = lines.reduce(0) { $0 + $1.count + 1 }
guard total > maxChars, lines.count == scores.count else {
return lines.joined(separator: "\n")
}
let ranked = scores.enumerated().sorted { lhs, rhs in
if lhs.element != rhs.element { return lhs.element > rhs.element }
return lhs.offset < rhs.offset
}
var kept = Set<Int>()
var used = 0
for (idx, _) in ranked {
let cost = lines[idx].count + 1
if used + cost > maxChars { continue }
kept.insert(idx)
used += cost
}
// 全是超长消息时至少保留得分最高的一条（截断后放行），避免整份素材被丢弃
if kept.isEmpty, let top = ranked.first?.offset {
kept.insert(top)
}
let body = lines.enumerated()
.filter { kept.contains($0.offset) }
.sorted { $0.offset < $1.offset }
.map { item -> String in
if item.element.count > maxChars { return String(item.element.prefix(maxChars)) + "…" }
return item.element
}
.joined(separator: "\n")
return body + "\n\n（注：本期聊天素材较多，已按相关性优先保留 \(kept.count)/\(lines.count) 条，其余省略。）"
}

// MARK: - 周报与复盘

func generateWeeklyReport(
messages: [EvaluatedMessage],
settings: AppSettings,
style: ReportStyle,
dateRange: String,
onDelta: (@MainActor (String) -> Void)? = nil
) async throws -> String {
let relevant = messages.filter(\.isRelevant)
guard !relevant.isEmpty else { return "所选时间范围内没有可生成周报的相关消息。" }
let myNameList = MessageEvaluator.splitList(settings.myNames)
let myNames = myNameList.joined(separator: "、")
let lines = relevant.map { item in
let m = item.message
let owner = (!myNameList.isEmpty && myNameList.contains(where: { m.sender.contains($0) })) ? "【我】" : ""
return "[\(m.sourceGroup)] \(owner)\(m.sender) \(m.msgTime)：\(m.content)"
}
// 防止素材过多超出模型上下文：优先保留高分消息，再按原始时间顺序输出
let rawTranscript = buildTranscript(lines: lines, scores: relevant.map(\.score))
let payload = desensitize(rawTranscript, settings: settings)
let system = """
你是一名严谨的中文周报撰写助手。请仅根据提供的钉钉聊天记录片段撰写周报，不要编造未出现的事实。
\(style.promptGuidance)
要求：
1. 以「我」的视角归因：只把明确由「【我】」发出、认领或负责的事项写成个人完成/推进项；他人事项仅在协同或依赖时提及。
2. 同一件事跨多条消息要合并，写出「动作 + 结果/当前状态」，不要复制聊天原文或记流水账。
3. 信息不足时不要硬凑，可写「未见明确记录」。
4. 输出纯 Markdown，包含：本周完成、推进中、下周计划、风险与阻塞四个板块。
"""
let user = "时间范围：\(dateRange)\n我的姓名：\(myNames.isEmpty ? "未设置" : myNames)\n\n聊天记录：\n\(payload)"
return try await chat(system: system, user: user, settings: settings, onDelta: onDelta)
}

func generateRetrospective(
weekFiles: [ArchivedWeekFile],
scope: RetrospectiveScope,
settings: AppSettings,
onDelta: (@MainActor (String) -> Void)? = nil
) async throws -> String {
guard !weekFiles.isEmpty else { return "没有找到可复盘的归档周报。" }
let body = weekFiles.map { file in
"### \(file.dateRange)（\(file.weekKey)）\n\(file.reportBodyOnly)"
}.joined(separator: "\n\n")
let payload = desensitize(body, settings: settings)
let system = """
你是一名资深的中文工作总结与复盘撰写助手。请基于以下多周周报正文，按项目主线合并归纳，禁止按周记流水账，禁止编造事实。
\(scope.promptTemplate)
输出纯 Markdown。
"""
return try await chat(system: system, user: payload, settings: settings, onDelta: onDelta)
}

// MARK: - OpenAI 兼容协议

private struct ChatRequest: Encodable {
let model: String
let messages: [ChatMessagePayload]
let temperature: Double
struct ChatMessagePayload: Encodable {
let role: String
let content: String
}
}

private struct ChatResponse: Decodable {
let choices: [Choice]
struct Choice: Decodable { let message: ResponseMessage }
struct ResponseMessage: Decodable { let content: String? }
}

private struct APIErrorResponse: Decodable {
let error: ErrorBody?
struct ErrorBody: Decodable { let message: String? }
}

/// 把用户填的 Base URL 归一化为 chat/completions 端点（兼容只填到 /v1 的习惯）
private func resolveChatEndpoint(_ raw: String) -> URL? {
let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
guard !trimmed.isEmpty else { return nil }
if trimmed.hasSuffix("/chat/completions") { return URL(string: trimmed) }
return URL(string: trimmed + "/chat/completions")
}

private func chat(system: String, user: String, settings: AppSettings, onDelta: (@MainActor (String) -> Void)? = nil) async throws -> String {
if let onDelta {
return try await chatStreaming(system: system, user: user, settings: settings, onDelta: onDelta)
}
guard let apiKey = loadAPIKey(), !apiKey.isEmpty else { throw CloudAIServiceError.missingAPIKey }
let endpoint = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
guard !endpoint.isEmpty else { throw CloudAIServiceError.emptyEndpoint }
guard let url = resolveChatEndpoint(endpoint) else { throw CloudAIServiceError.requestFailed("接口地址格式不正确") }
let body = ChatRequest(
model: settings.apiModel,
messages: [
.init(role: "system", content: system),
.init(role: "user", content: user),
],
temperature: 0.3
)
let encoded = try JSONEncoder().encode(body)
let retryableStatus: Set<Int> = [429, 500, 502, 503, 504]
var lastTransient: Error?

for attempt in 0...2 {
try Task.checkCancellation()
var request = URLRequest(url: url)
request.httpMethod = "POST"
request.setValue("application/json", forHTTPHeaderField: "Content-Type")
request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
request.timeoutInterval = 120
request.httpBody = encoded
do {
let (data, response) = try await URLSession.shared.data(for: request)
if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
let detail = (try? JSONDecoder().decode(APIErrorResponse.self, from: data))?.error?.message
?? String(data: data, encoding: .utf8)?.prefix(300).description ?? "HTTP \(http.statusCode)"
let error = CloudAIServiceError.requestFailed("HTTP \(http.statusCode)：\(detail)")
if retryableStatus.contains(http.statusCode), attempt < 2 {
lastTransient = error
try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
continue
}
throw error
}
let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
guard let content = decoded.choices.first?.message.content, !content.isEmpty else {
throw CloudAIServiceError.emptyContent
}
return content.trimmingCharacters(in: .whitespacesAndNewlines)
} catch let e as URLError where attempt < 2 && [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(e.code) {
lastTransient = e
try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
} catch is CancellationError {
throw CancellationError()
}
}
if let lastTransient { throw CloudAIServiceError.requestFailed("重试 3 次仍失败：\(lastTransient.localizedDescription)") }
throw CloudAIServiceError.requestFailed("请求失败")
}

// MARK: - SSE 流式输出

private struct StreamRequest: Encodable {
let model: String
let messages: [ChatRequest.ChatMessagePayload]
let temperature: Double
let stream: Bool
}

private struct StreamDelta: Decodable { let content: String? }
private struct StreamFullMessage: Decodable { let content: String? }
private struct StreamChoice: Decodable {
let delta: StreamDelta?
let message: StreamFullMessage?
}
private struct StreamErrorBody: Decodable { let message: String? }
private struct StreamChunk: Decodable {
let choices: [StreamChoice]?
let error: StreamErrorBody?
}

/// 流式对话：逐段回调增量文本；网关忽略 stream 参数（返回普通 JSON）时自动一次性解析
private func chatStreaming(
system: String,
user: String,
settings: AppSettings,
onDelta: @escaping @MainActor (String) -> Void
) async throws -> String {
guard let apiKey = loadAPIKey(), !apiKey.isEmpty else { throw CloudAIServiceError.missingAPIKey }
let endpoint = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
guard !endpoint.isEmpty else { throw CloudAIServiceError.emptyEndpoint }
guard let url = resolveChatEndpoint(endpoint) else { throw CloudAIServiceError.requestFailed("接口地址格式不正确") }
let body = StreamRequest(
model: settings.apiModel,
messages: [
.init(role: "system", content: system),
.init(role: "user", content: user),
],
temperature: 0.3,
stream: true
)
let encoded = try JSONEncoder().encode(body)
let retryableStatus: Set<Int> = [429, 500, 502, 503, 504]
var lastTransient: Error?
var accumulated = ""

for attempt in 0...2 {
try Task.checkCancellation()
var request = URLRequest(url: url)
request.httpMethod = "POST"
request.setValue("application/json", forHTTPHeaderField: "Content-Type")
request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
request.timeoutInterval = 180
request.httpBody = encoded
do {
let (bytes, response) = try await URLSession.shared.bytes(for: request)
guard let http = response as? HTTPURLResponse else {
throw CloudAIServiceError.requestFailed("响应格式异常")
}
if !(200..<300).contains(http.statusCode) {
var data = Data()
for try await byte in bytes {
data.append(byte)
if data.count > 64 * 1024 { break }
}
let detail = (try? JSONDecoder().decode(APIErrorResponse.self, from: data))?.error?.message
?? String(data: data, encoding: .utf8)?.prefix(300).description
?? "HTTP \(http.statusCode)"
let error = CloudAIServiceError.requestFailed("HTTP \(http.statusCode)：\(detail)")
if retryableStatus.contains(http.statusCode), attempt < 2 {
lastTransient = error
try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
continue
}
throw error
}
let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
if !contentType.contains("text/event-stream") {
// 该网关不支持流式：按普通 JSON 一次解析，并通过 onDelta 一次性补发
var data = Data()
for try await byte in bytes { data.append(byte) }
let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
guard let content = decoded.choices.first?.message.content, !content.isEmpty else {
throw CloudAIServiceError.emptyContent
}
let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
await onDelta(trimmed)
return trimmed
}
accumulated = ""
var streamErrorMessage: String?
for try await line in bytes.lines {
try Task.checkCancellation()
guard line.hasPrefix("data:") else { continue }
let payload = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
if payload.isEmpty { continue }
if payload == "[DONE]" { break }
guard let chunkData = payload.data(using: .utf8),
let chunk = try? JSONDecoder().decode(StreamChunk.self, from: chunkData) else { continue }
if let message = chunk.error?.message {
streamErrorMessage = message
break
}
let piece = chunk.choices?.first?.delta?.content
?? chunk.choices?.first?.message?.content
?? ""
if !piece.isEmpty {
accumulated += piece
await onDelta(piece)
}
}
if let streamErrorMessage { throw CloudAIServiceError.requestFailed(streamErrorMessage) }
let text = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
guard !text.isEmpty else { throw CloudAIServiceError.emptyContent }
return text
} catch is CancellationError {
throw CancellationError()
} catch let error as CloudAIServiceError {
throw error
} catch let e as URLError where !accumulated.isEmpty {
// 已经向界面输出过增量内容：中断时不再重试，避免把已生成的部分重复拼一遍
throw CloudAIServiceError.requestFailed("流式输出中断：\(e.localizedDescription)（已保留前文）")
} catch let e as URLError where attempt < 2 && [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(e.code) {
lastTransient = e
try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
}
}
if let lastTransient { throw CloudAIServiceError.requestFailed("重试 3 次仍失败：\(lastTransient.localizedDescription)") }
throw CloudAIServiceError.requestFailed("请求失败")
}
}
