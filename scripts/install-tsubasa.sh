#!/usr/bin/env bash
# install-tsubasa.sh — 一键安装 tsubasa 服务端 (tsubasa-tun)，输出可直接导入
# Bettbox (MechanicF/Bettbox tsubasa fork) / yamabiko 的 tsubasa:// 分享链接。
#
# 用法:
#   curl -fsSL https://raw.githubusercontent.com/MechanicF/Bettbox/nep/tsubasa-outbound/scripts/install-tsubasa.sh | sudo bash
#   sudo bash install-tsubasa.sh [--port 15300] [--name 我的节点] [--host example.com]
#   NAT 环境（云厂商 NAT 机/家宽端口转发）:
#   sudo bash install-tsubasa.sh --host 对外域名或公网IP --listen-port 15300 --public-port 25300
#     本机监听 UDP 15300-15303，需在 NAT 面板/路由器把对外 UDP 25300-25303 转发到本机 15300-15303，
#     生成的链接里写的是对外端口。转发端口数不够时可用 --paths 1 只用一个端口（多路径收益打折）。
#   sudo bash install-tsubasa.sh --upgrade     # 只升级二进制，保留密码与配置
#   sudo bash install-tsubasa.sh --uninstall   # 卸载服务与二进制（保留 /etc/tsubasa 配置）
#   sudo bash install-tsubasa.sh --force       # 重新生成密码（旧链接失效）
# 参数: --port/--listen-port 起始监听端口(默认15300,四端口段顺延) --public-port 对外端口
#       --paths 路径数(默认4) --single-port 单端口 --name 节点名 --host 对外地址
#       --password 自定义密码(不传随机) --interactive 交互 --yes 跳过交互
#       无参数运行默认进交互（回车用默认，curl 管道从 /dev/tty 读，读不到走默认）。
# 支持发行版: Debian/Ubuntu、RHEL/CentOS/Rocky/Alma、Fedora、Arch、Alpine、openSUSE；
# init: systemd / OpenRC / sysvinit；防火墙: ufw / firewalld / iptables / nftables。
#
# 安全: 密码在本机随机生成，只打印给你，不回传任何地方；无遥测；
#       二进制只从官方 AFK-in-RL/tsubasa GitHub Release 下载并验 SHA256SUMS。
# 许可: tsubasa 为 PolyForm Noncommercial 1.0.0，仅限非商业使用。
set -euo pipefail

PORT=15300
PUBLIC_PORT=""
PATHS=4
NAME="tsubasa"
HOST=""
CUSTOM_PASSWORD=""
SINGLE_PORT=0
INTERACTIVE=0
[ $# -eq 0 ] && INTERACTIVE=1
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
    --port|--listen-port) PORT="${2:?--port 需要参数}"; shift 2 ;;
    --public-port) PUBLIC_PORT="${2:?--public-port 需要参数}"; shift 2 ;;
    --paths) PATHS="${2:?--paths 需要参数}"; shift 2 ;;
    --single-port) SINGLE_PORT=1; PATHS=1; shift ;;
    --password) CUSTOM_PASSWORD="${2:?--password 需要参数}"; shift 2 ;;
    --interactive) INTERACTIVE=1; shift ;;
    --yes|-y) INTERACTIVE=0; shift ;;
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

# ---------- 发行版 / 包管理器 / init 检测 ----------
OS_RELEASE="${TSUBASA_OS_RELEASE:-/etc/os-release}"
DISTRO_ID=""; DISTRO_LIKE=""
if [ -r "$OS_RELEASE" ]; then
  DISTRO_ID="$(sed -n 's/^ID=//p' "$OS_RELEASE" | head -1 | tr -d '"')"
  DISTRO_LIKE="$(sed -n 's/^ID_LIKE=//p' "$OS_RELEASE" | head -1 | tr -d '"')"
