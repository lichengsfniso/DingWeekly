#!/bin/bash
# 生成并信任固定自签名证书「DingWeekly Dev」，让 TCC 权限（屏幕录制 / 辅助功能）在重装后保持有效。
# 只需要运行一次；之后双击「一键编译生成DMG.command」会自动使用该证书签名。
set -euo pipefail

CERT_NAME="DingWeekly Dev"

if security find-identity -v -p codesigning 2>/dev/null | grep "$CERT_NAME" >/dev/null 2>&1; then
echo "已存在证书「$CERT_NAME」，无需重复创建。"
exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cert.cnf" <<'EOF'
[ req ]
distinguished_name = req_dn
[ req_dn ]
CN = DingWeekly Dev
[ extensions ]
keyUsage = digitalSignature
extendedKeyUsage = codeSigning
EOF

openssl req -x509 -newkey rsa:2048 \
  -keyout "$TMP_DIR/dev.key" -out "$TMP_DIR/dev.crt" \
  -days 3650 -nodes -config "$TMP_DIR/cert.cnf" -extensions extensions \
  -subj "/CN=$CERT_NAME" >/dev/null 2>&1

KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
security import "$TMP_DIR/dev.crt" -k "$KEYCHAIN" -T /usr/bin/codesign >/dev/null
security import "$TMP_DIR/dev.key" -k "$KEYCHAIN" -T /usr/bin/codesign >/dev/null

echo "证书已导入登录钥匙串，正在设为信任（可能弹出系统密码框，请输入开机密码）..."
if security add-trusted-cert -d -r trustRoot -k "$KEYCHAIN" "$TMP_DIR/dev.crt" >/dev/null 2>&1; then
echo "完成：后续打包将自动使用固定证书签名，重装后不需要重新授权。"
else
echo "[提示] 自动设为信任失败，请在「钥匙串访问」中找到「$CERT_NAME」→ 显示简介 → 信任 → 始终信任。"
fi
