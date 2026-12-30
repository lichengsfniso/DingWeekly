import Foundation
import CoreGraphics
struct ParsedChatItem: Sendable, Equatable {
var sender: String
var msgTime: String
var content: String
}
struct ChatMessage: Identifiable, Codable, Equatable {
var id: UUID = UUID()
var batchId: String
var sourceGroup: String
var sender: String
var msgTime: String
var content: String
var contentHash: String
/// nil = 自动判定, true = 手动保留, false = 手动排除
var manualOverride: Bool? = nil
var createdAt: Date = Date()
}
struct EvaluatedMessage: Identifiable {
let message: ChatMessage
let isRelevant: Bool
let score: Int
let reasons: [String]
var id: UUID { message.id }
}
struct GroupSummary: Identifiable {
let name: String
let totalCount: Int
let relevantCount: Int
let isExcluded: Bool
var id: String { name }
}
enum OCRDirection: String, CaseIterable, Identifiable, Codable, Sendable {
case up = "向上翻历史记录"
case down = "向下翻最新记录"
var id: String { rawValue }
}
enum CaptureMode: String, CaseIterable, Identifiable, Codable, Sendable {
case customRange = "指定起止日期"
case lastNDays = "按最近 N 天"
var id: String { rawValue }
}
enum ReportStyle: String, CaseIterable, Identifiable, Codable, Sendable {
case project = "按项目/专题归类"
case manager = "向上汇报版"
case concise = "极简条列版"
var id: String { rawValue }
var promptGuidance: String {
switch self {
case .project:
return "风格要求：按项目/专题归类，每个项目下分「本周完成」「推进中」「阻塞与风险」三项。"
case .manager:
return "风格要求：适合向上汇报的结构化周报，突出业务产出、跨部门协同结果、关键节点与下周优先级。"
case .concise:
return "风格要求：极简高效条列版，每条用「动作 + 结果/进展」一句话说清，不写套话和修饰词。"
}
}
}
enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
case gemini = "Google Gemini"
case deepseek = "DeepSeek"
case qwen = "通义千问 (DashScope)"
case openai = "OpenAI"
case custom = "自定义兼容接口"
var id: String { rawValue }
var defaultBaseURL: String {
switch self {
case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
case .deepseek: return "https://api.deepseek.com/chat/completions"
case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
case .openai: return "https://api.openai.com/v1/chat/completions"
case .custom: return ""
}
}
var defaultModel: String {
switch self {
case .gemini: return "gemini-2.5-flash"
case .deepseek: return "deepseek-chat"
case .qwen: return "qwen-plus"
case .openai: return "gpt-4o-mini"
case .custom: return ""
}
}
}
struct AppSettings: Codable, Equatable {
// 身份与过滤规则
var myNames: String = ""
var vipContacts: String = ""
var keywords: String = "方案,排期,评审,上线,需求,定稿,确认,修改,进度,预算,文案,活动,项目,文档,PPT,会议,汇报,交付"
var ignoreWords: String = "打卡,早安,晚安,红包,拼车,奶茶,外卖,领快递,生日快乐,欢迎新同学,群机器人"
var sensitiveWords: String = ""
var ctxBefore: Int = 2
var ctxAfter: Int = 3
var enableDesensitize: Bool = false
// 剪贴板监听
var autoCaptureClipboard: Bool = true
var onlyWhenDingTalkFront: Bool = true
// 云端 AI
var provider: AIProvider = .gemini
var apiBaseURL: String = AIProvider.gemini.defaultBaseURL
var apiModel: String = AIProvider.gemini.defaultModel
// 区域 OCR 基础配置：按窗口比例裁切消息区（左侧会话栏 / 顶部标题栏）
var chatPaneWidthRatio: Double = 0.22
var chatPaneHeaderHeight: Double = 64
var defaultMaxPages: Int = 12
var defaultDirection: OCRDirection = .up
// 群名识别与日期截断
var autoDetectGroupTitle: Bool = true
var enableDateCutoff: Bool = true
var ocrLookbackDays: Int = 7
// 起止时间范围筛选（本轮新增）
var captureMode: CaptureMode = .customRange
var captureStartDate: Date = Date()
var captureEndDate: Date = Date()
// 全自动寻窗与最近会话巡检
var autoScanAllRecentChats: Bool = true
var maxSessionsPerScan: Int = 15
var preferOpenChatHistoryPanel: Bool = false
var onlyCaptureMyOwnLines: Bool = false
var ignoredSessionNames: String = "工作通知,考勤打卡,审批,钉钉助手,DING,服务窗,邮箱,文档助手,待办"
// 定时任务配置
var enableSchedule: Bool = false
var scheduleHour: Int = 18
var scheduleMinute: Int = 30
/// Calendar.weekday：1=周日, 2=周一 ... 6=周五, 7=周六（默认工作日）
var scheduleWeekdays: [Int] = [2, 3, 4, 5, 6]
/// 定时自动巡检的群名列表（逗号或换行分隔；留空且开启 autoScanAllRecentChats 时自动巡检最近会话）
var scheduledGroups: String = ""
/// 定时点锁屏时，下次解锁屏幕自动补采
var catchUpOnUnlock: Bool = true
/// 记录最近一次自动执行日期 (yyyy-MM-dd)，避免同一天重复触发
var lastScheduledRunDate: String = ""
// 本地 Markdown 自动归档
var enableAutoArchive: Bool = true
var archiveFolderPath: String = "~/Documents/DingWeeklyArchive"
var archiveGroupByYearFolder: Bool = true
var archiveIncludeRawMessages: Bool = true
var archiveApplyDesensitize: Bool = false
init() {}
init(from decoder: Decoder) throws {
let c = try decoder.container(keyedBy: CodingKeys.self)
let def = Self()
myNames = try c.decodeIfPresent(String.self, forKey: .myNames) ?? def.myNames
vipContacts = try c.decodeIfPresent(String.self, forKey: .vipContacts) ?? def.vipContacts
keywords = try c.decodeIfPresent(String.self, forKey: .keywords) ?? def.keywords
ignoreWords = try c.decodeIfPresent(String.self, forKey: .ignoreWords) ?? def.ignoreWords
sensitiveWords = try c.decodeIfPresent(String.self, forKey: .sensitiveWords) ?? def.sensitiveWords
ctxBefore = try c.decodeIfPresent(Int.self, forKey: .ctxBefore) ?? def.ctxBefore
ctxAfter = try c.decodeIfPresent(Int.self, forKey: .ctxAfter) ?? def.ctxAfter
enableDesensitize = try c.decodeIfPresent(Bool.self, forKey: .enableDesensitize) ?? def.enableDesensitize
autoCaptureClipboard = try c.decodeIfPresent(Bool.self, forKey: .autoCaptureClipboard) ?? def.autoCaptureClipboard
onlyWhenDingTalkFront = try c.decodeIfPresent(Bool.self, forKey: .onlyWhenDingTalkFront) ?? def.onlyWhenDingTalkFront
provider = try c.decodeIfPresent(AIProvider.self, forKey: .provider) ?? def.provider
apiBaseURL = try c.decodeIfPresent(String.self, forKey: .apiBaseURL) ?? def.apiBaseURL
apiModel = try c.decodeIfPresent(String.self, forKey: .apiModel) ?? def.apiModel
chatPaneWidthRatio = try c.decodeIfPresent(Double.self, forKey: .chatPaneWidthRatio) ?? def.chatPaneWidthRatio
chatPaneHeaderHeight = try c.decodeIfPresent(Double.self, forKey: .chatPaneHeaderHeight) ?? def.chatPaneHeaderHeight
defaultMaxPages = try c.decodeIfPresent(Int.self, forKey: .defaultMaxPages) ?? def.defaultMaxPages
defaultDirection = try c.decodeIfPresent(OCRDirection.self, forKey: .defaultDirection) ?? def.defaultDirection
autoDetectGroupTitle = try c.decodeIfPresent(Bool.self, forKey: .autoDetectGroupTitle) ?? def.autoDetectGroupTitle
enableDateCutoff = try c.decodeIfPresent(Bool.self, forKey: .enableDateCutoff) ?? def.enableDateCutoff
ocrLookbackDays = try c.decodeIfPresent(Int.self, forKey: .ocrLookbackDays) ?? def.ocrLookbackDays
captureMode = try c.decodeIfPresent(CaptureMode.self, forKey: .captureMode) ?? def.captureMode
captureStartDate = try c.decodeIfPresent(Date.self, forKey: .captureStartDate) ?? def.captureStartDate
captureEndDate = try c.decodeIfPresent(Date.self, forKey: .captureEndDate) ?? def.captureEndDate
autoScanAllRecentChats = try c.decodeIfPresent(Bool.self, forKey: .autoScanAllRecentChats) ?? def.autoScanAllRecentChats
maxSessionsPerScan = try c.decodeIfPresent(Int.self, forKey: .maxSessionsPerScan) ?? def.maxSessionsPerScan
preferOpenChatHistoryPanel = try c.decodeIfPresent(Bool.self, forKey: .preferOpenChatHistoryPanel) ?? def.preferOpenChatHistoryPanel
onlyCaptureMyOwnLines = try c.decodeIfPresent(Bool.self, forKey: .onlyCaptureMyOwnLines) ?? def.onlyCaptureMyOwnLines
ignoredSessionNames = try c.decodeIfPresent(String.self, forKey: .ignoredSessionNames) ?? def.ignoredSessionNames
enableSchedule = try c.decodeIfPresent(Bool.self, forKey: .enableSchedule) ?? def.enableSchedule
scheduleHour = try c.decodeIfPresent(Int.self, forKey: .scheduleHour) ?? def.scheduleHour
scheduleMinute = try c.decodeIfPresent(Int.self, forKey: .scheduleMinute) ?? def.scheduleMinute
scheduleWeekdays = try c.decodeIfPresent([Int].self, forKey: .scheduleWeekdays) ?? def.scheduleWeekdays
scheduledGroups = try c.decodeIfPresent(String.self, forKey: .scheduledGroups) ?? def.scheduledGroups
catchUpOnUnlock = try c.decodeIfPresent(Bool.self, forKey: .catchUpOnUnlock) ?? def.catchUpOnUnlock
lastScheduledRunDate = try c.decodeIfPresent(String.self, forKey: .lastScheduledRunDate) ?? def.lastScheduledRunDate
enableAutoArchive = try c.decodeIfPresent(Bool.self, forKey: .enableAutoArchive) ?? def.enableAutoArchive
archiveFolderPath = try c.decodeIfPresent(String.self, forKey: .archiveFolderPath) ?? def.archiveFolderPath
archiveGroupByYearFolder = try c.decodeIfPresent(Bool.self, forKey: .archiveGroupByYearFolder) ?? def.archiveGroupByYearFolder
archiveIncludeRawMessages = try c.decodeIfPresent(Bool.self, forKey: .archiveIncludeRawMessages) ?? def.archiveIncludeRawMessages
archiveApplyDesensitize = try c.decodeIfPresent(Bool.self, forKey: .archiveApplyDesensitize) ?? def.archiveApplyDesensitize
}
}
struct PersistedPayload: Codable {
var settings: AppSettings
var messages: [ChatMessage]
var latestReport: String
var excludedGroups: [String] = []
init(settings: AppSettings, messages: [ChatMessage], latestReport: String, excludedGroups: [String] = []) {
self.settings = settings
self.messages = messages
self.latestReport = latestReport
self.excludedGroups = excludedGroups
}
init(from decoder: Decoder) throws {
let c = try decoder.container(keyedBy: CodingKeys.self)
settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
latestReport = try c.decodeIfPresent(String.self, forKey: .latestReport) ?? ""
excludedGroups = try c.decodeIfPresent([String].self, forKey: .excludedGroups) ?? []
}
}
struct ArchivedWeekFile: Identifiable, Hashable {
let fileURL: URL
let weekKey: String          // 例如 "2026-W52"
let year: Int
let week: Int
let months: Set<Int>         // 包含该周起止日期跨过的月份（1~12）
let dateRange: String        // 例如 "2026-12-21 ~ 2026-12-27"
let groups: [String]
let reportBodyOnly: String   // 仅保留周报正文（已剥离聊天附录）
let fullFileChars: Int       // 原文件总字符数（用于展示省下的字数）
var id: URL { fileURL }
var bodyChars: Int { reportBodyOnly.count }
var savedChars: Int { max(0, fullFileChars - bodyChars) }
}
enum RetrospectiveScope: String, CaseIterable, Identifiable {
case monthly = "月度工作复盘"
case quarterly = "季度阶段复盘"
case stage = "多月阶段复盘"
case annual = "年终总结与述职"
var id: String { rawValue }
var promptTemplate: String {
switch self {
case .monthly:
return """
请生成结构清晰的《月度工作总结与复盘》，包含以下板块：
## 一、本月核心产出与项目进展（按项目/专题合并多周记录，写出完整闭环过程，不要按周记流水账）
## 二、跨部门协同与关键交付
## 三、遗留阻塞、风险与改进点
## 四、下月工作重点规划
"""
case .quarterly:
return """
请生成结构清晰的《季度工作复盘》，包含以下板块：
## 一、本季度重点战役与里程碑成果（按业务主线合并归纳）
## 二、方法论沉淀与流程提效
## 三、主要不足、卡点复盘与应对方案
## 四、下季度核心目标与优先级
"""
case .stage:
return """
请生成结构清晰的《阶段性工作复盘》，包含以下板块：
## 一、本阶段核心产出与项目主线（将跨多周、跨多月的同一项目合并成完整成果链条，避免流水账）
## 二、关键节点交付与跨部门协同亮点
## 三、经验沉淀、现存卡点与改进方向
## 四、下一阶段重点发力点
"""
case .annual:
return """
请生成一份客观、扎实、适合年终述职与绩效评估的《年度工作总结与复盘》，包含以下板块：
## 一、年度核心成果总览（按重点项目/业务线提炼全年主线与关键里程碑，避免流水账）
## 二、跨部门协同与项目落地亮点
## 三、方法论沉淀与个人成长（从反复出现的任务和协同中提炼可复用经验）
## 四、年度复盘：遇到的挑战、不足与改进方向
## 五、新一年工作规划与重点发力点
"""
}
}
}
