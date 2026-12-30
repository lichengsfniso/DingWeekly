# DingWeekly 产品功能规划表（PRD & Roadmap）

## 一、产品背景与核心原则

- 场景痛点：企业关闭钉钉 CLI（dws），无法通过官方接口或 Agent 直接拉取聊天记录写周报；复制与转发同样受限，只能视觉抓取。
- 合规与隐私原则：
  - 严禁逆向/解密钉钉本地 SQLite 数据库，不触发企业终端安全审计。
  - 纯内存视觉处理：截图通过 ScreenCaptureKit 在内存中完成 Apple Vision 离线 OCR 后立即释放，零临时图片落盘。
  - 本地两级过滤：先在本地剔除水群和无关内容，再将相关文本发送给云端 AI；上传前脱敏（手机号、邮箱、自定义敏感词）按用户决定默认关闭、保留可选开关；API Key 仅加密存于 macOS Keychain。

## 二、功能模块规划总表

| 编号 | 模块 | 核心能力 | 对应文件 | 状态 |
|---|---|---|---|---|
| M1 | 剪贴板静默监听 | 轮询 NSPasteboard.changeCount，仅钉钉前台时解析多选复制文本并 SHA-256 去重 | `Services/ClipboardWatcher.swift` | 已补齐源码 |
| M2 | 双通道文本采集 | 优先 AX 文本树直读（毫秒级、零错字），读不到自动回退内存截屏 + Apple Vision 中文 OCR；消息区按比例裁切去除会话栏；按坐标分行、识别群名与日期分隔条；2-gram Dice 去重；上界过滤与下界截停 | `Services/VisionOCRService.swift`、`Services/DateDividerParser.swift`、`Services/DingTalkTextParser.swift` | 已补齐源码，待实机校准 |
| M3 | 全自动寻窗巡检 | 查找/启动并激活钉钉；按会话栏区域过滤 AX 文本识别最近会话（按 y 排序）；CGEvent 平滑滚动（坐标统一为左上原点）；鼠标急停保护；支持仅保留本人发言 | `Services/DingTalkAutoCrawler.swift` | 已补齐源码，待实机校准 |
| M4 | 定时任务与防打扰 | 工作日定时；防休眠（caffeinate）；键鼠活跃顺延；锁屏待补采、解锁自动补跑；完成通知 | `Services/ScheduleManager.swift` | 已补齐源码 |
| M5 | 相关性两级漏斗与脱敏 | 本人发言 / 重点联系人 / 业务关键词 / 上下文窗口 / 水群噪声过滤；整群排除与人工覆盖 | `Services/WorkStore.swift`、`Services/MessageEvaluator.swift`、`Models/WorkModels.swift` | 已补齐源码 |
| M6 | 云端 AI 总结引擎 | OpenAI 兼容协议（Gemini / DeepSeek / 通义千问 / OpenAI / 自定义）；3 套周报风格；4 套复盘模板 | `Services/CloudAIService.swift` | 已补齐源码 |
| M7 | 本地 Markdown 归档 | ISO 8601 年份/周次（如 `2026/2026-W52.md`），含 YAML Frontmatter、周报正文与按群分组的聊天附录 | `Services/ArchiveService.swift` | 已补齐源码 |
| M8 | 跨周期历史复盘 | 递归扫描归档，剥离 YAML 与聊天附录；全年 / Q1~Q4 / 上下半年 / 月份多选；按项目主线聚合 | `Views/RetrospectiveView.swift`、`Services/ArchiveService.swift` | 已补齐源码 |
| M9 | 原生 macOS UI | 标准 App（启动台 / Dock 可见，显示名「钉钉周报」，附菜单栏快捷入口）；三栏工作台；极简白底 + 品牌绿 `#00A859`；动态语义色板兼容深浅色 | `Views/DesignSystem.swift`、`Views/MainWorkspaceView.swift`、`Views/MenuBarView.swift`、`Views/MarkdownReportView.swift`、`Views/SettingsView.swift` | 已补齐源码 |
| M10 | 工程构建与 DMG 打包 | SwiftPM + `scripts/build_dmg.sh` 自动化构建 Release、由 `Assets/AppIcon.png` 合成 `.icns`、组装 `.app`、签名、打包 `.dmg`；`一键编译生成DMG.command` 自动安装到 `/Applications` | `Package.swift`、`Info.plist`、`Assets/AppIcon.png`、`scripts/build_dmg.sh`、`一键编译生成DMG.command` | 待本机实测排错 |

## 三、已知的 macOS 系统与产品边界

- 锁屏/合盖限制：macOS 禁止在锁屏或合盖休眠期间截屏与发送全局 CGEvent，必须依赖「防休眠 + 解锁自动补采」机制。
- 鼠标急停保护：自动滚屏期间检测到鼠标偏移超过 120px 会立即中止，防止与用户抢占光标。
- 非文字内容边界：Apple Vision OCR 仅识别屏幕上可见文字气泡，图片内复杂信息、语音消息、未展开的合并转发和附件文件内容不会被自动展开读取。
- 钉钉 UI 变动适配：`DingTalkAutoCrawler` 依赖 AX 树与窗口布局推算会话栏与消息区边界；如钉钉大版本改版导致布局变化，需通过「OCR 校准」预览微调。

## 四、后续增强方向（来自原交接提示词）

1. 云端 AI 流式输出（SSE，`URLSession.bytes(for:)`）与中途取消。
2. 钉钉自动寻窗鲁棒性增强与「调试预览」红框坐标微调。
3. `SMAppService.mainApp` 开机自启开关与全局快捷键（如 Cmd+Shift+D）。
4. 工作台与复盘页直接编辑 Markdown 并回写归档文件（回写能力已实现，编辑体验可继续打磨）。
5. 在真实 macOS 上跑通 `swift build -c release` 与 `./scripts/build_dmg.sh`，解决所有编译器/Sendable 报错。
