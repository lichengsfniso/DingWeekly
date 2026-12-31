# DingWeekly 架构蓝图与优质资源清单

调研时间：2026-12-31　方式：用无头浏览器（agent-browser，headless Chromium）实访 GitHub 搜索页与仓库页读取星标/许可证/简介，再结合现有源码（`Sources/DingWeekly` 约 3,357 行、`mcp-server` 约 600 行）给出重写建议。每项星标均为当次实读页面数值。

---

## 0. 一句话结论

**这个软件应该写成「一个 Core 库 + 三个薄壳」：`DingWeeklyCore`（纯 Swift：模型、解析、评分、归档）+ App 壳（SwiftUI）+ MCP 壳（`DingWeekly --mcp`）；存储以 Markdown 归档为准、SQLite FTS5 作索引；AI 交给 WorkBuddy，App 不内置模型。**

现在的最大问题不是功能少，而是**逻辑重复**：`MessageEvaluator` 的评分规则在 App 与 `mcp-server/main.swift` 各写了一遍；`store.json` 每次追加消息都整包重写；`WorkStore` 一个类管了采集、AI、归档、持久化、设置五件事。

---

## 1. 应该怎么写：目标架构

```
┌───────────────────────────── 壳层（薄） ─────────────────────────────┐
│  App 壳 (SwiftUI)          MCP 壳 (stdio, 由同一二进制 --mcp 启动)     │
│  CaptureStore/ArchiveStore  tools: list_pending/save_report/...      │
│  /SettingsStore                                                       │
└───────────────▲───────────────────────────────▲──────────────────────┘
                │                               │
┌───────────────┴────────── DingWeeklyCore（纯 Swift，可单测） ─────────┐
│  Models: ChatMessage / EvaluatedMessage / AppSettings / WeekKey       │
│  Rules:  MessageEvaluator · DateDividerParser · DingTalkTextParser    │
│  IO:     ArchiveStore(.md 读写/回写/备份) · WeekCalendar(ISO 周区间)   │
│  Storage: MessageRepository (GRDB + FTS5) · SettingsStore (Defaults)  │
└───────────────▲──────────────────────────────────────────────────────┘
                │
┌───────────────┴────────────── 采集层（仅 macOS，仅 App 壳可见） ──────┐
│  ClipboardWatcher · DingTalkAutoCrawler(AX 树 + 滚动)                 │
│  VisionOCRService(ScreenCaptureKit + Vision)                          │
│  —— 全部藏在 `protocol MessageSource` 后面，单测用假数据源              │
└──────────────────────────────────────────────────────────────────────┘
```

### 数据流

```
钉钉窗口 ──(AX 文本树 / 内存截屏 OCR)──▶ 原始消息
   ──▶ 去重(SHA-256) ──▶ SQLite messages 表（FTS5 索引）
   ──▶ 相关性漏斗（本人/重点联系人/关键词/忽略词/上下文）
   ──▶ 归档 Markdown（source of truth，含 frontmatter + 聊天附录）
   ──▶ MCP：list_pending 读库 / get_week·search_archive 读文件
   ──▶ WorkBuddy 写周报 ──▶ save_report 原子写回（.bak 备份）
```

### 为什么以 Markdown 为准、SQLite 只做索引
- 归档文件是用户资产，可直接用 Obsidian / Git / 任意编辑器打开，不可被数据库锁死；
- SQLite（GRDB）只做全文检索与跨周聚合查询，坏了可随时从 `.md` 重建；
- 中文分词用 `NLTokenizer` 生成词表写入 FTS5，或直接用 FTS5 `trigram`，不要只靠 `unicode61`（中文整段会被当成一个 token）。

---

## 2. 优质资源清单（均已用无头浏览器实读 GitHub 仓库页核实）

### 必用（直接决定代码质量）

| 项目 | 星标 | 许可证 | 用来做什么 | 对应现状 |
|---|---|---|---|---|
| `modelcontextprotocol/swift-sdk` | **1.7k★** | 官方（与 Apple 合作维护） | MCP 服务端/客户端官方 Swift SDK，替代手写 JSON-RPC | 替换 `mcp-server/main.swift` 里自研的协议层（握手/版本协商/错误码） |
| `groue/GRDB.swift` | **8.8k★** | MIT | SQLite 访问层，自带 FTS5、迁移、观察 | 替换 `~/Library/Application Support/DingWeekly/store.json` 的整包 JSON |
| `swiftlang/swift-testing` | **2.2k★** | Apache-2.0 | 现代测试框架（`@Test`/`#expect`） | 当前 `Tests/` 目录是空的，纯逻辑（DateDividerParser/MessageEvaluator/ArchiveService）至少补 30 个用例 |

### 推荐（小巧、低风险）

