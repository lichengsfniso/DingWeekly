# DingWeekly（钉钉周报）APP 说明与工作原理

> 一句话：**它不是钉钉插件，也不是爬虫脚本，而是一个"看得见屏幕"的 macOS 原生小工具**——用系统截屏/辅助功能读取钉钉窗口里"你本来就能看到"的聊天文字，在本地过滤出与你相关的部分，再交给云端模型或 WorkBuddy（经 MCP）写成周报，按周归档成 Markdown 文件。

- 形态：macOS 14+ 原生 SwiftUI 应用（显示名「钉钉周报」，启动台/Dock 可见，另有菜单栏入口）
- 工程：纯 Swift Package（无第三方依赖），`swift build -c release` 可编译，`scripts/build_dmg.sh` 一键出 DMG
- 数据：全部落在你自己的 Mac 上（`~/Library/Application Support/DingWeekly` 与 `~/Documents/DingWeeklyArchive`），不经过任何 DingWeekly 服务器

---

## 1. 它解决什么问题、不做什么

**问题**：公司关了钉钉 CLI / 复制转发受限，没法通过官方接口或 Agent 拉聊天记录，但又要把本周工作写成周报、月度/季度复盘。

**它做什么**

| 能力 | 说明 |
|---|---|
| 自动找钉钉窗口 | 找到（或启动）钉钉、激活到前台，按窗口比例算出「左侧会话栏 / 顶部标题栏 / 右侧消息区」 |
| 读取聊天文字 | 优先走 macOS 辅助功能树（AX）**直接读文字**（毫秒级、零错字）；读不到时自动回退「内存截图 + Apple Vision 离线中文 OCR」 |
| 自动巡检与滚动 | 逐个点击左侧最近会话、按坐标识别会话名，滚轮一屏一屏翻历史，遇到日期分隔条自动截停 |
| 本地过滤 | 按「本人 / 重点联系人 / 业务关键词 / 忽略词 / 上下文」打分，剔除水群噪声；可整群排除、逐条人工保留/排除 |
| 生成周报 | 两条路径：① 配了云端 API Key → OpenAI 兼容接口 **SSE 流式**生成；② 没有 Key → 只归档素材，由 WorkBuddy 通过本机 MCP 读取素材并写回正文 |
| 自动归档 | 按 ISO 周存档为 `YYYY/YYYY-Www.md`（YAML 头 + 周报正文 + 按群分组的聊天附录），可供跨周复盘 |
| 历史复盘 | 扫描归档周报、剥离附录，按月度/季度/多月/年度生成总结 |
| 定时任务 | 工作日定时自动采集，防休眠（caffeinate），锁屏时记下待补采，解锁自动补跑，完成后发系统通知 |

**它刻意不做什么（合规红线）**

- 不读取、不解密钉钉本地 SQLite 数据库，不调用钉钉任何非公开接口（不会触发企业终端安全审计）。
- 不把截图保存到磁盘、不把截图上传到任何地方：截图在内存里 OCR 完立刻释放。
- 不内置本地大模型（低配机器跑不动），也不强制你配云端 Key。
- 不在锁屏/合盖休眠时强行截屏（macOS 系统禁止，靠防休眠 + 解锁补采规避）。

---

## 2. 一图看懂工作原理

