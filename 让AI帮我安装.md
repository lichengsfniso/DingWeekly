# 让 AI 帮我安装并配置「钉钉周报」

> 把这份文件和压缩包一起发给电脑端的 AI，它照着做即可。下面的「给 AI 的指令」可以直接整段复制。

---

## 给 AI 的指令（可直接复制给电脑端 AI）

你现在在一台 macOS 14 及以上的 Mac 上，需要帮我安装并配置一个本地 App「钉钉周报（DingWeekly）」。它的作用是：用屏幕识别自动抓取钉钉聊天记录，生成周报。

压缩包里有两个东西：
- `DingWeekly/`：完整 Swift 工程（SwiftPM，macOS 14+，无需 Xcode 也能用命令行编译）
- `对话记录.md`：需求讨论与实现过程记录，需要了解背景时再读

请按顺序完成，不要跳过步骤，也不要把权限问题说成"我已经帮你授权了"：

### 第 1 步：确认环境
```bash
sw_vers                              # 需要 macOS 14.0+
swift --version                      # 需要 5.9+；没有就执行 xcode-select --install
```

### 第 2 步：解压并进入工程目录
```bash
cd ~/Downloads      # 换成压缩包实际所在目录
unzip -o DingWeekly_AI安装包.zip
cd DingWeekly_AI安装包/DingWeekly
```

### 第 3 步：创建固定签名证书（可选但强烈建议）
```bash
bash scripts/setup_signing_cert.sh
```
会弹一次系统密码框（用于把自签名证书设为信任）。作用是：以后重装 App 时，屏幕录制/辅助功能授权不会失效。如果失败可以跳过，不影响安装，只是以后重装要重新授权。

### 第 4 步：编译并安装
```bash
bash scripts/build_dmg.sh
```
成功后会生成 `dist/DingWeekly.app` 和 `dist/DingWeekly.dmg`。然后安装：
```bash
rm -rf /Applications/DingWeekly.app
cp -R dist/DingWeekly.app /Applications/
xattr -dr com.apple.quarantine /Applications/DingWeekly.app
open /Applications/DingWeekly.app
```
也可以直接双击 `一键编译生成DMG.command`，它会自动完成上面所有事并启动应用。
如果编译失败，执行 `grep -n "error:" .build_release.log | head -40` 把报错发给我。

### 第 5 步：权限（必须由我本人操作，你无法代劳）
macOS 的 TCC 机制不允许任何脚本或 AI 代替用户在系统设置里打开开关。App 启动后会自动弹出「权限引导」面板，里面有两个按钮会直接跳到对应设置页：
1. **屏幕录制**：系统设置 → 隐私与安全性 → 屏幕录制 → 打开「钉钉周报」开关
2. **辅助功能**：系统设置 → 隐私与安全性 → 辅助功能 → 打开「钉钉周报」开关

两项都打开后回到 App，点「重新启动应用」。你的任务是在我点完之后帮我确认状态，而不是尝试用脚本修改 TCC 数据库或 `tccutil`（那是无效且违规的）。

### 第 6 步：填写配置
在 App 左上角菜单「钉钉周报 → 设置」（或菜单栏图标 → 偏好设置）中填：
- **我的钉钉姓名**：我在钉钉里的显示名（用于识别"我"的发言）
- **采集起止日期**：本次要抓取的周一至周五日期范围
- **AI 提供商 + API Key**：Gemini / DeepSeek / 通义千问 / OpenAI 任选，填对应 Key（存在 macOS 钥匙串）
- 如群聊很多，先在「忽略会话」里填上不想抓的群名

填完后在工作台点「单帧识别诊断」，把结果（AX 快通道是否可用、消息条数）告诉我；正常就点「全自动采集」。

### 排查：如果 App 打不开或提示"已损坏"
```bash
xattr -dr com.apple.quarantine /Applications/DingWeekly.app
codesign -dv /Applications/DingWeekly.app 2>&1 | head -5
```

### 备选：不在这台 Mac 上编译，用 GitHub Actions 云端出 DMG
工程已内置 `.github/workflows/build-dmg.yml`。把 `DingWeekly/` 推到你的 GitHub 仓库后，在仓库 Actions 页点 **Run workflow**，几分钟后下载 artifact `DingWeekly-dmg` 里的 `DingWeekly.dmg`，双击挂载、拖进「应用程序」即可。需要 GitHub 账号与网络（登录 `gh auth login` 或网页操作）。

### 约束提醒（请原样转达给我）
- 不要为了"帮我自动授权"去改系统数据库、关闭 SIP 或伪造 TCC 记录。
- 不要把我聊天记录里的内容发到任何第三方服务；只有我主动点「生成周报」时，脱敏后的文本才会发往我配置的云端模型。
- 安装成功后，请告诉我：App 在 `/Applications/DingWeekly.app`，并提醒我在启动台搜「钉钉周报」。

---

## 附：包内清单

| 路径 | 说明 |
|---|---|
| `DingWeekly/` | 完整工程（Swift 源码、图标、打包脚本、文档） |
| `DingWeekly/一键编译生成DMG.command` | 一键编译 + 安装到「应用程序」+ 启动 |
| `DingWeekly/scripts/setup_signing_cert.sh` | 创建固定签名证书 |
| `DingWeekly/README.md` | 使用说明 |
| `对话记录.md` | 本会话全过程记录 |

---

## 附：权限为什么不能「AI 自动授权」

macOS 从 10.15 起把屏幕录制、辅助功能等权限收归 TCC 保护，只有两个途径能授予：用户在「系统设置」手动打开开关，或由企业 MDM 配置文件下发。任何脚本、命令行工具、AI 都无法绕过；试图直接改 TCC 数据库需要关闭 SIP，风险极高。

所以能自动化的部分已经自动化到极限：
- 编译、生成图标、签名、安装、启动 → 全自动
- 权限缺失检测、自动弹引导、一键跳转到对应设置页、授权后自动识别并提示重启 → 全自动
- 唯一需要人手的：在系统设置里点两下开关
