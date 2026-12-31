# Gemini 代码审查与优化记录

时间：2026-12-31　模型：Gemini 网页版（Edge 内核驱动，未登录状态即可对话）

## 一、怎么接上的（排障记录）

- 出口节点：Clash Verge「良心云」分组从 `日本高速03` 切到 `香港高速01|BGP|CMCU`（经 mihomo unix socket `/tmp/verge/verge-mihomo.sock` 的 `PUT /proxies/良心云`），出口 IP `95.40.217.133`，`curl` 访问 `gemini.google.com/app` 连续两次 200。
- 之前 Edge/Chromium 时好时坏的**真正根因**：本会话环境里 `HTTPS_PROXY/HTTP_PROXY=http://127.0.0.1:54289`（一个不通的外部代理），agent-browser 会用它覆盖 `--proxy` 并重启浏览器（日志：`proxy: 127.0.0.1:7897 → 127.0.0.1:54289 (--proxy), relaunched browser`）。每次命令里 `env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy -u ALL_PROXY -u all_proxy -u NO_PROXY -u no_proxy -u CODEBUDDY_SERVICE_PROXY_URL` 清掉后再启动，Edge 内核（`--executable-path "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"`，独立 profile `~/.agent-browser/edge-profile2`，`--headed`）稳定工作。
- Gemini 未登录也可发消息与读回答（会提示"登录即可保存活动记录"），因此不需要账号密码。

## 二、第一轮审查：WorkStore.swift + CloudAIService.swift

### Gemini 给出的问题（高→低）
1. **高 · 并发/生命周期**：`runFullAutoExtraction()` 起非结构化 `Task` 且不保存句柄；`stopExtraction()` 只 `crawler.cancel()`；异常路径下 `isOCRunning` / `stopCaffeinate` 可能残留；`crawler.onMessages/onProgress` 回调线程上下文未知。→ 保存 `extractionTask`，`defer` 统一复位状态，回调包 `Task { @MainActor in }`。
2. **高 · 存储一致性**：`persist()` 每次全量编码整包写 `store.json` 且 `try?` 吞错；`restore()` 解码失败静默回退空状态；归档与 `store.json` 落盘无联动。→ 加 `.bak` 备份 + 损坏隔离 + 错误上浮。
3. **中高 · Sendable 与截断**：`CloudAIService` 未声明 `Sendable`；`buildTranscript` 在高分单条超长时整条跳过，可能全空。→ 至少保留最高分一条并截断。
4. **中 · 网络**：单次 120s 非流式、无重试、无状态码细分；用户只填 Base URL 到 `/v1` 时直接请求错路径 404。→ 端点归一化 + 429/5xx 退避重试。
5. **中 · 崩溃面**：脱敏正则回溯、Keychain 先删后增的窗口、`sender.contains` 子串误判"我"。
6. **中 · 结构**：WorkStore 是 God Object，全依赖 `.shared`，难测试。→ 拆纯逻辑/协议边界，与 MCP 共享。

### Gemini 的 3 条最优先建议
存储防丢与写盘节流；收口异步任务与 `@MainActor` 边界；拆出纯逻辑模块与 MCP 共享（DingWeeklyCore）。

## 三、第二轮审查：DingTalkAutoCrawler.swift + mcp-server/main.swift

1. **高**：`DingTalkAutoCrawler` 单例无隔离、`cancelled` 读写竞态、AX/CGEvent 线程与权限假设。
2. **高**：滚动循环只有 `maxPages` 与边界退出，缺「连续无新增内容」熔断；鼠标急停只在单会话起点采样。
3. **中高**：`layout()` 用 AX 窗口，`captureCurrentSession` 用 `scWindow.frame`，多窗口/多屏时可能错位；回退 `NSScreen.main` 的坐标系是底部原点。
4. **中高**：`mcp-server` 的 `matched.first!.weekKey` 等强制解包；`unsafeBitCast` AXValue 桥接敏感；`stripFrontmatter` 反复按行拆分。
5. **中**：MCP 复制了 App 端 `splitList/desensitize/evaluatePending/normalizeWeekKey`，存在规则漂移；stdin 需要行长上限。
- Gemini 提示：第二轮贴出的 `main.swift` 在 `evaluatePending` 附近被页面截断，其后逻辑未审到。