| 项目 | 星标 | 许可证 | 用途 | 备注 |
|---|---|---|---|---|
| `sindresorhus/Defaults` | **2.5k★** | MIT | 类型安全包装 UserDefaults，支持 `@Default` 与观察 | 替代 `AppSettings` 手写 120 行 `init(from:)` 解码兜底 |
| `sindresorhus/KeyboardShortcuts` | **2.8k★** | MIT | 全局快捷键录制 UI + 回调 | 对应 Roadmap 第 3 条（Cmd+Shift+D 手工采一次） |
| `kean/Pulse` | **7.3k★** | MIT | 应用内网络/日志控制台（本地存储，可一键导出） | 调试云端 AI 请求与 OCR 流水线；无 Key 时只用其日志功能即可 |
| `gonzalezreal/textual` | **942★** | MIT | `swift-markdown-ui` 的继任者，Markdown 富文本渲染 | 替换 `AttributedString(markdown:)`，解决周报表格掉版 |
| `hmlongco/Factory` | **2.9k★** | MIT | 轻量依赖注入（基于 `@TaskLocal`/容器） | 把 `WorkStore` 里的 `crawler/ai/schedule` 直接 `new` 换成可注入，便于单测 |
| `sparkle-project/Sparkle` | **10.1k★** | 开源，非标准 SPDX（需读 LICENSE） | macOS 应用自动更新 | **前置条件**：Developer ID 签名 + 公证 + appcast 站点；ad-hoc 阶段先不上 |

### 可参考实现（读代码，不一定要依赖）

| 项目 | 星标 | 能学到什么 |
|---|---|---|
| `PangMo5/SwiftyCrow` | 134★ | 原生 macOS 菜单栏 + ScreenCaptureKit + Vision OCR 的完整实现：首次启动权限引导、菜单栏交互、快捷录屏；与 DingWeekly 采集层形态最接近 |
| `screenpipe/screenpipe` | **22.9k★** | 连续采集流水线：帧去重、增量 OCR、隐私脱敏、本地存储 + MCP 暴露 |
| `silverstein/minutes` | 1.7k★ | 「记录落本地 Markdown + 提供 MCP 给 AI 客户端检索」的产品范式（我们已按此落地） |
| `Zackriya-Solutions/meetily` | 33.9k★（API 核验） | 本地/云端模型切换与数据目录布局（本机不部署模型，仅参考其设置 UI 组织） |
| `guaguaguaxia/weekly_report` | 3.2k★（API 核验） | 极简「要点→完整周报」提示词交互 |

### 只看不引（明确不进依赖树）

- `pointfreeco/swift-composable-architecture`（**15.1k★** MIT）：质量无可挑剔，但一个 3000 行规模、单人维护的桌面小工具引入完整 TCA 属于杀鸡用牛刀，会显著增加重构成本；保留 `@Observable` + 三个 Store 即可。
- `mahopan/swift-cjk-sqlite`（1★）：方向对，但太新、星数过低，不建议当作依赖；中文 FTS5 自己写 40 行 `NLTokenizer` 分词或直接用 `trigram` 即可。
- `abbr530/dingtalk-exporter` 等钉钉本地库导出项目：违反合规红线，一行都不碰。
- `ollama` / `mlx`：本机硬件不适合，已否决。
- `alamofire` 等网络库：`URLSession` + SSE 已够用。

---

## 3. 重构顺序（如果现在动手）

> **进度（2026-12-31）**：
> - ✅ **P0 抽 `DingWeeklyCore`**：已建 `Sources/DingWeeklyCore` library target（`WorkModels` 全部模型 + `MessageEvaluator` 打分 + `TextDesensitizer` 脱敏）；App 与 `mcp-server` 均改为 `import DingWeeklyCore`，mcp 的 `loadStore` 直接解码 `PersistedPayload`，两套评分/脱敏实现的漂移风险已消除。`ArchiveService` 与 `WeekCalendar` 仍留在 App target 内（依赖 `AppSettings.archiveFolderPath` 等，可后续再抽）。
> - ✅ **P1 云端 AI**：`CloudAIService` 增加 SSE 流式（`chatStreaming`，逐段 `onDelta` 回调；网关忽略 `stream` 自动回退普通 JSON；429/5xx 与网络瞬断退避重试 3 次；已输出部分后断流不重试、保留前文）；`WorkStore` 以 80ms 节流把增量刷进 `latestReport` / `retrospectiveText`。Pulse 未引入（避免新增依赖）。
> - ✅ **并发收口**：`DingTalkAutoCrawler` 与 `VisionOCRService` 均标 `@MainActor`，去掉全部 `MainActor.run` 跳板；`layout(for:settings:preferredWindowFrame:)` 优先使用 `SCWindow.frame`，AX 快通道与 OCR 裁切区对齐到同一窗口。
> - ⏳ 仍待做：GRDB/FTS5 存储、`modelcontextprotocol/swift-sdk`、拆分 `WorkStore`、Swift Testing 用例、`Defaults`/`KeyboardShortcuts`/`Sparkle` 等 P1–P2 项。