```
┌──────────────────────────────── 你的 Mac（本机）────────────────────────────────┐
│                                                                                │
│  ① 采集（DingTalkAutoCrawler · @MainActor）                                     │
│     钉钉窗口 ──► 找窗口（ScreenCaptureKit: SCWindow.frame）                      │
│                    │                                                            │
│                    ├─ 快通道：AX 辅助功能树按窗口区域读气泡文字 ──┐              │
│                    │    读不到(<3 个节点)则回退：                   │              │
│                    └─ 兜底：SCScreenshotManager 内存截图 → Apple Vision OCR      │
│                          （中文准确模式，纯内存，不落盘）            │              │
│                                                                ▼              │
│  ② 版面解析（VisionOCRService + DingTalkTextParser + DateDividerParser）         │
│     按坐标分行 → 识别发送人/时间 → 识别群名与日期分隔条 → 上/下界过滤 → 2-gram去重 │
│     滚轮翻屏：鼠标位移>120px 急停；连续 3 屏无新消息熔断；到日期边界或最大页数停   │
│                                                                ▼              │
│  ③ 素材库（WorkStore · store.json）                                             │
│     消息入库（SHA-256 contentHash 去重）→ 每 5 分钟最多一份 store.json.bak       │
│                                                                ▼              │
│  ④ 本地过滤与打分（DingWeeklyCore.MessageEvaluator，App 与 MCP 共用一份）        │
│     本人+40 / 重点联系人+20 / 关键词+25 / 忽略词-45 / 过短-10 / 阈值≥20 判相关     │
│     上下文扩展（前 2 后 3）→ 整群排除 / 人工覆盖优先                            │
│                              │                              │                 │
│                    ┌─────────┴─────────┐          ┌─────────┴─────────┐        │
│                    ▼                   ▼          ▼                   ▼        │
│  ⑤A 配了 API Key：云端 AI（SSE 流式）  ⑤B 没配 Key：只归档素材骨架    WorkBuddy     │
│     OpenAI 兼容 · 逐段刷新界面 ·     │         ▲   （MCP stdio）     │
│     429/5xx 退避重试 ≤3 · 中断保留前文 │         │  list_pending   │        │
│                    │                   │         │  save_report    │        │
│                    └────────┬──────────┘         └─────────────────┘        │
│                             ▼  （两条路径都落到同一个归档文件）                  │
│  ⑥ Markdown 归档：~/Documents/DingWeeklyArchive/2026/2026-W52.md              │
│       YAML frontmatter + 周报正文 + 「## 聊天附录」（按群分组的原始聊天记录）       │
│                             │                                                  │
│                     App 每 4 秒检查归档目录指纹 ── 外部写回正文后自动刷新界面        │
└────────────────────────────────────────────────────────────────────────────────┘
```

---

## 3. 核心工作原理

### 3.1 什么时候会采集

- **手动**：工作台右上「全自动采集 / 停止采集」按钮，或菜单栏「全自动采集本周」。
- **定时**：设置里开启「开启定时自动采集」并选工作日与时间点（默认工作日 18:30）。到点后若屏幕锁着，记下 `lastScheduledRunDate`，下次解锁自动补采；运行期间调用 `caffeinate` 防止系统睡眠；结束发一条系统通知。
- **剪贴板**：可选开关「开启剪贴板静默监听」（默认开）。仅当钉钉处于前台时解析 `NSPasteboard` 里多选复制出来的聊天文本（这条通道不依赖屏幕/AX，作为补充）。

同一条消息无论被采到几次，都按 `SHA-256(sender|msgTime|content)` 取前 16 位作为 `contentHash` 去重，跨批次也不会重复入库。

### 3.2 找窗口与坐标对齐

- 用 ScreenCaptureKit 的 `SCShareableContent` 找到 `bundleIdentifier` 含 `dingtalk`、且宽 > 600、高 > 400 的窗口，取它的 `SCWindow.frame`（全局左上原点坐标）。
- AX 快通道的「消息区矩形」和 OCR 的「裁切区」都以**同一个窗口 frame** 计算：`layout(for:settings:preferredWindowFrame:)` 优先用刚拿到的 `SCWindow.frame`；取不到时才用 AX 窗口里**面积最大**的那一个（避开小浮窗/隐藏辅助窗）。
- 基于 frame 按比例推出三个区域：会话栏（左侧，宽度比例默认 22%，可调 12%~45%）、顶部标题栏（默认 64pt，可调 28~160）、消息区（剩下的右侧大块）。会话识别只在会话栏里找文本，消息读取只在消息区里找，点击/滚动坐标也都换算到这块。

### 3.3 读聊天文字的两条通道

| 通道 | 实现 | 特点 |
|---|---|---|
| **快通道 AX** | `AXUIElementCopyAttributeValue` 递归遍历钉钉进程的辅助功能树，收集 `AXStaticText` 且中心点落在消息区矩形里的文本 | 毫秒级、零错字、不截屏；需要用户授予「辅助功能」权限。**节点数 ≥ 3 才认为通道可用**（`readMessageBlocksViaAX`），否则回退 OCR |
| **兜底通道 OCR** | `SCScreenshotManager.captureImage` 内存截图（不落盘）→ `VNRecognizeTextRequest`（accurate 模式，zh-Hans + en-US） | 不怕钉钉不暴露 AX；文字是"看"出来的，可能受清晰度影响 |