## 四、已立即合入的改动（本地编译 + 测试通过）

| 文件 | 改动 | 验证 |
|---|---|---|
| `WorkStore.swift` | `persist()` 改为 do/catch 上浮错误；`.bak` 备份节流（5 分钟内最多一次，避免低配 I/O 翻倍） | 编译通过 |
| `WorkStore.swift` | `restore()` 损坏时隔离为 `store.json.corrupt-<时间戳>` 并尝试从 `.bak` 恢复 | 编译通过 |
| `WorkStore.swift` | `runFullAutoExtraction()` 保存 `extractionTask`，`defer` 统一复位 `isOCRunning`/`stopCaffeinate`/清句柄，新增 `CancellationError` 分支；`stopExtraction()` 同时取消任务 | 编译通过 |
| `CloudAIService.swift` | 新增 `resolveChatEndpoint`：填到 `/v1` 也自动补 `/chat/completions` | 编译通过 |
| `CloudAIService.swift` | `chat()` 对 429/500/502/503/504 与超时/断连/无法连接做最多 3 次退避重试，保留取消语义 | 编译通过 |
| `CloudAIService.swift` | `buildTranscript` 全超长时保留最高分一条并截断，不再出现空素材 | 编译通过 |
| `mcp-server/main.swift` | 去掉 `matched.first!`/`last!` 强制解包；stdio 单行超过 4MB 返回 JSON-RPC 错误而非继续解析 | 24 项冒烟测试全过 |

打包：`DingWeekly.dmg`（1,189,368 字节），`codesign --verify --deep --strict` 通过、`hdiutil verify` checksum VALID、进程启动存活；`mcp-server/bin/dingweekly-mcp` 已同步重建。

## 五、还没做的（需要更完整验证或改动面较大）

- 抽 `DingWeeklyCore` 共享模块（App 与 MCP 共用评分/脱敏/周次逻辑）——Gemini 两次都排在第一位，但属于结构性重构，建议单独一轮做。
- `DingTalkAutoCrawler` 加 `@MainActor` 收口、滚动无新增熔断、AX 窗口与 SCWindow 对齐——需要实机钉钉窗口验证，不宜盲改。
- `CloudAIService` 加 `Sendable`、`saveAPIKey` 改 `SecItemUpdate` 原子更新、`sender` 精确匹配——收益有限或需确认现有数据格式。
- SSE 流式输出：Gemini 也指出单次 120s 等待问题，但改动涉及 UI 层，留待下一轮。

---

## 附录 A · Gemini 第一轮原始回复（页面文本提取，格式略有损失）

A. 按严重程度排序的问题清单
1. 【高 · 并发/生命周期】后台异步任务捕获并读写 @MainActor 状态，且未取消或追踪任务句柄

文件 · 函数：WorkStore.swift · runFullAutoExtraction()、generateReport()、generateRetrospective()、bindServices()

问题：runFullAutoExtraction() 内部起了一个非结构化 Task { ... }。虽然 WorkStore 是 @MainActor，但在 Swift 6 严格并发下，Task 闭包如果未明确继承或标注隔离，读写 isOCRunning、lastError、statusText 以及调用 schedule.startCaffeinate() / schedule.stopCaffeinate() 存在隔离检查或跨 actor 跳变隐患；更严重的是，没有保存 Task 引用，用户点击 stopExtraction() 只调用了 crawler.cancel()，若 crawler 未响应取消或异步任务仍在收尾，isOCRunning 与 schedule.stopCaffeinate() 依赖 do/catch 末尾执行，若发生未预期提前返回或外部强制退出，caffeinate 进程可能残留。此外，bindServices() 中 crawler.onMessages / crawler.onProgress 回调闭包的线程上下文未知，若在后台线程触发，直接触碰 WorkStore 属性会违背 @MainActor 隔离。

为什么是问题：可能导致 Swift 6 编译错误/数据竞争、状态机卡死（isOCRunning 一直为 true 或 caffeinate 未停止）、UI 状态更新乱序。

最小改法/关键 diff：

Swift
@ObservationIgnored private var extractionTask: Task<Void, Never>?

