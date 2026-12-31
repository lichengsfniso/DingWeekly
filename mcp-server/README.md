# dingweekly-mcp

DingWeekly 的本地 MCP 服务（stdio）。不调用任何钉钉接口、不联网、不发起外部请求：
- 读取本地归档目录里的 Markdown：`~/Documents/DingWeeklyArchive/2026/2026-W52.md`
- 读取 DingWeekly 素材库：`~/Library/Application Support/DingWeekly/store.json`（已采集、待成文的聊天记录）
- 仅在显式调用 `save_report` 时写回归档正文（自动备份 `.md.bak`、保留 frontmatter 与聊天附录）

**典型用法**：没有第三方云端 API Key 时，DingWeekly 只负责采集/过滤/归档，周报正文由 WorkBuddy（或任何 MCP 客户端）通过本服务读取素材并写回，不需要任何模型 API Key。

## 构建

```bash
cd mcp-server
swift build -c release --disable-sandbox
# 产物：.build/release/dingweekly-mcp（可拷贝到 mcp-server/bin/ 方便固定路径引用）
```

纯 Foundation，无第三方依赖，需要 macOS 14+ 与 Swift 5.9+（本机 Command Line Tools 即可）。
它依赖仓库根目录的 `DingWeeklyCore` 库（`Package.swift` 里的 `.package(path: "..")`），所以请在本仓库目录结构内构建，不要单独拷走 `mcp-server/` 文件夹。

## 启动参数 / 环境变量

| 方式 | 说明 |
|---|---|
| 默认 | 使用 `~/Documents/DingWeeklyArchive`（与 DingWeekly 设置里的归档目录一致）；素材库固定 `~/Library/Application Support/DingWeekly/store.json` |
| `--archive <目录>` | 临时覆盖归档目录 |
| `DINGWEEKLY_ARCHIVE_DIR=<目录>` | 环境变量覆盖归档目录，适合写进 MCP 客户端配置 |
| `DINGWEEKLY_STORE_PATH=<文件>` | 覆盖 store.json 路径（测试或自定义数据目录时用） |

## 工具（tools）

| 工具 | 用途 | 关键参数 |
|---|---|---|
| `list_weeks` | 列出归档周报：周次、日期范围、涉及群、正文字数 | `year?`、`limit?` |
| `get_week` | 读取某周完整周报正文 | `week_key`（`2026-W52`，大小写/`2026W52` 自动归一）、`include_appendix?` |
| `search_archive` | 正文 + 聊天附录全文检索，返回命中片段与上下文 | `query`、`scope`（`all`/`report`/`appendix`）、`groups?`、`from?`、`to?`、`limit?`、`context?` |
| `get_range` | 按日期区间把多篇周报正文拼成一份，用于月/季度复盘输入 | `from?`、`to?`、`include_appendix?` |
| `list_pending` | 读取素材库里已采集的聊天记录，按与 App 相同的本地规则（本人/重点联系人/关键词/忽略词/上下文扩展）筛选后输出 | `from?`、`to?`、`group?`、`relevant_only?`（默认 true）、`limit?` |
| `save_report` | 把周报正文写回归档：保留 frontmatter 与「聊天附录」，改写前备份 `.md.bak`；归档不存在时新建并按素材库推断 groups | `week_key`、`report`、`create_if_missing?` |

行为约定：
- `groups` 指定时只搜附录里对应群的小节，不会把其他群的聊天记录带出来；
- `from`/`to` 按「周区间与查询区间相交」判断（`list_pending` 按消息日期字符串比较）；
- `save_report` 只接受 `YYYY-Www` 形式的周次，文件名由周次生成，无法写到归档目录之外；正文为空、周次非法一律拒绝；
- `list_pending` 若素材库开启了脱敏，会同步做手机号/邮箱/敏感词替换后再输出；
- 所有错误以 `isError: true` + 中文提示返回，不中断服务；
- 日志只写 stderr，stdout 只输出 JSON-RPC。

## 没有 API Key 时的 WorkBuddy 工作流

1. 打开 DingWeekly 完成采集（剪贴板/自动巡检）→ 素材进入素材库；
2. 在 DingWeekly 里点「生成周报」：因为未配置 API Key，App 不再报错，而是把本周素材归档成骨架（正文是占位提示，聊天附录完整）；
3. 在 WorkBuddy 对话框里说一句，例如：
   > 用 dingweekly 的 list_pending 拉本周素材，按「向上汇报版」写周报，去掉水群，用 save_report 存到 2026-W52
4. WorkBuddy 调 `list_pending` 读素材 → 撰写 → 调 `save_report` 写回归档；DingWeekly 重启或刷新即可看到正文。

月度/季度复盘同理：让 WorkBuddy 用 `get_range {from, to}` 取多周正文，生成后可直接写入主文档。
（如果 App 的自动归档关闭，第 2 步可跳过，直接让 WorkBuddy 在第 3 步 `save_report` 时新建归档。）

## 在 MCP 客户端里注册

把 `<ABSOLUTE_PATH>` 换成你的实际路径。

**Claude Code / Claude Desktop（`~/.claude.json` 或 `claude mcp add`）**

```bash
claude mcp add dingweekly -- /<ABSOLUTE_PATH>/mcp-server/.build/release/dingweekly-mcp
```

**Cursor / 通用 JSON 配置**

```json
{
  "mcpServers": {
    "dingweekly": {
      "command": "/<ABSOLUTE_PATH>/mcp-server/.build/release/dingweekly-mcp",
      "env": {
        "DINGWEEKLY_ARCHIVE_DIR": "/Users/<you>/Documents/DingWeeklyArchive"
      }
    }
  }
}
```

注册后在客户端里问诸如：
- 「查一下资料库下载这件事是哪周推进的，当时卡在哪」
- 「把 2026 年 12 月的周报拼起来，准备月度复盘素材」
- 「客户端发版窗口冲突这件事，谁在哪个群说的」

## 测试

```bash
python3 tests/smoke_test.py
```

用 `fixtures/2026/` 下的两篇样例归档与 `fixtures/store.json` 验证 initialize、tools/list 与全部六个工具，共 24 项断言（含大小写归一、群小节过滤、日期过滤、素材相关性筛选、save_report 更新/新建/备份/保留附录/非法输入、素材库缺失降级）。

## 在 WorkBuddy 里注册

已写入 `~/.workbuddy/mcp.json`（原文件备份在 `~/.workbuddy/mcp.json.bak-*`）：

```json
"dingweekly": {
  "command": "/绝对路径/DingWeekly/mcp-server/bin/dingweekly-mcp",
  "args": [],
  "timeout": 60000
}
```

首次使用需在 WorkBuddy 的连接器管理页对新服务器点一次「信任」。

## 已知限制

- 不做向量检索，纯子串匹配（中文无需分词，行为可预期）。
- `save_report` 只写归档正文，不改素材库、不改设置；不会删除任何文件（`.bak` 会覆盖同名的上一份备份）。
- 归档目录不存在时工具返回空列表并提示路径，不报错退出。
