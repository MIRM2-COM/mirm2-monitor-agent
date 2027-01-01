#!/bin/sh
# MIRM2.COM 云主机资源监控插件 · 一键安装脚本
# 版权归属：MIRM2.COM 原创，仅用于本站使用。
set -eu

REPO_RAW="https://raw.githubusercontent.com/MIRM2-COM/mirm2-monitor-agent/main"
TICKET=""
ENDPOINT=""
AGENT_URL=""

while [ $# -gt 0 ]; do
  case "$1" in
    --ticket=*)
      TICKET="${1#*=}"
      shift
      ;;
    --ticket)
      TICKET="${2:-}"
      shift 2
      ;;
    --endpoint=*)
      ENDPOINT="${1#*=}"
      shift
      ;;
    --endpoint)
      ENDPOINT="${2:-}"
      shift 2
      ;;
    --repo-raw=*)
      REPO_RAW="${1#*=}"
      shift
      ;;
    --repo-raw)
      REPO_RAW="${2:-}"
      shift 2
      ;;
    --agent-url=*)
      AGENT_URL="${1#*=}"
      shift
      ;;
    *)
      echo "未知参数：$1" >&2
      exit 1
      ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  echo "请使用 root 权限执行安装命令。" >&2
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "缺少 curl 命令，请先安装 curl。" >&2
  exit 1
fi
if ! command -v awk >/dev/null 2>&1; then
  echo "缺少 awk 命令，请先安装 awk。" >&2
  exit 1
fi

if [ -z "$TICKET" ] || [ -z "$ENDPOINT" ]; then
  echo "缺少安装票据或 MIRM2.COM 平台地址，请回到云主机控制面板重新生成部署命令。" >&2
  exit 1
fi

ENDPOINT="${ENDPOINT%/}"
if ! printf '%s' "$ENDPOINT" | grep -Eq '^https?://[A-Za-z0-9._-]+(:[0-9]+)?$'; then
  echo "MIRM2.COM 平台地址格式不正确。" >&2
  exit 1
fi
if ! printf '%s' "$TICKET" | grep -Eq '^[A-Za-z0-9._-]+$'; then
  echo "安装票据格式不正确。" >&2
  exit 1
fi

if [ -z "$AGENT_URL" ]; then
  AGENT_URL="$REPO_RAW/agent.sh"
fi

pause_before_install() {
  cat <<'MIRM2_BANNER'
+==============================================================================+
|                                                                              |
|   __  __ ___ ____  __  __  ____          ____   ___  __  __                  |
|  |  \/  |_ _|  _ \|  \/  |___ \        / ___| / _ \|  \/  |                  |
|  | |\/| || || |_) | |\/| | __) |      | |    | | | | |\/| |                  |
|  | |  | || ||  _ <| |  | |/ __/       | |___ | |_| | |  | |                  |
|  |_|  |_|___|_| \_\ |  |_|_____|       \____| \___/|_|  |_|                  |
|                                                                              |
|                       M I R M 2 . C O M                                      |
|                     https://www.mirm2.com                                    |
|                                                                              |
|       Cloud Host Monitor Agent  |  Real-time Resource Monitoring             |
|                                                                              |
+==============================================================================+
|                 Press any key to continue installation                       |
|                        Press Ctrl+C to cancel                                |
+==============================================================================+
MIRM2_BANNER
  if [ ! -r /dev/tty ]; then
    return 0
  fi
  SAVED_TTY=""
  if command -v stty >/dev/null 2>&1; then
    SAVED_TTY="$(stty -g < /dev/tty 2>/dev/null || true)"
    stty -icanon -echo min 1 time 0 < /dev/tty 2>/dev/null || true
  fi
  if command -v dd >/dev/null 2>&1; then
    dd bs=1 count=1 < /dev/tty >/dev/null 2>&1 || true
  else
    IFS= read -r _mirm2_key < /dev/tty 2>/dev/null || true
  fi
  if [ -n "$SAVED_TTY" ]; then
    stty "$SAVED_TTY" < /dev/tty 2>/dev/null || true
  fi
  printf '\n'
}

pause_before_install

TMP_DIR="$(mktemp -d 2>/dev/null || mktemp -d -t mirm2-monitor)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM

