#!/usr/bin/env bash

# =============================================================================
# alwaysdata-xray 一键安装脚本 · 优化版（在 alwaysdata 服务器上运行）
#
# 基于 zhacha222/alwaysdata-xray（https://github.com/zhacha222/alwaysdata-xray）
# 的优化改版，原脚本思路致谢 AppsGanin/alwaysdata-xray。
#
# 与原版的区别：
#   1. Xray 版本锁定为已验证的 v26.11.9（可用 ADX_XRAY_VERSION 覆盖），
#      不再每次追最新预发布版，避免上游改配置格式导致节点挂掉；
#   2. 下载加 --retry / 超时，网络抖动自动重试；
#   3. 生成的节点链接带 fp=chrome（TLS 指纹伪装）；
#   4. 出站强制 IPv4（freedom domainStrategy=UseIPv4）+ DNS 走 DoH，
#      避免先试 IPv6 拖慢连接；
#   5. XHTTP packet-up 参数调优（单包上限 2MB、发包间隔 10ms），
#      效果以真机实测为准，不保证一定更快；
#   6. 默认多节点模式：一次安装同时生成 3 条节点（XHTTP / XHTTP 高并发 / WS），
#      三条同时在线，靠 Xray 的 fallbacks 按路径在一个端口内分发；
#      客户端全导入，哪条快用哪条。也可用 ADX_TRANSPORT=xhttp|ws 只装单条。
#
# 用法（SSH 登录 alwaysdata 后）：
#   curl -fsSL https://raw.githubusercontent.com/KJGX66F/FreeAlwaysNode/main/install.sh | bash
# 或指定参数：
#   ADX_TRANSPORT=ws bash install.sh
#
# 环境变量：
#   ADX_DIR           安装目录，默认 $HOME/xray
#   ADX_SITE          站点域名，默认 <账号名>.alwaysdata.net
#   ADX_XRAY_VERSION  Xray 版本，默认 v26.11.9
#   ADX_TRANSPORT     传输方式 multi（默认，三条同时在线）或 xhttp / ws（单条）
#
# 注意：alwaysdata 免费版官方条款禁止代理和 24/7 常驻程序，账号可能被暂停，
#       只适合当随时可弃的备用节点。免费账号 120 天不登录后台也会被自动暂停。
# =============================================================================

set -euo pipefail

umask 077

INSTALL_DIR="${ADX_DIR:-$HOME/xray}"
ACCOUNT="$(id -un)"
SITE="${ADX_SITE:-$ACCOUNT.alwaysdata.net}"
XRAY_VERSION="${ADX_XRAY_VERSION:-v26.11.9}"
TRANSPORT="${ADX_TRANSPORT:-multi}"
XHTTP_MODE="packet-up"   # alwaysdata 的代理会打断 stream-up / stream-one，只能用 packet-up

case "$TRANSPORT" in
    xhttp|ws|multi) ;;
    *) echo "不支持的 ADX_TRANSPORT: $TRANSPORT（只能是 multi、xhttp 或 ws）" >&2; exit 1 ;;
esac

mkdir -p "$INSTALL_DIR"
cd "$INSTALL_DIR"

# -----------------------------------------------------------------------------
# 1. 下载并校验 Xray（锁定版本，含官方 .dgst SHA-256 校验；下载带重试）
# -----------------------------------------------------------------------------

case "$(uname -m)" in
    x86_64|amd64)  XRAY_ASSET="Xray-linux-64.zip" ;;
    aarch64|arm64) XRAY_ASSET="Xray-linux-arm64-v8a.zip" ;;
    *) echo "不支持的架构: $(uname -m)" >&2; exit 1 ;;
esac

if [[ $(./xray version 2>/dev/null) != *" ${XRAY_VERSION#v} "* ]]; then
    echo "正在安装 Xray $XRAY_VERSION ..."
    curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 -O "https://github.com/XTLS/Xray-core/releases/download/$XRAY_VERSION/$XRAY_ASSET"
    curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 -O "https://github.com/XTLS/Xray-core/releases/download/$XRAY_VERSION/$XRAY_ASSET.dgst"
    echo "$(sed -n 's/^SHA2-256= //p' "$XRAY_ASSET.dgst")  $XRAY_ASSET" | sha256sum -c --quiet
    unzip -oq "$XRAY_ASSET" xray
    rm -f "$XRAY_ASSET" "$XRAY_ASSET.dgst"
fi

# -----------------------------------------------------------------------------
# 2. 生成密钥（已存在则复用，保证节点链接不变）
# -----------------------------------------------------------------------------

if [ ! -f secrets.env ]; then
    printf 'UUID=%s\nXHTTP_PATH=/%s\n' "$(./xray uuid)" "$(./xray uuid | tr -d -)" > secrets.env
