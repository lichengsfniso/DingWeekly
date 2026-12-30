# 交给下一个 Coding Agent 的项目交接提示词

你可以把下面整段内容连同整个 DingWeekly 文件夹一起交给 Cursor / Claude Code / Codex / WorkBuddy 等本地 Agent：

---

你现在接手的是一个 macOS 14+ 原生 SwiftUI 应用项目 `DingWeekly`（完整目录已提供，启动台 / Dock 可见，中文显示名「钉钉周报」，并保留菜单栏快捷入口；`Info.plist` 的 `LSUIElement` 必须为 `false`，`Assets/AppIcon.png` 必须存在）。
请先通读根目录的 `README.md` 和 `PRODUCT_SPEC_AND_ROADMAP.md`，了解全部功能规划、架构设计与已知边界。

### 第一阶段任务（最高优先级：编译通过并打通 DMG 打包）
1. 在当前 macOS 环境下运行 `swift build -c release`，排查并修复所有 Swift 编译器报错或严格并发（Sendable / MainActor）警告，确保 0 error 通过编译。
2. 检查并执行 `./scripts/build_dmg.sh`，生成可直接双击拖拽安装的 `dist/DingWeekly.dmg`，并验证 `.app` 启动后菜单栏图标、工作台窗口、偏好设置窗口均可正常打开且无崩溃。

### 第二阶段任务（核心功能校准，按优先级顺序推进）
1. **钉钉实机校准（先确认 AX 快通道）**：打开工作台「OCR 校准」页，用「单帧识别诊断」查看识别结果、气泡坐标框与 **AX 文本节点数量**。若 AX 节点 > 0，自动采集会优先直读消息文本（毫秒级、零错字）；若为 0 则回退截图 OCR，此时需按实际 UI 在「设置 → 采集与日期 → 消息区裁切」调整左侧会话栏占比与顶部栏高度，并校准 `DingTalkTextParser.swift` 的日期分隔条与消息行正则。
2. **自定义起止日期区间采集**：已实现 `CaptureMode` 双模式（最近 N 天 / 指定起止日期）与 `DateDividerParser.effectiveWindow`，请在真机验证上界过滤与下界截停是否精准。
3. **云端 AI 流式输出（SSE）**：将 `CloudAIService.swift` 升级为 `URLSession.bytes(for:)` 流式接收，实时逐字渲染并支持中途取消。
4. **实用增强**：设置页增加 `SMAppService.mainApp` 开机自启开关与全局快捷键；打磨深浅色自适应与设置页视觉一致性。

### 约束条件
- 保持零第三方重型依赖（纯 Apple 原生框架：SwiftUI、AppKit、ScreenCaptureKit、Vision、Security、UserNotifications）。
- 严格遵守隐私与合规底线：不读取/解密钉钉本地数据库，不将截屏图片落盘或上传云端，仅上传经过本地过滤的文本（脱敏可选，默认关闭）。
- 每完成一个阶段，务必在本机重新跑通 `swift build -c release` 和 `./scripts/build_dmg.sh` 并汇报实测结果。