echo "[1/4] 下载 MIRM2.COM 资源监控插件..."
if ! curl -fsSL --max-time 30 "$AGENT_URL" -o "$TMP_DIR/agent.sh"; then
  echo "MIRM2.COM 资源监控插件下载失败，请检查服务器网络后重试。" >&2
  exit 1
fi
if ! sh -n "$TMP_DIR/agent.sh"; then
  echo "MIRM2.COM 资源监控插件校验失败，下载内容不完整。" >&2
  exit 1
fi

HOSTNAME="$(tr -cd 'A-Za-z0-9._-' < /proc/sys/kernel/hostname 2>/dev/null | cut -c1-128)"
if [ -z "$HOSTNAME" ]; then HOSTNAME="linux-host"; fi

echo "[2/4] 校验主机绑定票据..."
PAYLOAD=$(printf '{"ticket":"%s","hostname":"%s","agent_version":"1.0.0"}' "$TICKET" "$HOSTNAME")
if ! RESP="$(curl -fsS --max-time 20 -X POST -H 'Content-Type: application/json' --data "$PAYLOAD" "$ENDPOINT/api/cloudhost-monitor?action=install" 2>/dev/null)"; then
  echo "绑定失败：无法连接 MIRM2.COM 平台，请检查服务器网络。" >&2
  exit 1
fi

TOKEN="$(printf '%s' "$RESP" | tr -d '\r\n' | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([a-f0-9][a-f0-9]*\)".*/\1/p')"
INSTANCE_CODE="$(printf '%s' "$RESP" | tr -d '\r\n' | sed -n 's/.*"instance_code"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
if ! printf '%s' "$TOKEN" | grep -Eq '^[a-f0-9]{64}$'; then
  echo "绑定失败：$RESP" >&2
  exit 1
fi
if [ -z "$INSTANCE_CODE" ]; then
  echo "绑定失败：未获取到主机实例信息。" >&2
  exit 1
fi

INSTALL_DIR="/opt/mirm2-monitor-agent"
CONFIG_FILE="/etc/mirm2-monitor-agent.conf"
AGENT_PATH="$INSTALL_DIR/agent.sh"
SERVICE_FILE="/etc/systemd/system/mirm2-monitor-agent.service"
REPORT_URL="$ENDPOINT/api/cloudhost-monitor?action=report"

echo "[3/4] 写入插件配置..."
mkdir -p "$INSTALL_DIR"
cp "$TMP_DIR/agent.sh" "$AGENT_PATH"
chmod 755 "$AGENT_PATH"
umask 077
cat > "$CONFIG_FILE" <<EOF
ENDPOINT='$ENDPOINT'
REPORT_URL='$REPORT_URL'
INSTANCE_CODE='$INSTANCE_CODE'
TOKEN='$TOKEN'
INTERVAL='5'
AGENT_VERSION='1.0.0'
EOF
chmod 600 "$CONFIG_FILE"

echo "[4/4] 注册并启动监控服务..."
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=MIRM2.COM Cloud Host Monitor Service
After=network-online.target

[Service]
Type=simple
ExecStart=/bin/sh $AGENT_PATH --config $CONFIG_FILE
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable mirm2-monitor-agent >/dev/null 2>&1 || true
  if ! systemctl restart mirm2-monitor-agent; then
    echo "监控服务启动失败，请执行 systemctl status mirm2-monitor-agent 查看原因。" >&2
    exit 1
  fi
  echo "安装完成：已绑定 MIRM2.COM 主机 $INSTANCE_CODE，并已通过 systemd 启动 MIRM2.COM 资源监控服务。"
else
  if [ -f /run/mirm2-monitor-agent.pid ]; then
    OLD_PID="$(cat /run/mirm2-monitor-agent.pid 2>/dev/null || true)"
    if [ -n "$OLD_PID" ]; then kill "$OLD_PID" 2>/dev/null || true; fi
    sleep 1
  fi
  nohup sh "$AGENT_PATH" --config "$CONFIG_FILE" >> /var/log/mirm2-monitor-agent.log 2>&1 &
  echo $! > /run/mirm2-monitor-agent.pid
  echo "安装完成：已绑定 MIRM2.COM 主机 $INSTANCE_CODE，并已在后台启动 MIRM2.COM 资源监控服务（日志：/var/log/mirm2-monitor-agent.log）。"
fi

echo "请回到 MIRM2.COM 云主机控制面板展开“资源监控”查看实时数据，首次数据约 5 秒后出现。"
