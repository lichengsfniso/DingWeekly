#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="DingWeekly"
BUILD_LOG="$PROJECT_DIR/.build_release.log"
DIST_DIR="$PROJECT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_STAGE="$DIST_DIR/dmg_stage"
DMG_OUTPUT="$DIST_DIR/${APP_NAME}.dmg"
echo ""
echo "  DingWeekly 原生 macOS App 编译与 DMG 打包"
echo ""
echo "项目目录: $PROJECT_DIR"
if ! command -v swift >/dev/null 2>&1; then
echo "[错误] 未检测到 swift 工具链，请先运行: xcode-select --install"
exit 1
fi
cd "$PROJECT_DIR"
echo ""
echo "[1/5] 正在编译 Release 版本 (swift build -c release)..."
if ! swift build -c release --disable-sandbox >"$BUILD_LOG" 2>&1; then
echo ""
echo "[编译失败] 关键报错信息如下："
echo "------------------------------------------"
grep -n -B 1 -A 3 -E "error:|fatal" "$BUILD_LOG" | head -n 60 || tail -n 40 "$BUILD_LOG"
echo "------------------------------------------"
echo "完整日志保存在: $BUILD_LOG"
exit 1
fi
BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"
if [ ! -f "$BIN_PATH" ]; then
echo "[错误] 未找到编译产物: $BIN_PATH"
exit 1
fi
echo "[2/5] 正在组装 ${APP_NAME}.app 包结构..."
rm -rf "$APP_BUNDLE" "$DMG_STAGE" "$DMG_OUTPUT"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$PROJECT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"
if grep -q '<key>LSUIElement</key>' "$APP_BUNDLE/Contents/Info.plist" && \
   grep -A 1 '<key>LSUIElement</key>' "$APP_BUNDLE/Contents/Info.plist" | grep -q '<true/>'; then
echo "[错误] Info.plist 中 LSUIElement 为 true，App 将不会出现在启动台与 Dock。"
exit 1
fi
echo "[3/5] 正在从 Assets/AppIcon.png 生成 AppIcon.icns..."
if [ ! -f "$PROJECT_DIR/Assets/AppIcon.png" ]; then
echo "[错误] 缺少 Assets/AppIcon.png，启动台图标无法生成。"
exit 1
fi
if ! command -v sips >/dev/null 2>&1 || ! command -v iconutil >/dev/null 2>&1; then
echo "[错误] 缺少 sips 或 iconutil，无法生成 .icns 图标。"
exit 1
fi
ICONSET_DIR="$DIST_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
for sz in 16 32 128 256 512; do
sips -z "$sz" "$sz" "$PROJECT_DIR/Assets/AppIcon.png" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
dbl=$((sz * 2))
sips -z "$dbl" "$dbl" "$PROJECT_DIR/Assets/AppIcon.png" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"
echo "[4/5] 正在签名..."
SIGN_IDENTITY=""
if command -v security >/dev/null 2>&1 && \
   security find-identity -v -p codesigning 2>/dev/null | grep "DingWeekly Dev" >/dev/null 2>&1; then
SIGN_IDENTITY="DingWeekly Dev"
fi
if [ -n "$SIGN_IDENTITY" ]; then
echo "  使用固定证书签名：$SIGN_IDENTITY（重装后屏幕录制 / 辅助功能授权不失效）"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
echo "  使用 Ad-Hoc 签名（重装后可能需要在系统设置重新授权）"
echo "  提示：运行一次 scripts/setup_signing_cert.sh 可生成固定证书，彻底避免反复授权。"
codesign --force --deep --sign - "$APP_BUNDLE"
fi
echo "[5/5] 正在打包拖拽安装版 DMG..."
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUTPUT" >/dev/null
rm -rf "$DMG_STAGE"
echo ""
echo ""
echo "  打包成功！"
echo "  DMG 文件: $DMG_OUTPUT"
echo ""
open -R "$DMG_OUTPUT" >/dev/null 2>&1 || true