两条通道输出同一种结构 `OCRBlock{ text, rect }`，之后走完全相同的版面解析，所以切换通道对下游透明。「OCR 校准」页的「单帧识别诊断」会显示：文字块数、文本行数、日期分隔条、消息条数、**AX 文本节点数**——一眼看出你这台机器的钉钉走的是哪条路。

### 3.4 版面还原（从一堆文字块到一条条消息）

`VisionOCRService.parseFrame` → `DingTalkTextParser.parseFrame`：

1. **按坐标分行**：同一高度上的文字块合成一行，按 x 排序；气泡内多行合并为同一段。
2. **识别发送人/时间**：行内出现 `HH:mm` 之类的时间戳作为消息起点切分；识别顶部群名（可选）。
3. **日期分隔条**：识别「2026年12月21日」「星期一」这类分隔条，用作时间上界/下界判断：
   - 遇到**晚于结束日期**的消息 → 上方过滤（不计入）；
   - 遇到**早于开始日期**的日期分隔条 → `hitLowerBoundary`，本会话立即停止继续滚动（省时间）。
4. **2-gram Dice 模糊去重**：相邻帧因为滚动重叠会有重复气泡，用字符 2-gram 集合的 Dice 系数 > 0.85 判重，避免同一句话多次入库。
5. 输出 `ParsedChatItem{sender, msgTime, content}` → 包装成 `ChatMessage`（带 `contentHash`）→ 写入素材库。

### 3.5 滚动采集循环与保护

`captureCurrentSession` 逐屏循环（最多 `defaultMaxPages` 屏，默认 12）：

- **读一屏 → 解析 → 本屏有新 contentHash 就入库并重置计数**；本屏全部是见过的 hash（滚轮没生效 / 已到顶回弹）→ `unchangedPages += 1`。
- **熔断**：连续 3 屏无新增内容 → 结束并回报「连续 3 屏无新增内容，已提前结束」。
- **鼠标急停**：循环开始记一下鼠标位置；每屏前如果鼠标位移 > 120px，说明你在用电脑 → 立刻中止并回报「检测到鼠标操作，已自动让出控制权」。
- 每屏翻滚后等 300ms 再读；切换会话后等 450ms；整个流程靠 `Task` 执行，工作台「停止采集」能中途取消。
- 钉钉窗口与系统交互（AX、CGEvent、截图、滚屏、点击）全部收口在 **主线程（`@MainActor`）**，避免跨线程访问窗口导致的不确定行为；sleep 是挂起点会让出主线程，界面不会卡死。

### 3.6 本地过滤：两级漏斗与打分规则

第一级本地规则（`DingWeeklyCore.MessageEvaluator.evaluate`，App 和 MCP 共用，**只有一份实现**）：

| 条件 | 分值 | 备注 |
|---|---|---|
| 人工覆盖 `manualOverride=true / false` | +100 / −100 | 直接决定相关性，不参与后续改写 |
| 所属群被整群排除 | −100 | 上下文扩展也不能把它拉回 |
| 我自己的发言（`myNames` 任一命中发送人） | +40 | 命中「本人发言」 |
| 重点联系人（`vipContacts`） | +20 | |
| 内容命中任一业务关键词（`keywords`） | +25 | |
| 内容命中任一忽略词（`ignoreWords`） | −45 | 打个/早安/红包之类 |
| 内容长度 < 3 | −10 | |
| 「仅保留本人发言」模式且非本人 | −100 | 可选项 |

- 阈值：**总分 ≥ 20 判为相关**。
- **上下文扩展**：相关消息的前 `ctxBefore` 条（默认 2）与后 `ctxAfter` 条（默认 3）也标为相关，但跳过"人工排除"和"被排除群"的消息。
- 第二级：在界面上逐条人工保留/排除（点消息旁边的标记），并对整个群「排除」。

### 3.7 生成周报的两条路径

**路径 A：配了云端 API Key（SSE 流式）**