fi
PKG=""
case " $DISTRO_ID $DISTRO_LIKE " in
  *" debian "*|*" ubuntu "*) PKG=apt ;;
  *" rhel "*|*" centos "*|*" rocky "*|*" almalinux "*|*" fedora "*) command -v dnf >/dev/null 2>&1 && PKG=dnf || PKG=yum ;;
  *" arch "*) PKG=pacman ;;
  *" alpine "*) PKG=apk ;;
  *" suse "*|*" opensuse "*) PKG=zypper ;;
  *) for p in apt-get dnf yum pacman apk zypper; do command -v "$p" >/dev/null 2>&1 && { PKG="${p%-get}"; break; }; done ;;
esac
INIT="sysvinit"
if [ -d /run/systemd/system ] || command -v systemctl >/dev/null 2>&1; then INIT=systemd
elif command -v rc-service >/dev/null 2>&1 || [ -f /sbin/openrc ]; then INIT=openrc; fi
[ -n "${TSUBASA_INIT:-}" ] && INIT="$TSUBASA_INIT"
pkg_install() { # pkg_install <包名...>
  [ -n "$PKG" ] || return 1
  case "$PKG" in
    apt) run apt-get update -qq && run apt-get install -y -qq "$@" ;;
    dnf) run dnf install -y -q "$@" ;;
    yum) run yum install -y -q "$@" ;;
    pacman) run pacman -Sy --noconfirm --needed "$@" ;;
    apk) run apk add --no-cache "$@" ;;
    zypper) run zypper --non-interactive install "$@" ;;
  esac
}

# ---------- 交互模式：无参数时回车默认或输入自定义（curl 管道从 /dev/tty 读） ----------
if [ "$INTERACTIVE" = 1 ] && [ "$ACTION" = install ] && [ -r /dev/tty ]; then
  ask() { # ask <提示> <默认值> -> stdout
    local ans=""
    printf '%s [%s]: ' "$1" "$2" > /dev/tty
    IFS= read -r ans < /dev/tty || ans=""
    [ -n "$ans" ] && printf '%s' "$ans" || printf '%s' "$2"
  }
  say "交互安装（直接回车用默认值）:" > /dev/tty
  PORT="$(ask '起始监听端口（占用连续 paths 个 UDP 端口）' "$PORT")"
  PATHS="$(ask '多路径 paths（1=单端口模式）' "$PATHS")"
  NAME="$(ask '节点名' "$NAME")"
  HOST="$(ask '对外地址 域名/IP（留空自动检测公网 IP）' "$HOST")"
  PUBLIC_PORT="$(ask '对外端口（NAT 转发端口，留空同监听端口）' "$PUBLIC_PORT")"
  CUSTOM_PASSWORD="$(ask '自定义密码（留空随机生成）' "$CUSTOM_PASSWORD")"
fi

case "$PORT" in (*[!0-9]*|'') die "端口必须是数字: $PORT" ;; esac
case "$PATHS" in (*[!0-9]*|'') die "paths 必须是数字: $PATHS" ;; esac
[ "$PATHS" -ge 1 ] && [ "$PATHS" -le 8 ] || die "paths 需在 1-8"
[ -n "$PUBLIC_PORT" ] || PUBLIC_PORT="$PORT"
case "$PUBLIC_PORT" in (*[!0-9]*|'') die "对外端口必须是数字: $PUBLIC_PORT" ;; esac
[ "$PORT" -ge 1024 ] && [ $((PORT + PATHS - 1)) -le 65535 ] || die "监听端口段超出范围（占用 PORT..PORT+paths-1 个 UDP 端口）"
[ "$PUBLIC_PORT" -ge 1 ] && [ $((PUBLIC_PORT + PATHS - 1)) -le 65535 ] || die "对外端口段超出范围"
PORT_END=$((PORT + PATHS - 1))
PUBLIC_PORT_END=$((PUBLIC_PORT + PATHS - 1))

