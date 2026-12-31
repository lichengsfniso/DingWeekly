# DingWeekly

macOS 14+ 原生 SwiftUI 应用（**启动台 / Dock 可见，中文名「钉钉周报」，同时提供菜单栏快捷入口**）：在**禁用钉钉 CLI / 复制转发**的企业环境下，通过纯视觉方式（ScreenCaptureKit + Apple Vision 离线 OCR）自动巡检钉钉聊天记录，本地过滤后交由云端 AI 生成周报与跨周期复盘。

## 合规与隐私底线

- 不读取、不解密钉钉本地 SQLite 数据库，不触发企业终端安全审计。
- 截图通过 ScreenCaptureKit 在内存中完成 OCR 后立即释放，**零临时图片落盘、不上传截图**。
- 本地过滤后仅把相关文本发送给云端 AI；脱敏（手机号、邮箱、自定义敏感词）作为可选开关，默认关闭；API Key 仅存 macOS Keychain，截图永不落盘或上传。
- 截图文字仅在用户主动开启或定时任务触发时采集；自动滚屏期间检测到鼠标偏移 > 120px 立即让出控制权。

## 在 MacBook 上编译与安装

环境要求：macOS 14.0+，已安装 Xcode 或 Command Line Tools（`xcode-select --install`）。

**「一键打包脚本」是什么**：它只是一个把 Swift 源码编译成可双击安装的 Mac 应用的辅助脚本，不是 app 的功能。你不需要看懂或改动它。

- **推荐（全自动安装）**：双击根目录的 `一键编译生成DMG.command`。它会自动编译、生成带图标的 `.app` 与 `.dmg`、**自动安装到 `/Applications` 并打开应用**，完成后在启动台或聚焦搜索（⌘ + 空格）里搜索「钉钉周报」即可找到。
- 仅编译测试：`swift build -c release`
- 仅生成安装包（不自动安装）：`./scripts/build_dmg.sh`，产物为 `dist/DingWeekly.dmg`，双击挂载后把 `DingWeekly.app` 拖入「应用程序」同样会出现在启动台。
- **可选（强烈建议做一次）**：在终端运行 `bash scripts/setup_signing_cert.sh` 生成固定自签名证书「DingWeekly Dev」。之后每次重新打包重装，系统都不会把应用当成新 App，**屏幕录制和辅助功能授权无需重复授予**（否则 ad-hoc 签名每次重装都会失效）。

> 若直接用 `swift run` 运行裸可执行文件，macOS 不允许非 `.app` bundle 调用 `UNUserNotificationCenter.current()`。工程已在 `ScheduleManager.swift` 中做了 `Bundle.main.bundleURL.pathExtension == "app"` 防护；测试通知与权限请使用打包后的 `.app`。

## 首次运行必开权限

打开「系统设置 → 隐私与安全性」，为 DingWeekly 开启：

- **屏幕录制**：纯内存截屏与 Apple Vision 离线 OCR
- **辅助功能**：自动切换会话、模拟平滑滚轮与定时巡检

## 使用流程

1. 首次打开工作台，在「设置 → 身份与过滤」填入**我的钉钉姓名**，在「采集与日期」选择**指定起止日期**（本周一 ~ 本周五）。
2. 在「设置 → 云端 AI」选择 Gemini / DeepSeek / 通义千问 / OpenAI / 自定义接口，填入 API Key（存 Keychain）。
3. 点击菜单栏「全自动采集本周」或工作台「全自动采集」：app 自动激活钉钉、巡检最近会话、逐屏滚动并**优先直读消息文本（AX 快通道，毫秒级、零错字）**，读不到时自动回退截图 + 本地 Vision OCR，按日期边界精准截停。
4. 在左侧排除水群、在中间逐条保留/排除，选周报风格后点「生成周报」。
5. 周报自动按 ISO 周归档到 `~/Documents/DingWeeklyArchive/<年份>/<YYYY-Www>.md`；「历史复盘」页可跨周、跨月、跨季度汇总。

### 识别通道说明

- **快通道（AX）**：通过 macOS 辅助功能树直接读取钉钉消息区文本，毫秒级、无错字、不截图；在「OCR 校准」页点「单帧识别诊断」会显示 AX 文本节点数量，可一键判断本机钉钉是否支持。
- **兜底通道（OCR）**：AX 读不到时自动回退 ScreenCaptureKit 单帧截图 + Apple Vision 中文 OCR（纯内存，不落盘）。
- **消息区裁切**：自动忽略左侧会话栏（默认 22%）与顶部标题栏（默认 64pt），可在「设置 → 采集与日期 → 消息区裁切」按钉钉版本微调。