func runFullAutoExtraction() {
    guard !isOCRunning else { return }
    isOCRunning = true
    lastError = nil
    let snapshot = settings
    let window = DateDividerParser.effectiveWindow(settings: snapshot)
    statusText = "正在自动巡检钉钉最近会话…"
    schedule.startCaffeinate()

    extractionTask = Task { @MainActor [weak self] in
        guard let self else { return }
        defer {
            self.isOCRunning = false
            self.schedule.stopCaffeinate()
            self.extractionTask = nil
        }
        do {
            let count = try await self.crawler.runFullAutoExtraction(settings: snapshot, window: window)
            try Task.checkCancellation()
            self.statusText = "自动采集完成，共 \(count) 条消息"
            self.schedule.notifyCompletion(title: "钉钉周报采集完成", body: "本次共采集 \(count) 条消息，可打开工作台生成周报。")
            self.persist()
        } catch is CancellationError {
            self.statusText = "已取消采集"
        } catch {
            self.lastError = error.localizedDescription
            self.statusText = "采集失败：\(error.localizedDescription)"
            self.schedule.notifyCompletion(title: "钉钉周报采集失败", body: error.localizedDescription)
        }
    }
}


同时在 bindServices() 的 crawler.onMessages / crawler.onProgress 内显式包一层 Task { @MainActor [weak self] in ... }。

2. 【高 · 存储一致性】整包 store.json 覆盖写盘缺乏备份/损坏隔离，且归档与状态落盘非原子联动

文件 · 函数：WorkStore.swift · persist()、restore()、generateReport()、saveEditedReport()、clearMessages()

问题：

persist() 每次 append（巡检过程中可能频繁回调）、切换分组、手动覆盖单条消息都把全量 messages（可能成千上万条）做一次 JSONEncoder().encode 并整包写 store.json。频繁全量序列化有明显 I/O 与主线程卡顿风险，且编码或写入失败时 try? 直接吞掉错误，用户无感知。

restore() 同样用 try? 吞错：一旦 store.json 因掉电/崩溃/手动编辑出现半截或损坏，restore() 会静默回退为空状态，覆盖前没有保留 .bak 或损坏文件隔离，导致历史消息与设置“凭空消失”。

generateReport() 中先写归档文件 ArchiveService.saveWeeklyReport(...)，再调用 persist() 更新 latestReport；若 persist() 失败或崩溃，归档文件与 store.json 状态不一致；clearMessages() 会直接清空 messages 和 latestReport，无二次确认或快照备份。

为什么是问题：崩溃或磁盘异常时可能静默丢失全部采集数据，或出现归档 Markdown 与 store.json 状态不同步。

最小改法/关键 diff：

Swift
func persist() {
    let payload = PersistedPayload(
        settings: settings, messages: messages,
        latestReport: latestReport, excludedGroups: excludedGroups
    )
    do {
        let data = try JSONEncoder().encode(payload)
        if FileManager.default.fileExists(atPath: storeURL.path) {
            let backupURL = storeURL.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.copyItem(at: storeURL, to: backupURL)
        }
        try data.write(to: storeURL, options: .atomic)
    } catch {
        lastError = "状态保存失败：\(error.localizedDescription)"
    }
}


在 restore() 中，若主 store.json 解码失败，可尝试回退读取 store.json.bak，并将损坏文件重命名为 store.json.corrupt.<timestamp> 留存排查，而非静默丢弃。

3. 【中高 · 并发与内存安全】CloudAIService 单例无状态但未声明 Sendable/隔离，且 buildTranscript 存在隐式截断丢弃关键信息

文件 · 函数：CloudAIService.swift · CloudAIService、chat(system:user:settings:)、buildTranscript(lines:scores:)

问题：

CloudAIService 是 final class 单例，无可变存储属性，但在 Swift 6 严格并发下未标记 final class CloudAIService: Sendable，在 @MainActor 的 WorkStore 中跨 await 调用 ai.generateWeeklyReport(...) / ai.generateRetrospective(...) 时，若 AppSettings、EvaluatedMessage、ArchivedWeekFile 未满足 Sendable，编译器会报跨隔离传递非 Sendable 类型警告/错误。

buildTranscript 限制 maxChars = 18000 并按 score 降序贪心塞入，但对单条超长消息（如单条长文或粘贴日志超过 18000 字符）直接 continue 跳过，导致该条消息完全丢失；且 lines.count != scores.count 时直接退化为无截断全量拼接，可能撑爆模型上下文。

