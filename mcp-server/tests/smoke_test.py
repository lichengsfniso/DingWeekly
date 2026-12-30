#!/usr/bin/env python3
"""dingweekly-mcp stdio 冒烟测试：协议握手、四个只读工具、list_pending 素材库读取、save_report 写回/新建。"""
import json, os, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.path.join(ROOT, ".build", "release", "dingweekly-mcp")
FIXTURES = os.path.join(ROOT, "fixtures")
STORE = os.path.join(FIXTURES, "store.json")

tmp = tempfile.mkdtemp(prefix="dw-mcp-test-")
archive_dir = os.path.join(tmp, "Archive")
shutil.copytree(os.path.join(FIXTURES, "2026"), os.path.join(archive_dir, "2026"))

env = dict(os.environ, DINGWEEKLY_ARCHIVE_DIR=archive_dir, DINGWEEKLY_STORE_PATH=STORE)
p = subprocess.Popen([BIN], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)

def rpc(obj):
    p.stdin.write(json.dumps(obj, ensure_ascii=False) + "\n")
    p.stdin.flush()
    line = p.stdout.readline()
    if not line:
        raise RuntimeError("服务提前退出: " + p.stderr.read())
    return json.loads(line)

ok = True
def check(name, cond, detail=""):
    global ok
    print(("PASS " if cond else "FAIL ") + name + ((" | " + detail) if detail else ""))
    if not cond:
        ok = False

def text_of(r):
    return r["result"]["content"][0]["text"]

def call(i, name, args):
    return rpc({"jsonrpc": "2.0", "id": i, "method": "tools/call", "params": {"name": name, "arguments": args}})

# --- 协议 ---
r = rpc({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "smoke", "version": "0"}}})
res = r.get("result", {})
check("initialize", res.get("protocolVersion") == "2025-06-18" and res.get("serverInfo", {}).get("name") == "dingweekly-mcp")
p.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n"); p.stdin.flush()

r = rpc({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})
names = [t["name"] for t in r["result"]["tools"]]
check("tools/list", names == ["list_weeks", "get_week", "search_archive", "list_pending", "save_report", "get_range"] and len(names) == 6, str(names))

# --- 只读工具 ---
t = text_of(call(3, "list_weeks", {}))
check("list_weeks", "2026-W51" in t and "2026-W52" in t and "共 2 篇" in t, t.splitlines()[0])

t = text_of(call(4, "get_week", {"week_key": "2026-w52"}))
check("get_week 归一+去附录", "MCP 只读服务方案验证" in t and "聊天附录" not in t, t.splitlines()[0])

t = text_of(call(5, "get_week", {"week_key": "2026-W52", "include_appendix": True}))
check("get_week 含附录", "聊天附录" in t and "赵六" in t)

t = text_of(call(6, "search_archive", {"query": "发版窗口"}))
check("search_archive 全文", t.startswith("命中"), t.splitlines()[0])

t = text_of(call(7, "search_archive", {"query": "张三", "scope": "appendix", "groups": ["客户端研发群"]}))
check("search_archive 群小节过滤", "未找到" in t, t.splitlines()[0])

t = text_of(call(8, "search_archive", {"query": "提测", "from": "2026-12-21", "to": "2026-12-27", "scope": "report"}))
check("search_archive 日期过滤", "2026-W52" in t and "2026-W51" not in t, t.splitlines()[0])

t = text_of(call(9, "get_range", {"from": "2026-12-01", "to": "2026-12-31"}))
check("get_range 跨周拼接", "共 2 篇" in t and "2026-W51" in t and "2026-W52" in t, t.splitlines()[0])

r = call(10, "get_week", {"week_key": "2020-W01"})
check("get_week 不存在→isError", r["result"].get("isError") is True)

r = call(11, "search_archive", {"query": ""})
check("空 query→isError", r["result"].get("isError") is True)

# --- list_pending 素材库 ---
t = text_of(call(12, "list_pending", {}))
check("list_pending 默认相关性筛选", "共 5 条" in t and "命中 4 条" in t and "早安打卡" not in t and "【我】" in t, t.splitlines()[0])

t = text_of(call(13, "list_pending", {"relevant_only": False}))
check("list_pending 不过滤", "命中 5 条" in t and "早安打卡" in t and "· " in t)