if [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ] && [ "$(id -u)" != 0 ]; then
  die "请用 root 运行: sudo bash $0 $*"
fi

# ---------- 卸载 ----------
if [ "$ACTION" = uninstall ]; then
  if [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
    case "$INIT" in
      systemd) systemctl disable --now "$SERVICE" 2>/dev/null || true ;;
      openrc) rc-service "$SERVICE" stop 2>/dev/null || true; rc-update del "$SERVICE" default 2>/dev/null || true ;;
      *) service "$SERVICE" stop 2>/dev/null || true; update-rc.d -f "$SERVICE" remove 2>/dev/null || chkconfig --del "$SERVICE" 2>/dev/null || true ;;
    esac
  fi
  run rm -f "${UNIT_DIR}/${SERVICE}.service" "${PREFIX}/etc/init.d/${SERVICE}" "${BIN_DIR}/tsubasa-tun"
  if [ "$INIT" = systemd ] && command -v systemctl >/dev/null 2>&1 && [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
    systemctl daemon-reload || true
  fi
  say "已卸载 ${SERVICE} 服务与二进制。配置保留在 ${ETC_DIR}（含密码），彻底删除请手动 rm -rf ${ETC_DIR}"
  exit 0
fi

# ---------- 依赖与架构 ----------
say "发行版: ${DISTRO_ID:-未知}（包管理器 ${PKG:-未识别}，init ${INIT}）"
MISSING=""
for c in curl tar sha256sum; do command -v "$c" >/dev/null 2>&1 || MISSING="$MISSING $c"; done
if [ -n "$MISSING" ]; then
  say "缺少依赖:$MISSING，尝试自动安装…"
  # coreutils 提供 sha256sum；各发行版包名基本一致
  pkg_install curl tar coreutils ca-certificates || die "依赖安装失败，请手动安装:$MISSING"
fi
command -v qrencode >/dev/null 2>&1 || pkg_install qrencode >/dev/null 2>&1 || true
case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  armv7*|armhf) die "armv7 暂无官方包（官方只提供 linux-amd64 / linux-arm64），请换 64 位系统/机器" ;;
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
if [ -n "$CUSTOM_PASSWORD" ]; then
  [ "${#CUSTOM_PASSWORD}" -ge 8 ] || die "自定义密码至少 8 位（建议 16 位以上随机）"
  PASSWORD="$CUSTOM_PASSWORD"; say "使用自定义密码"
elif [ -f "$ENV_FILE" ] && [ "$FORCE" = 0 ]; then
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
if [ "$INIT" = systemd ]; then
  run install -m644 "${TMP}/${SERVICE}.service" "${UNIT_DIR}/${SERVICE}.service"
elif [ "$INIT" = openrc ]; then
  cat > "${TMP}/${SERVICE}.openrc" <<'EOF'
#!/sbin/openrc-run
description="tsubasa TUN VPN server"
command="/usr/local/bin/tsubasa-tun"
command_background="yes"
pidfile="/run/tsubasa-tun.pid"
output_log="/var/log/tsubasa-tun.log"
error_log="/var/log/tsubasa-tun.log"
depend() { need net; after firewall; }
start_pre() {
  [ -f /etc/tsubasa/tun.env ] || { eerror "缺少 /etc/tsubasa/tun.env"; return 1; }
  . /etc/tsubasa/tun.env
  export TSUBASA_PASSWORD
  command_args="$TSUBASA_FLAGS"
}
EOF
  run install -d -m755 "${PREFIX}/etc/init.d"
  run install -m755 "${TMP}/${SERVICE}.openrc" "${PREFIX}/etc/init.d/${SERVICE}"
else
  cat > "${TMP}/${SERVICE}.sysv" <<'EOF'