为什么是问题：Swift 6 下可能触发并发编译错误或数据竞争；长消息可能被整条漏掉，影响周报准确性。

最小改法/关键 diff：

Swift
final class CloudAIService: Sendable {
    static let shared = CloudAIService()
    private let keychainService = "com.dingweekly.apikey"
    private let keychainAccount = "default"
    ...
}


在 buildTranscript 中，若单条消息超出剩余预算且当前 kept 为空，可对该条做字符截断后再放入，避免高分长消息被整条丢弃。

4. 【中 · 网络】仅有单一 timeoutInterval = 120 的非流式请求，无重试、无端点路径归一化、无显式取消/状态码细分

文件 · 函数：CloudAIService.swift · chat(system:user:settings:)

问题：

chat 使用 URLSession.shared.data(for: request) 一次性等待完整响应，timeoutInterval = 120 较长且不支持流式输出，长周报/多周复盘生成时用户长时间无增量反馈，且请求期间若用户取消或切换任务，未绑定可取消的 Task 或未专门区分 URLError.cancelled。

对瞬态网络错误（如 502/503/429 或短暂超时 URLError.timedOut）没有任何重试机制。

直接把 settings.apiBaseURL 当作完整请求 URL（URL(string: endpoint)），如果用户填的是 [https://api.openai.com/v1](https://api.openai.com/v1) 而不是 .../v1/chat/completions，会直接请求错误路径导致 404/失败。

为什么是问题：弱网或网关偶发抖动时容易直接失败；长输出体验差；Base URL 填写习惯差异容易导致配置踩坑。

最小改法/关键 diff：

Swift
private func resolveChatCompletionsURL(from rawEndpoint: String) -> URL? {
    let trimmed = rawEndpoint.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
    guard !trimmed.isEmpty else { return nil }
    if trimmed.hasSuffix("/chat/completions") {
        return URL(string: trimmed)
    }
    return URL(string: "\(trimmed)/chat/completions")
}


在 chat 中对 429、502、503、504 及 URLError 瞬态错误增加最多 1~2 次带退避的重试（跳过 CancellationError 与 401/403）。

5. 【中 · 崩溃面与安全细节】正则未锚定/量词回溯风险、Keychain 写入覆盖竞态与日志脱敏不完整

文件 · 函数：CloudAIService.swift · desensitize(_:settings:)、saveAPIKey(_:)、generateWeeklyReport(...)

问题：

desensitize 中邮箱正则 [A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,} 在超长无空格文本上存在轻微回溯风险；且 sensitiveWords 直接做 replacingOccurrences(of: word, with: "[已脱敏]")，若 sensitiveWords 包含空串以外的极短词或子串，可能误伤正常词汇。

saveAPIKey(_:) 采用先 SecItemDelete 再 SecItemAdd 的两步操作：若并发调用或 SecItemAdd 失败，旧 Key 已被删掉（虽然 deleteAPIKey 之后 apiKeyConfigured 设为 true 前有 try，但若中间状态异常仍可能导致 Key 丢失）；此外 apiKeyConfigured 在 WorkStore.init() 读一次后，若外部通过 MCP 或 Keychain 工具修改/删除了 Key，WorkStore 不会感知。

generateWeeklyReport 中 m.sender.contains($0) 仅做子串匹配，同名简称（如“张”匹配“张三”）可能误标为 【我】。

为什么是问题：极长文本脱敏可能变慢；Keychain 更新非原子；姓名子串匹配可能导致周报归因错误。

最小改法/关键 diff：

Swift
// 姓名匹配优先精确/完整词匹配，避免单字误命中
let isMine = !myNameList.isEmpty && myNameList.contains { name in
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.isEmpty && m.sender == trimmed
}


saveAPIKey 可改用 SecItemUpdate 优先更新已存在条目，失败（errSecItemNotFound）再 SecItemAdd，避免先删后增的窗口。

6. 【中 · 结构与可测试性】WorkStore 职责过载（God Object），状态、持久化、AI 编排、剪贴板/定时/通知绑定耦合在一起

文件 · 函数：WorkStore.swift · WorkStore（全类）

问题：WorkStore 同时承担了：16+ 项 UI 状态管理、JSON 持久化与恢复、采集任务编排、剪贴板/定时/Caffeinate/通知生命周期绑定、周报/复盘生成与归档回写、分组过滤与 Keychain 管理。所有流程直接依赖 .shared 单例（DingTalkAutoCrawler.shared、CloudAIService.shared、ScheduleManager.shared、VisionOCRService.shared），无法在单元测试中脱离 AppKit / Keychain / 文件系统 / 定时器进行隔离测试。

为什么是问题：后续接入本机 MCP 读写时，若继续往 WorkStore 堆逻辑，状态同步和回归测试成本会迅速上升。

最小改法/关键 diff：
将“持久化读写”、“周报/复盘文本组装与脱敏前处理”、“分组/手动覆盖筛选状态”抽离为独立可单测的结构体/服务或协议依赖，通过 init 注入默认值：

Swift
struct StorePersistence {
    let storeURL: URL
    func load() throws -> PersistedPayload { ... }
    func save(_ payload: PersistedPayload) throws { ... }
}

B. 最优先的 3 条优化建议

先做存储防丢与写盘节流：给 store.json 增加损坏隔离与 .bak 回退，并对高频 append 场景做防抖/批量 persist()，避免长巡检或崩溃导致全量素材丢失与 UI 卡顿。

收口异步任务与 @MainActor 边界：为 runFullAutoExtraction()、generateReport()、generateRetrospective() 保存可取消的 Task 句柄，统一在 @MainActor 更新 UI 与 caffeinate 状态，确保取消/失败时资源必定释放。

拆出纯逻辑与协议边界，为 MCP 联调打底：把“周报提示词/素材拼接/归档状态同步”从 WorkStore 抽离成独立纯函数或小型协调器，让 App UI 与本机 MCP 服务共享同一套经过单元测试验证的数据与归档读写逻辑。

---

## 附录 B · Gemini 第二轮原始回复（页面文本提取，含截断提示）

A. 按严重程度排序的问题清单
1. 【高 · 并发与线程安全】DingTalkAutoCrawler 单例无隔离/非 @MainActor 执行 AXUIElement、CGEvent 与可变状态 cancelled 读写

文件 · 函数：DingTalkAutoCrawler.swift · DingTalkAutoCrawler（cancel()、runFullAutoExtraction(...)、captureCurrentSession(...)、layout(...)、selectSession(...)、scrollDingTalkChat(...)）

问题：

DingTalkAutoCrawler 是 final class 单例，内部可变状态 private var cancelled = false 在多线程/并发任务下直接读写，且 onProgress / onMessages 虽标注为 @MainActor 闭包，但 DingTalkAutoCrawler 本身没有 @MainActor 或 Sendable 隔离声明，在 Swift 6 严格并发下跨任务传递 self 或 NSRunningApplication / AXUIElement 存在竞态与隔离违规隐患。

AXUIElement 与 CGEvent（postClick、scrollDingTalkChat、鼠标位置读取 CGEvent(source: nil)?.location）在 macOS 辅助功能/事件投递中通常依赖主线程或明确线程上下文，且未显式检查 AXIsProcessTrusted()（仅依赖 VisionOCRService.shared.accessibilityTrusted 外部属性，状态可能滞后）。

为什么是问题：Swift 6 下可能触发数据竞争或编译错误；cancelled 读写竞态可能导致取消失效；非主线程投递 CGEvent 或访问部分 AX 属性可能出现偶发失败或权限误判。

最小改法/关键 diff：

Swift
@MainActor
final class DingTalkAutoCrawler {
    static let shared = DingTalkAutoCrawler()
    private var cancelled = false
    ...
    func cancel() {
        cancelled = true
    }
}


在进入巡检前直接用 AXIsProcessTrusted() 校验辅助功能权限，并让涉及 AXUIElement / CGEvent / cancelled 的方法在 @MainActor 上有序执行，耗时等待（Task.sleep）与异步截图/OCR 保持 await 让出主线程。

2. 【高 · 滚动循环与防卡死】滚屏循环缺乏“无新增内容/无有效位移”熔断，且“鼠标急停”在多会话循环中仅检查当前会话起点

文件 · 函数：DingTalkAutoCrawler.swift · captureCurrentSession(...)、runFullAutoExtraction(...)

问题：

滚动循环仅靠 for page in 1...maxPages 以及 if result.hitLowerBoundary || result.items.isEmpty { break } 退出。当钉钉聊天区已滚到顶/底但 hitLowerBoundary 未被触发，或某屏刚好有残留/重复/空解析项时，会空转滚完 maxPages 屏，浪费时间且持续向钉钉发送滚轮事件。

startMouse 在 captureCurrentSession 每次进入单会话时才采样一次，如果用户切换会话或等待期间移动鼠标，跨会话连续性较弱；且 CGEvent(source: nil)?.location 在无事件源时可能返回 .zero，若初始 .zero 或坐标跳变可能误触发/漏触发。

为什么是问题：边界识别漏判时会导致无效滚屏卡死数十秒甚至更久，干扰用户正常使用钉钉。

最小改法/关键 diff：

Swift
var unchangedPages = 0
// 在每页采集后判断本页是否有新增去重消息或可见节点变化
if newAddedCount == 0 {
    unchangedPages += 1
    if unchangedPages >= 2 { break }
} else {
    unchangedPages = 0
}

3. 【中高 · 坐标系统与窗口寻址】layout(for:settings:) 回退窗口尺寸与 captureCurrentSession 的 scWindow.frame 来源不一致，且多屏/缩放下坐标换算易偏

文件 · 函数：DingTalkAutoCrawler.swift · layout(for:settings:)、captureCurrentSession(...)、scrollDingTalkChat(...)、postClick(...)

问题：

captureCurrentSession 使用 scWindow.frame 计算 ocrCrop 与 scrollDingTalkChat 的滚动中心点，但 currentLayout 却调用 self.layout(for: app, settings: settings) 从 AXUIElement（kAXPositionAttribute / kAXSizeAttribute）读取窗口位置和大小。当钉钉有多个窗口（如主窗口 + 独立聊天小窗/弹窗）时，axWindows.first 与 scWindow 可能不是同一个窗口，导致 AX 读取的消息区与截图/滚轮目标窗口错位。

layout 在 AX 读不到窗口时回退到 NSScreen.main（Cocoa 底部原点坐标系），却直接拼成 CGRect(x: 0, y: 0, ...) 当作左上原点使用；在多显示器或外接屏主屏非 (0,0) 时，坐标基准会出现偏差。

为什么是问题：多窗口或外接屏场景下，点击会话、AX 裁切或滚轮可能落错窗口或错位点击。

最小改法/关键 diff：

Swift
// 优先匹配与 scWindow 位置/尺寸最接近的 AX 窗口，避免多窗口错配
let targetAXWindow = axWindows.min { lhs, rhs in
    let lFrame = axWindowFrame(lhs) ?? .zero
    let rFrame = axWindowFrame(rhs) ?? .zero
    let lDist = hypot(lFrame.midX - scWindow.frame.midX, lFrame.midY - scWindow.frame.midY)
    let rDist = hypot(rFrame.midX - scWindow.frame.midX, rFrame.midY - scWindow.frame.midY)
    return lDist < rDist
}

4. 【中高 · 崩溃面】强制解包、无界数组/字符串访问及未闭合代码片段风险

文件 · 函数：DingTalkAutoCrawler.swift · runFullAutoExtraction(...)、captureCurrentSession(...)；mcp-server/main.swift · toolGetRange(...)、evaluatePending(...)、stripFrontmatter(...)

问题：

mcp-server/main.swift 的 toolGetRange 在 guard !matched.isEmpty 之后直接写 matched.first!.weekKey 和 matched.last!.weekKey（虽然刚判非空，但强制解包 ! 属于高危习惯；更关键的是，贴出的 mcp-server/main.swift 在 evaluatePending 末尾处截断，未展示后续 MCP JSON-RPC 读写循环与 save_report 写回逻辑）。

DingTalkAutoCrawler.swift 中 axAttributePoint / axAttributeSize 使用 unsafeBitCast(raw, to: AXValue.self)；虽然前置做了 CFGetTypeID(raw) == AXValueGetTypeID() 校验，但若 CoreFoundation 类型异常或属性返回非预期值，仍属底层桥接高敏感操作。

mcp-server/main.swift 中 stripFrontmatter、frontmatterValue、loadDocs 对每个 .md 文件都反复调用 components(separatedBy: .newlines)，归档文件较多或单文件极大时会产生大量临时数组与子串拷贝，增加内存峰值。

为什么是问题：强制解包与大文件重复拆分容易在边界输入或大归档库下触发崩溃或内存飙升。

最小改法/关键 diff：

Swift
// 替换强制解包
if let firstKey = matched.first?.weekKey, let lastKey = matched.last?.weekKey {
    // 使用 firstKey / lastKey
}


对超大文件或归档扫描，可先读文件大小（URLResourceKey.fileSizeKey）跳过异常超大文件，并将单次 components(separatedBy: .newlines) 结果复用而非重复拆分。

5. 【中 · 规则漂移与协议健壮性】mcp-server/main.swift 复制了 App 端评分/脱敏/列表拆分逻辑，且路径与输入校验需防越界/非法参数

文件 · 函数：mcp-server/main.swift · desensitize(...)、splitList(...)、evaluatePending(...)、normalizeWeekKey(...)、archiveRoot()、storePath()

问题：

mcp-server/main.swift 独立实现了 splitList、desensitize、evaluatePending、normalizeWeekKey 等与 App 端（MessageEvaluator、CloudAIService、DateDividerParser）平行的逻辑。一旦 App 端修改打分权重、脱敏规则或 weekKey 格式化规则，mcp-server 未同步就会出现“同一份 store.json / 归档，App 看到的结果与 AI 助手通过 MCP 看到的不一致”的规则漂移。

archiveRoot() 和 storePath() 支持通过环境变量 DINGWEEKLY_ARCHIVE_DIR / DINGWEEKLY_STORE_PATH 覆盖路径，但未做路径规范化与越界/非法字符校验；normalizeWeekKey 在遇到极端格式如 "W" 或 "2026W" 时，up.index(after: w) 虽安全，但对负数周号或非标准格式缺乏明确校验。

在 stdio MCP 服务中，若后续 JSON-RPC 读入超长单行（如大段聊天附录或超大 JSON 参数）或畸形 JSON，必须限制单行字节上限并始终返回标准 JSON-RPC 错误响应而非直接退出进程。

为什么是问题：双端逻辑分叉会导致 MCP 读写结果与 App 视图不一致；异常输入或超长行可能破坏 stdio 协议流或导致服务崩溃。

最小改法/关键 diff：
将 splitList、desensitize、evaluatePending、weekKey 规范化抽入一个两 Target 共享的 DingWeeklyCore Swift Package / Framework 模块，让 DingWeekly 主 App 与 dingweekly-mcp 直接引用同一份源码，彻底消除双端漂移。

B. 最优先的 3 条优化建议

抽离共享核心模块（DingWeeklyCore）消除双端漂移：把评分（evaluatePending）、脱敏（desensitize）、列表拆分、周次/归档解析迁入主 App 与 mcp-server 共享的库中，保证 App 展示与 MCP 工具输出严格一致。

加固采集循环的终止与窗口一致性：在 captureCurrentSession 中加入“连续无新增消息/无变化页数熔断”，并将 AX 窗口查找与 SCWindow 绑定对齐，减少多窗口错位与空转滚屏。

收敛并发隔离并补齐 MCP stdio 边界防护：明确 DingTalkAutoCrawler 的 @MainActor / Sendable 边界与权限校验，同时为 mcp-server 补全行长度限制、原子写回（临时文件 + replaceItemAt）与错误隔离（注意本次提供的 mcp-server/main.swift 在 evaluatePending 处截断，需结合完整的 JSON-RPC 主循环一并验证）。

---

## 六、第二轮追加合入（自主推进，2026-12-31 02:3x）

按 Gemini 第二轮建议继续合入三项（未触及需实机验证的 `@MainActor` 收口与 AX/SCWindow 对齐）：

| 文件 | 改动 | 说明 |
|---|---|---|
| `WorkStore.swift` | 归档目录轮询（4 秒一次，仅读文件数与最新 mtime，成本极低）；文件变化即 `reloadArchives()`，若变化的是 `latestArchivedFileURL` 则同步刷新 `latestReport` 并提示「已同步外部写入的周报正文」 | 解决「WorkBuddy 经 MCP `save_report` 写回后，开着的 App 看不到新正文」这一主流程断点 |
| `DingTalkAutoCrawler.swift` | 滚动循环新增「连续 3 屏无新增消息」熔断（按本会话 contentHash 判新），提前结束并回报 stoppedReason | 对应 Gemini 第二轮问题 2：滚轮失效/到顶回弹时不再空转完 maxPages |
| `DingTalkAutoCrawler.swift` | 鼠标急停保护改为起点/当前点都可选，取不到 CGEvent 源时不再用 `.zero` 误判 | 去掉一处 `?? .zero` 造成的误停风险 |

验证：App 重建 `DingWeekly.dmg`（1,196,582 字节），`codesign --verify --deep --strict` 通过、`hdiutil verify` checksum VALID、启动后进程存活；用真实默认路径运行 `dingweekly-mcp`：`list_pending` 在无素材库时返回中文提示（isError=true），`list_weeks` 在无归档目录时返回空列表提示，均不崩溃。

仍留待后续：`DingWeeklyCore` 共享模块抽取、爬虫 `@MainActor` 收口、AX 窗口与 SCWindow 对齐、SSE 流式输出。

---

## 七、第三轮落地：三件遗留全部清零（2026-12-31 09:4x）

| 遗留项 | 落地内容 | 验证 |
|---|---|---|
| 抽 `DingWeeklyCore` 共享模块 | 新建 `Sources/DingWeeklyCore/`（`WorkModels.swift` 全部模型与 `AppSettings`/`PersistedPayload`、`MessageEvaluator.swift`、`TextDesensitizer.swift`）；`Package.swift` 增加 library target 并让 `DingWeekly` 依赖；App 内原 `Models/WorkModels.swift`、`Services/MessageEvaluator.swift` 删除，18 个源文件改为 `import DingWeeklyCore`；`ChatMessage` 增加容错解码（缺 `id/createdAt/contentHash` 时自动补全，兼容手工构造的 store.json 与 fixtures） | `swift build` 通过；`mcp-server` 的 `PersistedPayload`/`MessageEvaluator.evaluate`/`TextDesensitizer` 直接复用 core，冒烟 24 项断言 ALL PASS |
| 爬虫并发收口 + 窗口对齐 | `DingTalkAutoCrawler`、`VisionOCRService` 标 `@MainActor`，删除全部 `await MainActor.run { }`；`layout(for:settings:preferredWindowFrame:)` 新增 `preferredWindowFrame` 参数，`captureCurrentSession` 传入 `SCWindow.frame`，AX 快通道的 `chatPaneRect` 与 OCR 裁切区基于同一窗口；无 preferred 时取面积最大的 AX 窗口（新增 `mainAXWindowFrame`），不再取第一个窗口（可能是浮窗/隐藏窗） | 编译通过（`@MainActor` 隔离检查覆盖所有调用点） |
| 云端 AI SSE 流式 | `CloudAIService.chatStreaming`：`stream: true` + `Accept: text/event-stream`，`URLSession.bytes(for:)` 逐行解析 `data:` 帧（含 `[DONE]`、`error` 帧、`delta.content`/`message.content` 兼容）；网关返回 `application/json` 时自动回退一次性解析并通过 `onDelta` 补发整段；429/5xx 与 `URLError` 瞬断退避重试 3 次；**已输出增量后再断流不重试**，抛「流式输出中断（已保留前文）」；`WorkStore` 用 80ms/换行节流把增量刷进 `latestReport` / `retrospectiveText`，中断时保留已生成部分并提示 | 本地 mock 服务器 4/4 PASS：SSE（CRLF 行尾）拼接正确、非流式网关回退正确、500 重试后成功、401 带服务端 detail |

mcp-server 同时随 `DingWeeklyCore` 改为 `platforms: [.macOS(.v14)]`（根包平台约束），本地目录布局统一为「工程根 = 仓库根」，`mcp-server/Package.swift` 用 `.package(path: "..")` 引用 `DingWeeklyCore`。

仍留待后续（蓝图 P0/P1 剩余项）：GRDB+FTS5 存储、`modelcontextprotocol/swift-sdk`、拆分 `WorkStore`、Swift Testing 用例、`ArchiveService` 抽入 core、Pulse/Sparkle 等。
