#!/bin/bash
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"
APP_NAME="DingWeekly"
APP_SRC="$DIR/dist/${APP_NAME}.app"
APP_DST="/Applications/${APP_NAME}.app"

chmod +x "$DIR/scripts/build_dmg.sh" "$DIR/scripts/setup_signing_cert.sh" 2>/dev/null

echo ""
echo "  正在编译并安装「钉钉周报」..."
echo ""

# 0) 首次安装：自动创建固定签名证书，之后重装不会丢屏幕录制 / 辅助功能授权
if [ "${SKIP_CERT:-0}" != "1" ]; then
  if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "DingWeekly Dev"; then
    echo "[准备] 首次安装：正在创建固定签名证书（可能弹出一次开机密码框）..."
    bash "$DIR/scripts/setup_signing_cert.sh" || echo "[提示] 固定证书创建失败，将继续使用临时签名。"
    echo ""
  fi
fi

if "$DIR/scripts/build_dmg.sh"; then
  echo ""
  echo "[安装] 正在安装到「应用程序」，以便出现在启动台..."
  BACKUP=""
  if [ -d "$APP_DST" ]; then
    BACKUP="${APP_DST}.backup.$$"
    if ! mv "$APP_DST" "$BACKUP"; then
      echo "[提示] 自动更新失败（可能需要管理员权限），请手动把 dist/${APP_NAME}.app 拖入「应用程序」。"
      open "$DIR/dist"
      read -r -p "按回车键关闭窗口..."
      exit 0
    fi
  fi
  if cp -R "$APP_SRC" "$APP_DST" 2>/dev/null; then
    xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true
    if [ -n "$BACKUP" ]; then rm -rf "$BACKUP"; fi
    echo ""
    echo "  安装完成！正在启动「钉钉周报」，应用会自动弹出「权限引导」窗口。"
    open "$APP_DST"
    echo ""
    echo "  ──────── 接下来只剩授权（macOS 安全机制要求你亲手点两下） ────────"
    echo "  1. 在应用的权限引导里点「打开设置」→ 在「屏幕录制」打开「钉钉周报」开关"
    echo "  2. 再点「打开设置」→ 在「辅助功能」打开「钉钉周报」开关"
    echo "  3. 回到应用，点「重新启动应用」"
    echo "  4. 在「偏好设置」填写：我的钉钉姓名、采集起止日期、AI 提供商与 API Key"
    echo "  ──────────────────────────────────────────────────────────────"
    echo "  以后从启动台或聚焦搜索（⌘ + 空格）搜「钉钉周报」即可打开。"
    echo ""
  else
    if [ -n "$BACKUP" ]; then mv "$BACKUP" "$APP_DST"; fi
    echo "[提示] 自动安装未成功，请手动把 dist/${APP_NAME}.app 拖入「应用程序」。"
    open "$DIR/dist"
  fi
else
  echo ""
  echo "[编译中止] 请把上方带 error: 的报错行复制给 AI 排查。"
fi
echo ""
read -r -p "按回车键关闭窗口..."