fi

# 多节点模式需要另外两条路径（缺失才补，已有则复用，保证链接不变）
grep -q '^XHTTP2_PATH=' secrets.env || printf 'XHTTP2_PATH=/%s\n' "$(./xray uuid | tr -d -)" >> secrets.env
grep -q '^WS_PATH=' secrets.env || printf 'WS_PATH=/%s\n' "$(./xray uuid | tr -d -)" >> secrets.env

# shellcheck disable=SC1091
. ./secrets.env

# -----------------------------------------------------------------------------
# 3. 生成 start.sh（站点以 User program 方式拉起它，它再拉起 Xray）
# -----------------------------------------------------------------------------

cat > start.sh <<START_EOF
#!/bin/sh

# Xray 启动脚本：由 alwaysdata 站点（User program 类型）拉起。
# \$IP / \$PORT 由 alwaysdata 分配并通过环境变量传入；
# UUID / XHTTP_PATH 来自同目录的 secrets.env（由 install 脚本生成）。
# 传输方式在生成时写死为：$TRANSPORT

set -eu

cd "\$(dirname "\$0")"

[ "\${1:-}" = "--check" ] && IP=:: PORT=1   # 校验模式占位，不监听任何端口

. ./secrets.env

: "\${UUID:?secrets.env 里缺少 UUID}"
: "\${XHTTP_PATH:?secrets.env 里缺少 XHTTP_PATH}"
: "\${XHTTP2_PATH:?secrets.env 里缺少 XHTTP2_PATH}"
: "\${WS_PATH:?secrets.env 里缺少 WS_PATH}"
: "\${IP:?IP 未设置：start.sh 只能由 alwaysdata 站点拉起}"
: "\${PORT:?PORT 未设置：start.sh 只能由 alwaysdata 站点拉起}"
START_EOF

if [ "$TRANSPORT" = "multi" ]; then
cat >> start.sh <<'START_EOF'

# 多节点模式：主入站 XHTTP 监听 alwaysdata 分配的端口，
# WS 与 XHTTP 高并发两个入站监听本机空闲端口，
# 主入站按路径 fallbacks 分发过去，三条节点同时在线。
free_port() {
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()' 2>/dev/null || echo $(($PORT + $1))
}
P_WS=$(free_port 1)
P_XH2=$(free_port 2)
[ "$P_XH2" = "$P_WS" ] && P_XH2=$((P_XH2 + 1))

config() {
    cat <<JSON_EOF
{
  "log": { "loglevel": "warning", "access": "none" },
  "dns": {
    "servers": ["https://8.8.8.8/dns-query"],
    "queryStrategy": "UseIPv4"
  },
  "inbounds": [
    {
      "listen": "$IP",
      "port": $PORT,
      "protocol": "vless",
      "settings": {
        "users": [{ "id": "$UUID" }],
        "decryption": "none",
        "fallbacks": [
          { "path": "$WS_PATH", "dest": "127.0.0.1:$P_WS" },
          { "path": "$XHTTP2_PATH", "dest": "127.0.0.1:$P_XH2" }
        ]
      },
      "streamSettings": {
        "network": "xhttp",
        "xhttpSettings": {
          "path": "$XHTTP_PATH",
          "mode": "auto",
          "scMaxEachPostBytes": 2000000,
          "scMinPostsIntervalMs": 10
        },
        "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] }
      }
    },
    {
      "listen": "127.0.0.1",
      "port": $P_WS,
      "protocol": "vless",
      "settings": { "users": [{ "id": "$UUID" }], "decryption": "none" },
      "streamSettings": {
        "network": "ws",
        "wsSettings": { "path": "$WS_PATH" },
        "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] }
      }
    },
    {
      "listen": "127.0.0.1",
      "port": $P_XH2,
      "protocol": "vless",
      "settings": { "users": [{ "id": "$UUID" }], "decryption": "none" },
      "streamSettings": {
        "network": "xhttp",
        "xhttpSettings": {
          "path": "$XHTTP2_PATH",
          "mode": "auto",
          "scMaxEachPostBytes": 4000000,
          "scMinPostsIntervalMs": 0
        },
        "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] }
      }
    }
  ],
  "outbounds": [{ "protocol": "freedom", "settings": { "domainStrategy": "UseIPv4" } }]
}
JSON_EOF
}
START_EOF
else
cat >> start.sh <<'START_EOF'