## 已知边界

- 锁屏 / 合盖休眠期间 macOS 禁止截屏与全局 CGEvent，依赖「防休眠 + 解锁自动补采」。
- Vision OCR 只识别屏幕上可见文字；图片内复杂信息、语音、未展开的合并转发与附件内容不会自动读取。
- 钉钉大版本改版可能改变左侧栏宽度与布局，可在「OCR 校准」页用「单帧识别诊断」查看气泡坐标并微调。

## 当前状态

M1~M9 实现源码已齐备，并已在 macOS 14 / Swift 5.9（Command Line Tools）实测 `swift build -c release`、打包 DMG 与启动存活；GitHub Actions（`.github/workflows/build-dmg.yml`）每次推送 `main` 自动构建并发布 Release 资产：`https://github.com/lichengsfniso/DingWeekly/releases`（最新 build 见 Releases 页）。
实机 OCR / AX 坐标校准（「OCR 校准」页的「单帧识别诊断」）仍需按你的钉钉版本微调一次裁切比例。

## 项目结构

```
Package.swift            # DingWeeklyCore 库 + DingWeekly 可执行目标
Sources/DingWeeklyCore/  # 纯 Foundation 共享核心：模型、消息相关性打分、脱敏
Sources/DingWeekly/      # App 壳：SwiftUI + ScreenCaptureKit / Vision / AX 采集
mcp-server/              # 独立 SPM 包（依赖根目录的 DingWeeklyCore），产物 dingweekly-mcp
docs/                    # 调研、架构蓝图与代码审查记录
```

- `DingWeeklyCore` 让 App 与 `mcp-server` 共用同一份 `ChatMessage` / `AppSettings` / `PersistedPayload`、`MessageEvaluator` 打分与 `TextDesensitizer` 脱敏规则，避免两套实现漂移。
- `mcp-server` 是独立包，构建时通过 `path: ".."` 引用根目录的 `DingWeeklyCore`，因此需保持仓库目录结构完整。

## 无 API Key 模式：由 AI 助手通过本机 MCP 撰写周报

不配置任何云端模型 API Key 也能出周报：DingWeekly 只负责采集、筛选与归档，周报正文交给连接本机 MCP 的 AI 助手（如 WorkBuddy / Claude Code / Cursor）撰写。

- **MCP 服务**：见 [`mcp-server/README.md`](mcp-server/README.md)（`dingweekly-mcp`，Swift 编写、零第三方依赖，stdio 协议）。
  - 工具：`list_weeks` / `get_week` / `search_archive` / `get_range` / `list_pending` / `save_report`
  - `list_pending` 读取素材库 `~/Library/Application Support/DingWeekly/store.json` 并套用与 App 相同的相关性规则；
  - `save_report` 把正文写回归档（保留 YAML frontmatter 与聊天附录、自动 `.md.bak` 备份，归档不存在时新建）。
- **App 行为**：未配置 API Key 时点「生成周报」不再报错，而是把本周素材归档为骨架（正文为占位提示 + 完整聊天附录），状态栏提示等待外部撰写；归档目录每 4 秒轮询一次，外部写回后自动刷新列表与工作台正文。
- **配置了 API Key 时**：走 OpenAI 兼容接口的 **SSE 流式输出**（`stream: true`），周报/复盘正文逐段刷新到界面；网关忽略 `stream` 参数时自动回退为一次性 JSON 解析；429/5xx 与网络瞬断自动退避重试最多 3 次。
- 配置示例（`~/.workbuddy/mcp.json` 或 `~/.claude.json`）：
  ```json
  "dingweekly": {
    "command": "/绝对路径/mcp-server/.build/release/dingweekly-mcp",
    "args": [],
    "timeout": 60000
  }
  ```
- **文档**：
  - `docs/DingWeekly_GitHub可借鉴功能调研.md` —— GitHub 公开项目可借鉴/可替换功能调研
  - `docs/DingWeekly_架构蓝图与优质资源.md` —— 架构重写蓝图与已核实的优质 Swift 资源清单
  - `docs/Gemini代码审查与优化建议.md` —— 两轮代码审查结论与已合入改动
