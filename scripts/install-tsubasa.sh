#!/usr/bin/env bash
# install-tsubasa.sh — 一键安装 tsubasa 服务端 (tsubasa-tun)，输出可直接导入
# Bettbox (MechanicF/Bettbox tsubasa fork) / yamabiko 的 tsubasa:// 分享链接。
#
# 用法:
#   curl -fsSL https://raw.githubusercontent.com/MechanicF/Bettbox/nep/tsubasa-outbound/scripts/install-tsubasa.sh | sudo bash
#   sudo bash install-tsubasa.sh [--port 15300] [--name 我的节点] [--host example.com]
#   sudo bash install-tsubasa.sh --upgrade     # 只升级二进制，保留密码与配置
#   sudo bash install-tsubasa.sh --uninstall   # 卸载服务与二进制（保留 /etc/tsubasa 配置）
#   sudo bash install-tsubasa.sh --force       # 重新生成密码（旧链接失效）
#
# 安全: 密码在本机随机生成，只打印给你，不回传任何地方；无遥测；
#       二进制只从官方 AFK-in-RL/tsubasa GitHub Release 下载并验 SHA256SUMS。
# 许可: tsubasa 为 PolyForm Noncommercial 1.0.0，仅限非商业使用。
set -euo pipefail

PORT=15300
NAME="tsubasa"
HOST=""
ACTION="install"
FORCE=0
DRY_RUN=0
PREFIX="${TSUBASA_PREFIX:-}"          # 沙盒测试用：所有路径加前缀
BIN_DIR="${PREFIX}/usr/local/bin"
ETC_DIR="${PREFIX}/etc/tsubasa"
UNIT_DIR="${PREFIX}/etc/systemd/system"
ENV_FILE="${ETC_DIR}/tun.env"
SERVICE="tsubasa-tun"

while [ $# -gt 0 ]; do
  case "$1" in
    --port) PORT="${2:?--port 需要参数}"; shift 2 ;;
    --name) NAME="${2:?--name 需要参数}"; shift 2 ;;
    --host) HOST="${2:?--host 需要参数}"; shift 2 ;;
    --upgrade) ACTION="upgrade"; shift ;;
    --uninstall) ACTION="uninstall"; shift ;;
    --force) FORCE=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) sed -n '2,16p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "未知参数: $1（--help 看用法）" >&2; exit 2 ;;
  esac
done

say() { printf '%s\n' "$*"; }
die() { printf '错误: %s\n' "$*" >&2; exit 1; }
run() { if [ "$DRY_RUN" = 1 ]; then say "[dry-run] $*"; else "$@"; fi; }

case "$PORT" in (*[!0-9]*|'') die "端口必须是数字: $PORT" ;; esac
[ "$PORT" -ge 1024 ] && [ "$PORT" -le 65532 ] || die "端口需在 1024-65532（占用 PORT..PORT+3 四个 UDP 端口）"
PORT_END=$((PORT + 3))

if [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ] && [ "$(id -u)" != 0 ]; then
  die "请用 root 运行: sudo bash $0 $*"
fi