config() {
    cat <<JSON_EOF
{
  "log": { "loglevel": "warning", "access": "none" },
  "dns": {
    "servers": ["https://8.8.8.8/dns-query"],
    "queryStrategy": "UseIPv4"
  },
  "inbounds": [{
    "listen": "$IP",
    "port": $PORT,
    "protocol": "vless",
    "settings": { "users": [{ "id": "$UUID" }], "decryption": "none" },
    "streamSettings": {
START_EOF
fi

if [ "$TRANSPORT" = "xhttp" ]; then
cat >> start.sh <<'START_EOF'
      "network": "xhttp",
      "xhttpSettings": {
        "path": "$XHTTP_PATH",
        "mode": "auto",
        "scMaxEachPostBytes": 2000000,
        "scMinPostsIntervalMs": 10
      },
      "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] }
START_EOF
elif [ "$TRANSPORT" = "ws" ]; then
cat >> start.sh <<'START_EOF'
      "network": "ws",
      "wsSettings": { "path": "$XHTTP_PATH" },
      "sockopt": { "trustedXForwardedFor": ["X-Forwarded-For"] }
START_EOF
fi

if [ "$TRANSPORT" != "multi" ]; then
cat >> start.sh <<'START_EOF'
    }
  }],
  "outbounds": [{ "protocol": "freedom", "settings": { "domainStrategy": "UseIPv4" } }]
}
JSON_EOF
}
START_EOF
fi

cat >> start.sh <<'START_EOF'

if [ "${1:-}" = "--check" ]; then
    config | ./xray run -test -c stdin:
else
    umask 077
    config > config.json
    exec ./xray run -c config.json
fi
START_EOF

chmod 700 start.sh

# 校验一遍配置，坏配置不上线
./start.sh --check | tail -1

# -----------------------------------------------------------------------------
# 4. 生成节点链接：打印到屏幕 + 保存到磁盘 link.txt
# -----------------------------------------------------------------------------

if [ "$TRANSPORT" = "multi" ]; then
    LINK1="vless://$UUID@$SITE:443?encryption=none&security=tls&sni=$SITE&fp=chrome&type=xhttp&host=$SITE&path=${XHTTP_PATH//\//%2F}&mode=$XHTTP_MODE#$ACCOUNT-xhttp"
    LINK2="vless://$UUID@$SITE:443?encryption=none&security=tls&sni=$SITE&fp=chrome&type=xhttp&host=$SITE&path=${XHTTP2_PATH//\//%2F}&mode=$XHTTP_MODE#$ACCOUNT-xhttp-fast"
    LINK3="vless://$UUID@$SITE:443?encryption=none&security=tls&sni=$SITE&fp=chrome&type=ws&host=$SITE&path=${WS_PATH//\//%2F}#$ACCOUNT-ws"
    printf '%s\n%s\n%s\n' "$LINK1" "$LINK2" "$LINK3" > link.txt
    LINK="【1】XHTTP：$LINK1
【2】XHTTP 高并发：$LINK2
【3】WS：$LINK3"
elif [ "$TRANSPORT" = "xhttp" ]; then
    LINK="vless://$UUID@$SITE:443?encryption=none&security=tls&sni=$SITE&fp=chrome&type=xhttp&host=$SITE&path=${XHTTP_PATH//\//%2F}&mode=$XHTTP_MODE#$ACCOUNT"
    printf '%s\n' "$LINK" > link.txt
else
    LINK="vless://$UUID@$SITE:443?encryption=none&security=tls&sni=$SITE&fp=chrome&type=ws&host=$SITE&path=${XHTTP_PATH//\//%2F}#$ACCOUNT"
    printf '%s\n' "$LINK" > link.txt
fi

chmod 600 link.txt

cat <<EOF

================================================================================
✅ 部署完成（传输：$TRANSPORT，Xray $XRAY_VERSION），节点链接如下（已保存到 $INSTALL_DIR/link.txt）：

$LINK

以后找回链接：  cat $INSTALL_DIR/link.txt
================================================================================
还差最后一步，去 alwaysdata 面板把站点指过来（只需做一次；以前做过就只需重启站点）：

  1. Web → Sites → 编辑 $SITE
  2. 类型（Type）：User program（法语界面叫 Programme utilisateur）
  3. 命令（Command）：$INSTALL_DIR/start.sh
  4. 工作目录（Working directory）：只填相对目录名「$(basename "$INSTALL_DIR")」
     ⚠️ 千万别填绝对路径！面板会自动在前面拼 /home/$ACCOUNT/，
        填绝对路径会变成 /home/$ACCOUNT/home/$ACCOUNT/... 启动直接失败。
  5. 保存并重启站点。

浏览器打开 https://$SITE/ 显示 404 是正常的（Xray 不是网页服务）。
客户端请用 Xray 内核的（v2rayNG / v2rayN / Happ / Streisand / v2RayTun），
sing-box 内核（Hiddify / NekoBox）对 XHTTP 支持不好，可能连不上。
================================================================================
EOF