#!/bin/sh
### BEGIN INIT INFO
# Provides:          tsubasa-tun
# Required-Start:    $network $remote_fs
# Required-Stop:     $network $remote_fs
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
# Short-Description: tsubasa TUN VPN server
### END INIT INFO
PIDFILE=/var/run/tsubasa-tun.pid
. /etc/tsubasa/tun.env 2>/dev/null
export TSUBASA_PASSWORD
case "$1" in
  start) start-stop-daemon --start --background --make-pidfile --pidfile "$PIDFILE" --exec /usr/local/bin/tsubasa-tun -- $TSUBASA_FLAGS 2>/dev/null || (nohup /usr/local/bin/tsubasa-tun $TSUBASA_FLAGS >/var/log/tsubasa-tun.log 2>&1 & echo $! > "$PIDFILE") ;;
  stop) [ -f "$PIDFILE" ] && kill "$(cat "$PIDFILE")" 2>/dev/null; rm -f "$PIDFILE" ;;
  restart) "$0" stop; sleep 1; "$0" start ;;
  status) [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null && echo running || echo stopped ;;
  *) echo "用法: $0 {start|stop|restart|status}"; exit 1 ;;
esac
EOF
  run install -d -m755 "${PREFIX}/etc/init.d"
  run install -m755 "${TMP}/${SERVICE}.sysv" "${PREFIX}/etc/init.d/${SERVICE}"
fi

# ---------- 防火墙 ----------
if [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi '^Status: active'; then
    ufw allow "${PORT}:${PORT_END}/udp" >/dev/null && say "ufw 已放行 UDP ${PORT}-${PORT_END}"
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${PORT}-${PORT_END}/udp" >/dev/null
    firewall-cmd --reload >/dev/null && say "firewalld 已放行 UDP ${PORT}-${PORT_END}"
  elif command -v nft >/dev/null 2>&1 && nft list ruleset 2>/dev/null | grep -q 'chain input'; then
    nft add rule inet filter input udp dport "${PORT}-${PORT_END}" accept 2>/dev/null \
      && say "nftables 已放行 UDP ${PORT}-${PORT_END}（运行时规则，持久化请写入 nftables 配置）" \
      || say "nftables 放行失败，请手动放行 UDP ${PORT}-${PORT_END}"
  elif command -v iptables >/dev/null 2>&1; then
    iptables -C INPUT -p udp --dport "${PORT}:${PORT_END}" -j ACCEPT 2>/dev/null \
      || iptables -I INPUT -p udp --dport "${PORT}:${PORT_END}" -j ACCEPT
    say "iptables 已放行 UDP ${PORT}-${PORT_END}（持久化请用 iptables-save/netfilter-persistent）"
  else
    say "未检测到启用的防火墙；若云厂商有安全组，请手动放行 UDP ${PORT}-${PORT_END}"
  fi
fi

# ---------- 启动并验证 ----------
if [ "$DRY_RUN" = 0 ] && [ -z "$PREFIX" ]; then
  case "$INIT" in
    systemd)
      systemctl daemon-reload
      systemctl enable --now "$SERVICE" >/dev/null 2>&1 || systemctl restart "$SERVICE"
      sleep 2
      systemctl is-active --quiet "$SERVICE" || { journalctl -u "$SERVICE" -n 20 --no-pager >&2 || true; die "服务启动失败，日志如上（常见原因: /dev/net/tun 不可用、端口被占）"; }
      say "服务 ${SERVICE} 已启动（systemctl status ${SERVICE} / journalctl -u ${SERVICE} -f 看日志）" ;;
    openrc)
      rc-update add "$SERVICE" default >/dev/null 2>&1 || true
      rc-service "$SERVICE" restart || rc-service "$SERVICE" start
      sleep 2
      rc-service "$SERVICE" status || die "服务启动失败，看 /var/log/tsubasa-tun.log"
      say "服务 ${SERVICE} 已启动（rc-service ${SERVICE} status，日志 /var/log/tsubasa-tun.log）" ;;
    *)
      update-rc.d "$SERVICE" defaults >/dev/null 2>&1 || chkconfig --add "$SERVICE" 2>/dev/null || true
      service "$SERVICE" restart || service "$SERVICE" start
      sleep 2
      service "$SERVICE" status || die "服务启动失败，看 /var/log/tsubasa-tun.log"
      say "服务 ${SERVICE} 已启动（service ${SERVICE} status，日志 /var/log/tsubasa-tun.log）" ;;
  esac