# ---------- 卸载 ----------
if [ "$ACTION" = uninstall ]; then
  if command -v systemctl >/dev/null 2>&1 && [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
    systemctl disable --now "$SERVICE" 2>/dev/null || true
  fi
  run rm -f "${UNIT_DIR}/${SERVICE}.service" "${BIN_DIR}/tsubasa-tun"
  if command -v systemctl >/dev/null 2>&1 && [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
    systemctl daemon-reload || true
  fi
  say "已卸载 ${SERVICE} 服务与二进制。配置保留在 ${ETC_DIR}（含密码），彻底删除请手动 rm -rf ${ETC_DIR}"
  exit 0
fi

# ---------- 依赖与架构 ----------
for c in curl tar sha256sum; do command -v "$c" >/dev/null 2>&1 || die "缺少 $c，请先安装（Debian/Ubuntu: apt install -y curl tar coreutils）"; done
case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) die "不支持的架构: $(uname -m)（官方只提供 linux-amd64 / linux-arm64）" ;;
esac
[ "$(uname -s)" = Linux ] || die "只支持 Linux 服务端"

# ---------- 下载官方最新版并验哈希 ----------
API="https://api.github.com/repos/AFK-in-RL/tsubasa/releases/latest"
TAG="$(curl -fsSL "$API" | sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
[ -n "$TAG" ] || die "拿不到 tsubasa 最新版本（GitHub API 不通？）"
VER="${TAG#v}"
TARBALL="tsubasa-${VER}-linux-${ARCH}.tar.gz"
BASE="https://github.com/AFK-in-RL/tsubasa/releases/download/${TAG}"
say "tsubasa 最新版: ${TAG}（linux-${ARCH}）"

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fsSL -o "${TMP}/${TARBALL}" "${BASE}/${TARBALL}" || die "下载失败: ${BASE}/${TARBALL}"
curl -fsSL -o "${TMP}/SHA256SUMS-${VER}" "${BASE}/SHA256SUMS-${VER}" || die "下载 SHA256SUMS 失败"
( cd "$TMP" && sha256sum -c --ignore-missing "SHA256SUMS-${VER}" >/dev/null ) \
  || die "SHA256 校验失败，已中止（不要绕过，请重试或到官方仓库核对）"
say "SHA256 校验通过"
tar -xzf "${TMP}/${TARBALL}" -C "$TMP"
SRC_BIN="$(find "$TMP" -name tsubasa-tun -type f | head -1)"
[ -n "$SRC_BIN" ] || die "压缩包里没找到 tsubasa-tun"

run install -d -m755 "$BIN_DIR" "$ETC_DIR" "$UNIT_DIR"
run install -m755 "$SRC_BIN" "${BIN_DIR}/tsubasa-tun"

# ---------- 密码：已有则保留（幂等），--force 才换 ----------
PASSWORD=""
if [ -f "$ENV_FILE" ] && [ "$FORCE" = 0 ]; then
  PASSWORD="$(sed -n 's/^TSUBASA_PASSWORD=//p' "$ENV_FILE" | head -1)"
  [ -n "$PASSWORD" ] && say "检测到已有配置，保留原密码（换密码加 --force）"
fi
if [ -z "$PASSWORD" ]; then
  if command -v openssl >/dev/null 2>&1; then
    PASSWORD="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c 48)"
  else
    PASSWORD="$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 48)"
  fi
  [ "${#PASSWORD}" -ge 32 ] || die "随机密码生成失败"
fi

# ---------- 配置与 systemd ----------
if [ "$ACTION" = upgrade ] && [ -f "$ENV_FILE" ]; then
  say "升级模式：保留现有配置 ${ENV_FILE}"
else
  umask 077
  cat > "${ENV_FILE}.tmp" <<EOF
TSUBASA_PASSWORD=${PASSWORD}
TSUBASA_FLAGS=-mode server -listen :${PORT}-${PORT_END} -tun-addr 10.9.0.1/24 -gateway -fec -streams -multi -obfs
EOF
  run mv "${ENV_FILE}.tmp" "$ENV_FILE"
  run chmod 600 "$ENV_FILE"
fi

cat > "${TMP}/${SERVICE}.service" <<EOF
[Unit]
Description=tsubasa TUN VPN server (installed by install-tsubasa.sh)
Documentation=https://github.com/AFK-in-RL/tsubasa
After=network-online.target
Wants=network-online.target

[Service]
Type=exec
EnvironmentFile=/etc/tsubasa/tun.env
ExecStart=/usr/local/bin/tsubasa-tun \$TSUBASA_FLAGS
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5s
KillSignal=SIGTERM
TimeoutStopSec=20s
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE
DeviceAllow=/dev/net/tun rw
NoNewPrivileges=yes
ProtectHome=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
EOF
run install -m644 "${TMP}/${SERVICE}.service" "${UNIT_DIR}/${SERVICE}.service"

# ---------- 防火墙 ----------
if [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi '^Status: active'; then
    ufw allow "${PORT}:${PORT_END}/udp" >/dev/null && say "ufw 已放行 UDP ${PORT}-${PORT_END}"
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${PORT}-${PORT_END}/udp" >/dev/null
    firewall-cmd --reload >/dev/null && say "firewalld 已放行 UDP ${PORT}-${PORT_END}"
  else
    say "未检测到启用的 ufw/firewalld；若云厂商有安全组，请手动放行 UDP ${PORT}-${PORT_END}"
  fi
fi

# ---------- 启动并验证 ----------
if [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
  command -v systemctl >/dev/null 2>&1 || die "没有 systemd，无法托管服务（可手动运行 ${BIN_DIR}/tsubasa-tun，参数见 ${ENV_FILE}）"
  systemctl daemon-reload
  systemctl enable --now "$SERVICE" >/dev/null 2>&1 || systemctl restart "$SERVICE"
  sleep 2
  if systemctl is-active --quiet "$SERVICE"; then
    say "服务 ${SERVICE} 已启动（systemctl status ${SERVICE} / journalctl -u ${SERVICE} -f 看日志）"
  else
    journalctl -u "$SERVICE" -n 20 --no-pager >&2 || true
    die "服务启动失败，日志如上（常见原因: /dev/net/tun 不可用、端口被占）"
  fi
else
  say "沙盒/dry-run 模式：跳过 systemd 启动与防火墙"
fi

# ---------- 输出分享链接 ----------
if [ -z "$HOST" ]; then
  HOST="$(curl -fsS --max-time 5 https://api.ipify.org 2>/dev/null || curl -fsS --max-time 5 https://icanhazip.com 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}')"
fi
[ -n "$HOST" ] || HOST="你的服务器IP"
urlencode() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n' | sed 's/../%&/g' | tr 'a-f' 'A-F'; }
# 密码本身是字母数字无需编码；节点名编码
LINK="tsubasa://${PASSWORD}@${HOST}:${PORT}?obfs=tls&paths=4#$(urlencode "$NAME")"

say ""
say "================ 安装完成 ================"
say "节点链接（粘贴到 Bettbox 导入，或 yamabiko 面板）:"
say ""
say "$LINK"
say ""
if command -v qrencode >/dev/null 2>&1; then
  qrencode -t ANSIUTF8 "$LINK" || true
fi
say "提醒: 链接含密码，别公开分享；云厂商安全组记得放行 UDP ${PORT}-${PORT_END}。"
say "管理: systemctl status|restart ${SERVICE}；升级: bash $0 --upgrade；卸载: bash $0 --uninstall"
