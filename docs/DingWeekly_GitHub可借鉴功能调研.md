# DingWeekly × GitHub 公开项目：可借鉴 / 可替换功能调研

调研时间：2026-12-31　核验方式：GitHub REST API 读取仓库元数据（星标/语言/许可证/最近提交），并实读 screenpipe、meetily、minutes、guaguaguaxia/weekly_report 的 README 与 DingWeekly 源码（WorkModels / MessageEvaluator / CloudAIService / MarkdownReportView / PRODUCT_SPEC）。
说明：星标为核验当日数值；未见 README 全文的小仓库只作线索，不作推荐依赖。

---

## 0. 一句话结论

**采集层不用换，换的是"用起来"的那一半。**
DingWeekly 的 M1–M5（剪贴板监听 → AX 文本树 + 内存 OCR 双通道 → 全自动寻窗巡检 → 定时补采 → 相关性漏斗）在 GitHub 上找不到同类的"钉钉定向采集"开源实现，这是它的护城河；短板集中在 **归档资产的可检索性、脱敏粒度、生成结果的可信度与可观测性**，这三块恰好有成熟项目可以直接抄。

---

## 1. 可以「替换 / 直接接入」的

| 优先级 | DingWeekly 现状 | 替换为 / 接入 | 依据项目 | 为什么值得换 |
|---|---|---|---|---|
| **P0** | 归档只是本地 Markdown 文件（`~/Documents/DingWeeklyArchive/2026/2026-W52.md`），只有 App 自己读得到 | 增加**只读本地 MCP 服务**（stdio）：`search_archive` / `get_week` / `list_weeks` / `list_groups` / `aggregate(range)` | `silverstein/minutes`（1.7k★ MIT，记录落 `~/meetings/*.md` + 提供 `minutes-mcp` 给 Claude Code / Codex / Cursor 查历史）、`screenpipe/screenpipe`（22.9k★，同样本地存储 + MCP 暴露） | 零云端、零新隐私面（只读本地文件），把"周报归档"升级成任何 Agent 可调用的**工作记忆**；约 300–500 行 Swift/Node 单文件即可 |
| **P1** | `CloudAIService.chat` 用 `URLSession.shared.data(for:)` 一次性等 120s，失败直接抛错 | 改为 **SSE 流式** `URLSession.bytes(for:)`，逐 token 渲染 + 中途取消 + 超时重试退避 | 自研（Roadmap 第 1 条已列）；协议参考 OpenAI 兼容流式格式 | 长文周报首字延迟从"十几秒空白"降到 1 秒级，体验差别最大的一处改动，且不引入任何依赖 |
| **P1** | 五家云端 API 都必须填 Key | ~~加 Ollama / MLX 本地模型~~ **已按你的硬件条件否决**（见 §6），保留云端 + 自定义兼容接口即可 | `ollama/ollama`、`mlx-swift-examples`、`meetily` | 本机磁盘与性能不足以承载 4bit 量化模型（通常还需 5–8GB 磁盘与 8–16GB 统一内存常驻），不做 |
| **P2** | 纸面预览用 `AttributedString(markdown:)`，表格/引用/代码块样式弱 | 换更完整的 Markdown 渲染（`gonzalezreal/swift-markdown-ui` 3.9k★ 已进入维护模式，新项目迁到 Textual；亦可继续自研轻量表格渲染） | swift-markdown-ui / Textual | 周报里一出现表格就掉版，是当前最容易被感知的"不够精致" |

---

## 2. 值得「借鉴功能设计」的（不改产品形态，只抄做法）

### ① 引用溯源 + 多利益相关者版本（来自 `chenyujia1024/weekly-report-generator`，MIT）
它的卖点是"去重分类、脱敏、按利益相关者出多版本、每条结论可追溯"。
DingWeekly 现在只在 system prompt 里写"不要编造"，但输出**没有任何锚点**，用户无法核对。
- 做法：让模型输出 JSON（每条 bullet 带 `source_ids`），程序端映射回 `ChatMessage.id`，纸面预览每条后面挂 `[1][2]`，点击定位到中栏原始消息。
- 多版本：同一批素材一次生成「向上汇报版 / 团队同步版 / 客户版」，缓存共用素材，成本几乎只多一次调用。
- 解析要写宽松兜底（小模型 JSON 不稳时回退纯文本），这个坑提前留好。