- 设置里选 OpenAI 兼容服务商（Gemini / DeepSeek / 通义千问 / OpenAI / 自定义 Base URL），Key 只存 macOS Keychain。
- 发送前：把相关消息拼成 `[群] 发送人 时间：内容` 的文本，按相关性分数从高到低挑选放入 18000 字预算（超长时优先保高分、再按时间顺序排；单条超长截断并保留最高分一条），按需脱敏（手机号→`[手机号]`、邮箱→`[邮箱]`、敏感词→`[已脱敏]`）。
- 请求：`POST {base}/chat/completions`（Base URL 末尾自动补全），`stream: true`：
  - 返回 `text/event-stream`：逐行解析 `data:` 帧，取 `delta.content`（兼容 `message.content`），`[DONE]` 结束；
  - 网关忽略 `stream` 直接返回 JSON：自动按普通响应解析，整段通过同一条 `onDelta` 刷到界面；
  - 429/5xx 或网络瞬断：退避 1s、2s 重试，最多 3 次；已经显示过增量后再断流**不重试**，直接保留前文并提示中断原因。
- 界面：`WorkStore` 每 80ms 或遇到换行把缓冲的增量写入 `latestReport` / `retrospectiveText`，用户能看到正文一段段往外长；失败保留已生成部分（状态栏「生成中断，已保留已生成的部分内容」）。
- 三套周报风格（按项目/专题归类、向上汇报版、极简条列版），四套复盘模板（月度/季度/多月/年度）。

**路径 B：没有 API Key —— WorkBuddy 写周报**

1. App 点「生成周报」：不调用任何外部模型，直接生成一个带占位提示的正文骨架，把本周素材（正文 + 完整聊天附录）归档到 `…/2026/2026-W52.md`，状态栏提示「素材已归档，等待 WorkBuddy 撰写正文」。
2. WorkBuddy 通过本机 MCP 服务 `dingweekly-mcp`（stdio，不联网）执行两个工具：
   - `list_pending`：读 `store.json`，用与 App 相同的打分规则筛出相关消息（脱敏规则也相同），告诉你本周素材；
   - `save_report`：把 WorkBuddy 生成的正文写回该周归档（保留 YAML frontmatter 和「## 聊天附录」；改写前把原文件备份成 `.md.bak`；归档不存在时会新建并按素材库推断 `groups`）。
3. App 每 4 秒读一次归档目录的「文件数 + 最新 mtime」指纹，发现变化就 `reloadArchives()`；如果变的是当前打开的周报，还把新正文同步到「周报草稿」卡片并提示「已同步外部写入的周报正文」。

这样**没有第三方 API Key 也能完成全流程**，模型由 WorkBuddy 提供。

### 3.8 归档与复盘

- 归档路径：`~/Documents/DingWeeklyArchive/<年份>/<YYYY-Www>.md`（年目录可关；根路径可在设置改）。
- 文件结构：

```markdown
---
week: 2026-W52
date_range: 2026-12-21 ~ 2026-12-27
generated_at: 2026-12-25 18:30
groups: ["产品评审群", "项目A对接群"]
---

# 周报 2026-W52（2026-12-21 ~ 2026-12-27）

（周报正文 Markdown）

---

## 聊天附录

### 产品评审群
- 2026-12-22 10:00 张三：……
```

- 「历史复盘」页扫描所有归档，**只取正文、剥掉 YAML 和聊天附录**（页面上能看到「省 X 字」），按所选周份/月份合并后交给生成器。
- 「周报草稿」可直接编辑并「回写归档」（`ArchiveService.updateReportBody` 只替换正文部分，frontmatter 与附录原样保留）。

### 3.9 持久化与容错

- 素材库与设置：`~/Library/Application Support/DingWeekly/store.json`（`settings` + `messages` + `latestReport` + `excludedGroups`），原子写（`.atomic`）。
- 备份：写盘前如果距上次备份超过 300 秒，把旧文件拷成 `store.json.bak`（控制磁盘 I/O，低配机友好）。
- 启动读取：主文件损坏 → 改名为 `store.json.corrupt-<时间戳>` 隔离，尝试从 `.bak` 恢复并在状态栏提示；主文件缺失但存在 `.bak` 也会尝试恢复。
- 归档目录不做全量重扫：每 4 秒只读目录元数据算指纹，变了才 reload 列表。

---

## 4. 数据放在哪