| 优先级 | 动作 | 预计工作量 | 收益 |
|---|---|---|---|
| **P0** | 抽 `DingWeeklyCore` SPM target：Models + 解析/评分 + ArchiveService + WeekCalendar；App 与 `mcp-server` 都改为 `import DingWeeklyCore` | 半天 | **消灭双份实现**：MCP 侧的评分/归档规则不再与 App 漂移 |
| **P0** | MCP 协议层迁到 `modelcontextprotocol/swift-sdk`（或在 Core 统一后自研层只留薄壳） | 1–2 小时 | 免维护版本协商/错误码；自动兼容新协议版本 |
| **P0** | 消息存储迁 GRDB（`messages` 表 + FTS5），`store.json` 只保留 settings | 半天 | 检索秒级；不再每次 `append` 全量重写 JSON（现在是 O(n²) 磁盘写） |
| **P1** | 拆 `WorkStore` → `CaptureStore` / `ArchiveStore` / `SettingsStore`；依赖改 `Factory` 注入 | 半天 | 可测试、可定位问题 |
| **P1** | 补 Swift Testing 用例（DateDividerParser、MessageEvaluator、ArchiveService、save_report 边界） | 2–3 小时 | 以后每次改采集/归档规则有回归保护 |
| **P1** | 云端 AI 路径（保留时）：SSE 流式 + 429/5xx 退避重试 + Pulse 记录请求 | 半天 | 有 Key 的用户体验立升；无 Key 时零影响 |
| **P2** | `Defaults` 换 `AppSettings`、`KeyboardShortcuts` 热键、原生 `SMAppService` 自启、`Textual` 渲染、帧级 dHash 去重、滚动稳定检测 | 逐项半天内 | 体验与省电 |
| **P2** | 证书签名 + 公证后再上 Sparkle | 依赖证书 | 自动更新 |

---

## 4. 优化代码的具体点（可直接对照源码改）

1. `WorkStore.persist()`：每次追加一条消息就把全部 messages 重新编码写盘 → 改按批/防抖写，或直接换 GRDB 单条 `INSERT`。
2. `CloudAIService.chat()`：一次 `data(for:)` 等 120 秒、失败直接抛错、无重试、无流式、无响应体截断保护；`temperature` 固定 0.3 写死。
3. `MessageEvaluator.evaluate()`：每次调用都 `splitList` 重算全部词表、逐条消息线性 `contains`；可把规则编译成一个 `FilterRules` 结构体，一次快照复用。
4. `mcp-server`：`MessageEvaluator` 规则被第二语言/第二文件重写（Swift 两份）；周区间计算也在 App/MCP 各一份 → 合并到 Core。
5. `DingTalkAutoCrawler`（440 行）：寻窗、AX 读取、滚动、解析混在一起，且 sleep/超时硬编码 → 拆 `WindowLocator` / `AXReader` / `ScrollDriver`，时间参数注入便于测试与调参。
6. `StateSupport.swift` 的 `@MyState`：只是 Command Line Tools 缺 SwiftUIMacros 插件时的权宜之计；装完整 Xcode 后应换回原生 `@State`（当前保留了 `@StateObject` 兼容行为，`@Observable` 模型下其实可直接用 `@State`）。
7. `VisionOCRService`：每屏都完整 OCR；可先做 8×8 dHash 判等，画面没变直接跳过。
8. `Tests/` 为空：纯逻辑模块完全可测，这是投入产出比最高的一块。

---

## 5. 关于「让 Gemini 帮忙」的实际尝试记录

用无头浏览器（agent-browser / headless Chromium，指定本机可用代理 `127.0.0.1:7897`）实际访问结果：
- `https://gemini.google.com/app` 可以打开并加载出中文界面，但页面停留在「登录」按钮（无 Google 登录态）；
- 直接 `curl` 访问会被 `302` 重定向到 `google.com/sorry`（IP 触发 Google 反爬验证）；
- 用有头窗口（`--headed` + 独立 profile）时，首次加载成功，点击 Cookie 提示后刷新变成 `ERR_CONNECTION_CLOSED`（代理节点对 Google 不稳定）；
- 本机装有 `/Applications/Gemini.app`（原生客户端，其数据目录含 `custom-local-mcp-servers.store`，说明它支持接入本地 MCP），但桌面 GUI 无法在无头环境驱动（电脑操作 helper 在本会话不可用），也无法安全复用其登录凭据。

**结论**：Gemini 网页版当前既缺登录态又撞反爬，无法自动对话；要真让它参与，有三条路：
1. 你在打开的浏览器窗口里手动登录一次 Google（我会用独立 profile `~/.agent-browser/gemini-profile` 重新拉起有头窗口，你登录后我就能发问并读回答）；
2. 提供一个 Gemini API Key，我用 `generateContent` 接口直接问（无需浏览器）；
3. 不折腾 Gemini，由我按上表直接改代码（P0 三项都是本地可验证的改动）。

**若 Gemini 可用的提问模板**（可直接复制）：
> 这是一个 macOS SwiftUI 本机工具（钉钉窗口 OCR/AX 采集 → 过滤 → Markdown 归档 → 只读 MCP 给 AI 助手）。附件是 `DingTalkAutoCrawler.swift`、`WorkStore.swift`、`CloudAIService.swift`、`mcp-server/main.swift`。请从并发安全、内存占用、权限申请、崩溃面、存储一致性五方面做代码审查，按严重程度列出问题并给出可直接应用的 diff。