t = text_of(call(14, "list_pending", {"group": "客户端研发群"}))
check("list_pending 群过滤", "命中 2 条" in t and "客户端研发群(2)" in t and "产品评审群" not in t, t.splitlines()[0])

t = text_of(call(15, "list_pending", {"from": "2026-12-23", "to": "2026-12-23"}))
check("list_pending 日期过滤", "命中 2 条" in t and "资料库下载方案" not in t and "MCP 只读" in t, t.splitlines()[0])

# --- save_report：更新已有归档 ---
new_body = "## 本周完成\n- 资料库下载功能提测\n\n## 下周计划\n- 验证 MCP 只读服务"
r = call(16, "save_report", {"week_key": "2026-W52", "report": new_body})
t = text_of(r)
w52 = os.path.join(archive_dir, "2026", "2026-W52.md")
content = open(w52, encoding="utf-8").read()
check("save_report 更新正文", r["result"].get("isError") is False and "已更新归档" in t and "资料库下载功能提测" in content and "本周完成" in content)
check("save_report 保留 frontmatter", content.startswith("---\nweek: 2026-W52\n") and "date_range: 2026-12-21 ~ 2026-12-27" in content)
check("save_report 保留聊天附录", "## 聊天附录" in content and "赵六 12-23 15:10" in content)
check("save_report 备份 .bak", os.path.exists(w52[:-3] + ".md.bak") and "资料库下载功能已开发完成" in open(w52[:-3] + ".md.bak", encoding="utf-8").read())

r = call(17, "save_report", {"week_key": "bad-key", "report": "x"})
check("save_report 非法周次→isError", r["result"].get("isError") is True, text_of(r)[:40])

r = call(18, "save_report", {"week_key": "2026-W52", "report": "   "})
check("save_report 空正文→isError", r["result"].get("isError") is True)

# --- save_report：新建归档（用只有 W51 的干净目录 + store 推断群） ---
archive2 = os.path.join(tmp, "Archive2")
shutil.copytree(os.path.join(FIXTURES, "2026"), os.path.join(archive2, "2026"))
os.remove(os.path.join(archive2, "2026", "2026-W52.md"))
p.stdin.close(); p.wait(timeout=5)

env2 = dict(os.environ, DINGWEEKLY_ARCHIVE_DIR=archive2, DINGWEEKLY_STORE_PATH=STORE)
p2 = subprocess.Popen([BIN], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env2)
p2.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "save_report", "arguments": {"week_key": "2026-W52", "report": "## 新建周报\n- 测试"}}}, ensure_ascii=False) + "\n"); p2.stdin.flush()
r = json.loads(p2.stdout.readline())
t = text_of(r)
created = os.path.join(archive2, "2026", "2026-W52.md")
cc = open(created, encoding="utf-8").read() if os.path.exists(created) else ""
check("save_report 新建归档", r["result"].get("isError") is False and "已新建归档" in t and os.path.exists(created), t.splitlines()[0])
check("新建 frontmatter 与群推断", cc.startswith("---\nweek: 2026-W52\n") and "date_range: 2026-12-21 ~ 2026-12-27" in cc and 'groups: ["产品评审群", "客户端研发群"]' in cc and "# 周报 2026-W52（2026-12-21 ~ 2026-12-27）" in cc)
p2.stdin.close(); p2.wait(timeout=5)

# --- 素材库缺失时的降级 ---
env3 = dict(os.environ, DINGWEEKLY_ARCHIVE_DIR=archive_dir, DINGWEEKLY_STORE_PATH=os.path.join(tmp, "nope.json"))
p3 = subprocess.Popen([BIN], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env3)
p3.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "list_pending", "arguments": {}}}) + "\n"); p3.stdin.flush()
r = json.loads(p3.stdout.readline())
check("素材库缺失→isError 提示", r["result"].get("isError") is True and "未找到 DingWeekly 的素材库" in text_of(r), text_of(r)[:50])
p3.stdin.close(); p3.wait(timeout=5)

shutil.rmtree(tmp, ignore_errors=True)
print("ALL PASS" if ok else "SOME FAILED")
sys.exit(0 if ok else 1)