| 内容 | 位置 | 说明 |
|---|---|---|
| 素材库 + 设置 + 最近周报正文 | `~/Library/Application Support/DingWeekly/store.json` | 含 `store.json.bak` 与可能的 `store.json.corrupt-*` |
| 周报归档 | `~/Documents/DingWeeklyArchive/YYYY/YYYY-Www.md`（可改） | 可配置是否按年分目录 |
| 归档改写备份 | 同目录 `YYYY-Www.md.bak` | 每次 `save_report` 改写前覆盖写入 |
| 云端 API Key | macOS 登录钥匙串（service `com.dingweekly.apikey`） | 不写进任何 JSON |
| 截图 | **无**（仅内存 `CGImage`） | 不落盘、不上传 |
| MCP 服务可执行文件 | `<工程>/mcp-server/bin/dingweekly-mcp` | WorkBuddy 配置里的 `command` 指向它 |

---

## 5. 隐私与合规

- 纯本地视觉/辅助功能读取**屏幕上本来就可见**的文字；不碰钉钉数据库、不碰钉钉网络协议。
- 截图只在内存中做 OCR 后释放；只有文本会参与后续处理。
- 只有「你点了生成」或「你开了定时」时才会采集；自动翻屏时鼠标一动（>120px）就立刻停止。
- 上传云端的内容是**本地过滤后的相关文本**；脱敏开关默认关闭、由你决定是否开启（开启后手机号、邮箱、敏感词在发走前替换成占位符；归档附录可选择同样脱敏）。
- 无 Key 模式下全程零外发（MCP 只在本机读写文件）。

---

## 6. APP 使用说明

### 6.1 安装

1. 下载 `DingWeekly.dmg`（本地产物在工作区根目录；GitHub Releases 页也有每次 CI 构建的 `build-N` 资产）。
2. 双击挂载，把「钉钉周报 / DingWeekly」拖进「应用程序」。
3. 首次打开若被 Gatekeeper 拦下：系统设置 → 隐私与安全性 → 仍要打开。
4. 可选但推荐：在源码目录执行 `bash scripts/setup_signing_cert.sh` 生成固定自签名证书「DingWeekly Dev」。之后重打包重装不会再被系统当成新 App，**屏幕录制/辅助功能授权不用反复给**。

### 6.2 首次授权（必须）

打开 App 会引导两项权限，点按钮直接跳到对应的系统设置页面，把「钉钉周报」开关打开：

| 权限 | 用途 |
|---|---|
| **屏幕录制** | 纯内存截屏 + 离线 OCR；也是读取窗口列表（ScreenCaptureKit）的前提 |
| **辅助功能** | 读钉钉辅助功能树文字、自动点会话、模拟滚轮 |

两项都打开后按提示「重新启动应用」。

### 6.3 界面导览

**工作台窗口**（顶部标题「钉钉周报工作台」）：

- 右上角：`全自动采集`（运行中变 `停止采集`）、齿轮进设置。
- 页签：**工作台 / 历史复盘 / OCR 校准**。
- 工作台三栏：
  - 左：**会话**列表（群名、相关/总数、排除按钮）——用来整群排除水群；
  - 中：**消息素材**（每条带相关标记，可逐条手动保留/恢复自动）；
  - 右：**周报草稿**（风格下拉 + 生成周报 + 可编辑正文 + 回写归档）。

**菜单栏**（屏幕右上角状态区图标）：全自动采集本周 / 单帧识别诊断 / 生成周报 / 打开工作台 / 偏好设置 / 系统权限设置 / 退出。不开主窗口也能一键采集。

**OCR 校准页**：`单帧识别诊断` 按钮——截当前钉钉窗口一帧并本地识别，显示文字块/文本行/日期分隔/消息条数、**AX 文本节点数**，以及识别出的气泡坐标框和原图预览（仅内存）。用来判断本机钉钉走 AX 还是 OCR、以及消息区裁切比例是否合适。

**设置页**（按分组）：