### ② 脱敏从"正则替换"升级为"可预览、可回填的遮蔽引擎"（来自 `screenpipe/screenleak` 与 screenpipe 的 redact 思路）
现状：只处理手机号、邮箱、自定义敏感词，且 `enableDesensitize` 默认关，替换后模型看到的是 `[手机号]`，信息不可逆。
- 规则扩充：身份证、银行卡、工号、URL、`sk-`/`AKIA` 类密钥、@提及；中文人名用 `NLTagger` 分词 + 联系人群比对。
- 占位符回填：本地维护 `[手机号_1] ↔ 原值` 映射，请求返回后把报告里的占位符换回真值——既遮蔽又**不丢信息**。
- 上传前给一行透明提示：「本次将发送 18,432 字符，已遮蔽 37 处（查看差异）」。默认仍可保持关闭，但要让用户知道开关在哪。

### ③ 采集流水线的省电与稳定性（来自 screenpipe 的 capture 设计）
DingWeekly 已有 2-gram Dice 文本去重，但 OCR/截屏调用本身仍是"固定节奏"。
- 帧级 dHash（8×8 灰度）判等：画面没变就跳过整帧 OCR；
- 滚动稳定检测：连续两帧差异低于阈值再 OCR，替代固定 sleep，弱网/卡顿机器上更准；
- 只 OCR 与上一帧的差异行。可省可观 CPU 与电量，也减少被钉钉检测到异常滚动的概率。

### ④ 提示词外置 + 模板库（来自 `guaguaguaxia/weekly_report` 3.2k★ 的极简交互，以及同类小项目）
- 把 `ReportStyle.promptGuidance`、`RetrospectiveScope.promptTemplate` 从 Swift 常量抽成 `~/Documents/DingWeeklyArchive/templates/*.md`，设置页可增删改；
- 加一个"**简版要点 → 完整周报**"入口（用户敲三五条要点，自动扩写成成稿），对"懒得整理聊天但有话想说"的场景是刚需；
- 支持公司固定模板（如"本周完成/推进中/下周计划/风险"换成"OKR 对齐/数据结果/复盘"）。

### ⑤ 本地语音消息转写（观察项，不建议进 v1）
`meetily`、`m-bain/whisperX`（27.3k★）、`faster-whisper` 证明了本地 STT 可行，但 DingWeekly 要转写钉钉语音只能录系统音频，隐私面显著扩大，与 PRD「纯内存视觉、零落盘」冲突。**结论：记录为已知边界即可，不引入。**

---

## 3. 工程化小件（Roadmap 第 3 条的正确出处）

| 需求 | 现成方案 | 备注 |
|---|---|---|
| 全局快捷键（Cmd+Shift+D 手动采一次） | `sindresorhus/KeyboardShortcuts` 2.7k★ MIT | 直接 SPM 引入，比手写 CGEvent tap 稳 |
| 开机自启 | `sindresorhus/LaunchAtLogin-Modern` 584★ MIT **或直接 `SMAppService.mainApp`** | 后者系统原生，无依赖，优先 |
| 自动更新 | `sparkle-project/Sparkle` 10.1k★ | **当前不可用**：ad-hoc 签名 + 无公证 + 无发布服务器；需先有 Developer ID 证书与 appcast，建议放到 v1 之后 |
| Action 自动出包 | 项目内 `.github/workflows/build-dmg.yml` 已就绪 | 排队问题属 CI 侧，与功能选型无关 |

---

## 4. 明确不采纳（合规红线）