else
  say "沙盒/dry-run 模式：跳过服务启动与防火墙（init=${INIT}）"
fi

# ---------- NAT 检测与输出分享链接 ----------
LOCAL_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
PUBLIC_IP=""
for src in https://api.ipify.org https://icanhazip.com https://ifconfig.me/ip https://ipinfo.io/ip; do
  PUBLIC_IP="$(curl -fsS --max-time 5 "$src" 2>/dev/null | tr -d '[:space:]')" && [ -n "$PUBLIC_IP" ] && break
done
IS_NAT=0
if [ -n "$PUBLIC_IP" ] && [ -n "$LOCAL_IP" ] && [ "$PUBLIC_IP" != "$LOCAL_IP" ]; then IS_NAT=1; fi
case "$LOCAL_IP" in 10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*) IS_NAT=1 ;; esac
if [ -z "$HOST" ]; then HOST="$PUBLIC_IP"; fi
HOST_PLACEHOLDER=0
if [ -z "$HOST" ]; then HOST="你的公网IP或域名"; HOST_PLACEHOLDER=1; fi
urlencode() { # 保留 unreserved 字符，其余 percent-encode（UTF-8 字节）
  local s="$1" out="" c i
  for i in $(seq 1 "${#s}"); do c="$(printf '%s' "$s" | cut -c "$i")"
    case "$c" in [A-Za-z0-9._~-]) out="${out}${c}" ;; *) out="${out}$(printf '%s' "$c" | od -An -tx1 | tr -d ' \n' | sed 's/../%&/g' | tr 'a-f' 'A-F')" ;; esac
  done; printf '%s' "$out"; }
# 密码需 percent-encode（自定义密码可能含特殊字符）；节点名编码
LINK="tsubasa://$(urlencode "$PASSWORD")@${HOST}:${PUBLIC_PORT}?obfs=tls&paths=${PATHS}#$(urlencode "$NAME")"

say ""
say "================ 安装完成 ================"
say "节点链接（粘贴到 Bettbox 导入，或 yamabiko 面板）:"
say ""
say "$LINK"
say ""
if command -v qrencode >/dev/null 2>&1; then
  qrencode -t ANSIUTF8 "$LINK" || true
fi
if [ "$IS_NAT" = 1 ] || [ "$PUBLIC_PORT" != "$PORT" ]; then
  say "NAT 提示: 检测到本机 IP ${LOCAL_IP:-未知} 与公网 IP ${PUBLIC_IP:-未知} 不一致（或对外端口不同）。"
  say "请在 NAT 面板/路由器把对外 UDP ${PUBLIC_PORT}-${PUBLIC_PORT_END} 转发到本机 UDP ${PORT}-${PORT_END}，链接里已写对外端口。"
  say "转发端口数不够时可用 --single-port 只转发 1 个（多路径收益打折）；paths=${PATHS} 需转发 ${PATHS} 个连续 UDP 端口。"
fi
[ "$HOST_PLACEHOLDER" = 1 ] && say "警告: 没检测到公网 IP，链接里是占位地址，请把「你的公网IP或域名」换成真实对外地址，并确认 UDP 端口转发已配置（或重跑加 --host 对外地址）。"
say "提醒: 链接含密码，别公开分享；云厂商安全组记得放行 UDP ${PUBLIC_PORT}-${PUBLIC_PORT_END}（本机监听 ${PORT}-${PORT_END}）。"
say "管理: 服务 ${SERVICE}（init=${INIT}）；升级: bash $0 --upgrade；卸载: bash $0 --uninstall"