| 分组 | 关键项 |
|---|---|
| 身份与过滤 | 我的姓名、重点联系人、业务关键词、忽略词、忽略会话名单、上下文条数 |
| 采集与日期 | 采集模式（指定起止日期 / 最近 N 天）、开始/结束日期、翻页方向、最大翻页数、消息区裁切（左侧会话栏占比、顶部栏高度）、日期截停、自动识别群名 |
| 全自动寻窗与巡检 | 自动巡检最近会话、每次最多会话数、仅保留本人发言 |
| 剪贴板 | 开启剪贴板监听、仅钉钉前台时解析 |
| 定时任务 | 开启定时、执行时间、工作日、指定群、解锁补采、上次执行日期 |
| 本地归档 | 生成周报时自动归档、归档目录、按年分目录、包含聊天附录、附录同样脱敏 |
| 脱敏 | 上传前自动脱敏开关、敏感词 |
| 云端 AI | API 服务商 / Base URL / 模型 / API Key（保存在 Keychain）/ 保存 / 删除 |

### 6.4 典型日常流程（有 API Key）

1. 首次：设置 → 身份与过滤填「我的姓名」；云端 AI 选服务商、填 Key；采集与日期选「指定起止日期」（本周一 ~ 今天）。
2. 工作台点「全自动采集」→ 状态栏逐屏显示进度（第几屏、已采条数、会话进度）；看到鼠标/想打断就动一下鼠标，会自动让出控制权。
3. 左栏排除水群，中栏抽查几条相关内容；右栏选风格点「生成周报」，正文流式出现。
4. 需要改稿直接改，点「回写归档」保存；原文会留在归档里。
5. 月底/季度末：历史复盘页勾选周报，选复盘范围，「生成复盘」。

### 6.5 无 API Key 模式（用 WorkBuddy 写周报）

1. 在 WorkBuddy 的连接器管理页找到 `dingweekly`（`~/.workbuddy/mcp.json` 里已配置好，`command` 指向 `mcp-server/bin/dingweekly-mcp`），点一次「**信任**」。
2. 在 App 里按上面流程采集，点「生成周报」——此时只归档素材骨架。
3. 对 WorkBuddy 说一句，例如：
   > 先用 dingweekly 的 list_pending 看这周素材（给我去掉打卡/水群），再帮我写周报：按项目归类，写「本周完成 / 推进中 / 下周计划 / 风险与阻塞」，最后用 save_report 写回本周（2026-W52）。
4. WorkBuddy 调 `list_pending` → 读素材；生成正文后调 `save_report` → 写入归档。
5. 几秒内 App 自动刷新出正文（「已同步外部写入的周报正文」）。
6. 复盘同理：对 WorkBuddy 说「用 get_range 读 2026-W48~W52 的周报，写一份 12 月复盘，再用 save_report 写回」——写回哪一周由 `week_key` 指定。

### 6.6 常见问题排查

| 现象 | 原因与处理 |
|---|---|
| 单帧诊断里 AX 节点数是 0 | 本机钉钉没暴露辅助功能文本，会自动走 OCR 兜底；确认屏幕录制权限已开、钉钉窗口未被最小化 |
| 识别不全/把会话列表读进来 | 「设置 → 采集与日期 → 消息区裁切」调「左侧会话栏占比」与「顶部栏高度」；用 OCR 校准页预览红框核对 |
| 自动采集没翻页就结束 | 看状态栏是否提示「检测到鼠标操作」或「连续 3 屏无新增内容」；前者是鼠标急停保护，后者是到顶或滚轮未生效 |
| 锁屏没执行定时采集 | 正常：定时点锁屏会记下来，下次解锁自动补采（保持「定时点锁屏时，下次解锁自动补采」开启） |
| 点生成周报只显示占位提示 | 没配 API Key，属于"无 Key 模式"，按 6.5 让 WorkBuddy 写回即可 |
| 重装后提示要重新授权 | 用的是 Ad-hoc 签名。跑一次 `scripts/setup_signing_cert.sh` 生成固定证书后再打包 |
| 云端生成报 401/429/5xx | 401 看 Key 是否填对/服务商是否选对；429/5xx 会自动退避重试 3 次，仍失败会显示服务端返回的 detail |
| WorkBuddy 里看不到 dingweekly 工具 | 在连接器管理页确认已点「信任」；确认 `mcp.json` 中 `command` 路径存在且可执行 |

---

## 7. MCP 工具速查（dingweekly-mcp）