`abbr530/dingtalk-exporter`（35★ MIT）、`idealistichacker/dingtalk-chat-exporter`、`Seroliya/dingtalk-exporter_dws` 这类"离线导出钉钉本地加密数据库"项目 **不能借**：直接违反 PRD 第 1 条（不逆向/不解密本地 SQLite、不触发企业终端审计）。只可借鉴它们的**归档导出格式**思路（JSON + 附件 + 全文检索），采集端一行都不碰。
同理，不要用 `screenpipe` 替换整体形态：它是"全天候录屏重建工作"，隐私面与常驻成本都是 DingWeekly 的几十倍；DingWeekly 的差异化恰恰是"只在钉钉窗口内、只在你指定的时间、只留筛选后的文本"。

---

## 5. 落地顺序建议

1. **MCP 只读服务**（P0，半天到一天，收益最高、风险最低）→ 让归档变成可检索记忆。**已完成最小可用版**，见 `mcp-server/`。
2. **流式输出 + 超时重试**（P1，半天）→ 体感提升最大。**这是当前剩余项里唯一该先做的**。
3. **引用溯源 JSON 输出**（P1，一到两天，含兜底解析）→ 解决"AI 写的我不敢交"。
4. **脱敏引擎升级（占位符回填 + 预览）**（P1，一到两天）→ 隐私叙事从"可选开关"变成"看得见的保护"。
5. **帧级去重/滚动稳定检测**（P2）、**提示词外置 + 要点扩写**（P2）、**Markdown 渲染升级**（P2）。

（原第 3 步「Ollama 本地预设」按下述约束取消。）

---

## 6. 按本机条件做的裁剪（2026-12-31 补充）

本机磁盘与性能不足以部署本地模型，因此：
- **取消** Ollama / MLX 本地推理相关的全部推荐，不再提"完全离线出周报"卖点；
- 生成仍走云端 API（Gemini / DeepSeek / 通义千问 / OpenAI / 自定义兼容接口），保留 Keychain 存 Key；
- 云端方案的带宽与算力成本由服务商承担，对低配机器友好；唯一要守住的是**上传前的本地过滤与脱敏**，这块反而更重要了；
- 其余 P0/P1/P2 项（MCP、流式、引用溯源、脱敏回填、帧级去重、提示词外置）均为纯本机轻量改动，不增加磁盘与算力负担。

---

## 7. 架构调整：没有第三方 API Key，改用 WorkBuddy 做 AI 引擎（2026-12-31 补充）

用户没有 Gemini / DeepSeek / 通义 / OpenAI 的 API Key，且硬件不适合本地模型，因此把「云端 AI 总结引擎（M6）」从"App 内直连"改为"**App 只做采集与归档，WorkBuddy 通过 MCP 读写做生成**"：

- `dingweekly-mcp` 新增两个工具：
  - `list_pending`：读取 `~/Library/Application Support/DingWeekly/store.json`，按与 App 相同的本地相关性规则（本人/重点联系人/关键词/忽略词/上下文扩展）筛选后输出素材；
  - `save_report`：把撰写好的正文写回归档（保留 frontmatter 与聊天附录、自动 `.md.bak` 备份；归档不存在时新建并从素材库推断 groups）。
- App 端（`WorkStore.generateReport` / `generateRetrospective`）：未配置 API Key 时不再报错，而是把本周素材归档成带占位正文的骨架（附完整聊天附录），状态栏提示"等待 WorkBuddy 撰写正文"；复盘页则提示改用 WorkBuddy + `get_range`。
- 已在本机重新编译打包：`DingWeekly.dmg`（1,181,140 字节，SHA-256 前缀 9304b076d2ae72a0），签名校验与 DMG 校验通过，进程启动存活。
- `~/.workbuddy/mcp.json` 已合并 `dingweekly` 条目（原文件备份 `~/.workbuddy/mcp.json.bak-20261231-015654`），需在连接器管理页点一次「信任」。
- 结论：**不需要任何模型 API Key 也能出周报**，且 App 内原有的云端五家 provider 保留，将来有 Key 时仍可切换使用。