| 工具 | 作用 | 主要参数 |
|---|---|---|
| `list_weeks` | 列出本地归档周报（周次、日期范围、涉及群、字数） | — |
| `get_week` | 取某一周正文（可选是否含聊天附录） | `week_key`、`include_appendix` |
| `search_archive` | 归档全文子串检索（可限定群/日期） | `query`、`group`、`from`/`to` |
| `get_range` | 合并多周正文，用于复盘 | `from_week`/`to_week` 或 `weeks` |
| `list_pending` | 读素材库并按本地规则返回待成文素材（脱敏同 App） | `relevant_only`、`limit`、`group`、`from`/`to` |
| `save_report` | 写回周报正文（保留 frontmatter 与附录、写 `.md.bak`、可新建） | `week_key`、`report`、`create_if_missing` |

- 纯 stdio、零网络请求、零第三方依赖；环境变量 `DINGWEEKLY_ARCHIVE_DIR`、`DINGWEEKLY_STORE_PATH` 可覆盖数据位置（便于测试）。
- 底层直接复用 `DingWeeklyCore` 的 `PersistedPayload`、`MessageEvaluator`、`TextDesensitizer`，与 App 行为一致。

---

## 8. 代码地图

| 路径 | 职责 |
|---|---|
| `Sources/DingWeeklyCore/WorkModels.swift` | 共享模型：`ChatMessage`（容错解码）、`AppSettings`、`PersistedPayload`、`ArchivedWeekFile`、枚举与提示词模板 |
| `Sources/DingWeeklyCore/MessageEvaluator.swift` | 相关性打分、上下文扩展、`contentHash`、群汇总 |
| `Sources/DingWeeklyCore/TextDesensitizer.swift` | 手机号/邮箱/敏感词脱敏 |
| `Sources/DingWeekly/Services/DingTalkAutoCrawler.swift` | `@MainActor` 采集总控：寻窗、会话巡检、滚屏、AX 读取、急停/熔断 |
| `Sources/DingWeekly/Services/VisionOCRService.swift` | `@MainActor` 内存截图 + Vision OCR + 单帧解析 + 2-gram 去重 |
| `Sources/DingWeekly/Services/DingTalkTextParser.swift` / `DateDividerParser.swift` | 坐标分行的版面解析、群名/日期分隔条识别、时间窗口计算 |
| `Sources/DingWeekly/Services/CloudAIService.swift` | Keychain、端点归一化、非流式 + SSE 流式对话、重试、脱敏转发 |
| `Sources/DingWeekly/Services/ArchiveService.swift` | 归档写入/读取/更新正文 |
| `Sources/DingWeekly/Services/WorkStore.swift` | `@MainActor @Observable` 全局状态：持久化与恢复、采集编排、流式节流、归档 4s 轮询 |
| `Sources/DingWeekly/Services/ScheduleManager.swift` | 定时、防休眠、解锁补采、通知 |
| `Sources/DingWeekly/Services/ClipboardWatcher.swift` | 剪贴板监听 |
| `Sources/DingWeekly/Views/*` | 工作台 / 复盘 / OCR 校准 / 设置 / 菜单栏 / 权限引导 / 设计系统 |
| `mcp-server/` | 独立 SPM 包 `dingweekly-mcp`，依赖根包 `DingWeeklyCore` |
| `scripts/build_dmg.sh` | Release 构建 → 组装 .app → 生成图标 → 签名 → 打 DMG |
| `.github/workflows/build-dmg.yml` | 推送 main 自动构建并发布 Release 资产 |

---

## 9. 已知边界

- 只认屏幕上可见的文字：图片里的复杂内容、语音、未展开的合并转发、附件正文不会自动读取。
- 钉钉大版本改版可能改变会话栏宽度/布局，用「OCR 校准」调裁切比例。
- 锁屏/合盖期间 macOS 禁止截屏与全局键盘鼠标事件，依赖防休眠与解锁补采。
- 云端路径依赖服务商兼容 OpenAI Chat Completions 协议；不支持流式的网关会自动回退一次性返回（仍可用）。
- 未做代码签名公证与 Sparkle 自动更新：从 GitHub Releases 手动下载 DMG 安装。

---

*文档基于当前源码（提交 `3b8a9b1`：DingWeeklyCore 抽取 + SSE 流式 + 采集并发收口与窗口对齐）整理，2026-12-31。*
