#!/bin/sh
# MIRM2.COM 云主机资源监控组件 v1.0.0
# 版权归属：MIRM2.COM 原创，仅用于本站使用。
set -u

CONFIG_FILE="/etc/mirm2-monitor-agent.conf"
while [ $# -gt 0 ]; do
  case "$1" in
    --config)
      CONFIG_FILE="${2:-$CONFIG_FILE}"
      shift 2
      ;;
    --config=*)
      CONFIG_FILE="${1#--config=}"
      shift
      ;;
    *)
      shift
      ;;
  esac
done

if [ ! -r "$CONFIG_FILE" ]; then
  echo "MIRM2.COM monitor: config not readable: $CONFIG_FILE" >&2
  exit 1
fi

# shellcheck disable=SC1090
. "$CONFIG_FILE"

ENDPOINT="${ENDPOINT:-}"
REPORT_URL="${REPORT_URL:-}"
INSTANCE_CODE="${INSTANCE_CODE:-}"
TOKEN="${TOKEN:-}"
INTERVAL="${INTERVAL:-5}"
AGENT_VERSION="${AGENT_VERSION:-1.0.0}"

if [ -z "$REPORT_URL" ] && [ -n "$ENDPOINT" ]; then
  REPORT_URL="$ENDPOINT/api/cloudhost-monitor?action=report"
fi
if [ -z "$REPORT_URL" ] || [ -z "$TOKEN" ]; then
  echo "MIRM2.COM monitor: missing REPORT_URL or TOKEN" >&2
  exit 1
fi

case "$INTERVAL" in
  ''|*[!0-9]*) INTERVAL=5 ;;
esac
if [ "$INTERVAL" -lt 1 ]; then INTERVAL=1; fi
if [ "$INTERVAL" -gt 300 ]; then INTERVAL=300; fi

HOSTNAME="$(tr -cd 'A-Za-z0-9._-' < /proc/sys/kernel/hostname 2>/dev/null | cut -c1-128)"
if [ -z "$HOSTNAME" ]; then HOSTNAME="linux-host"; fi

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo '-')" "$*"
}

cpu_total_idle() {
  awk '/^cpu / { total=$2+$3+$4+$5+$6+$7+$8+$9; idle=$5+$6; printf "%.0f %.0f\n", total, idle; exit }' /proc/stat 2>/dev/null || echo "0 0"
}

disk_sectors() {
  awk '$3 ~ /^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|hd[a-z]+|nvme[0-9]+n[0-9]+)$/ { rd+=$6; wr+=$10 } END { printf "%.0f %.0f\n", rd+0, wr+0 }' /proc/diskstats 2>/dev/null || echo "0 0"
}

net_bytes() {
  awk -F'[: ]+' 'NR>2 { if ($2 == "lo") next; rx+=$3; tx+=$11 } END { printf "%.0f %.0f\n", rx+0, tx+0 }' /proc/net/dev 2>/dev/null || echo "0 0"
}

mem_values() {
  awk '/^MemTotal:/ { t=$2 } /^MemAvailable:/ { a=$2 } /^MemFree:/ { f=$2 } /^Buffers:/ { b=$2 } /^Cached:/ { c=$2 } END { if (a == "") a = f + b + c; u = t - a; if (u < 0) u = 0; printf "%.0f %.0f %.0f\n", t, a, u }' /proc/meminfo 2>/dev/null || echo "0 0 0"
}

if [ ! -r /proc/stat ] || [ ! -r /proc/meminfo ]; then
  log "unsupported host: /proc/stat or /proc/meminfo not readable"
  exit 1
fi

set -- $(cpu_total_idle); PREV_CPU_TOTAL=${1:-0}; PREV_CPU_IDLE=${2:-0}
set -- $(disk_sectors); PREV_DISK_RD=${1:-0}; PREV_DISK_WR=${2:-0}
set -- $(net_bytes); PREV_NET_RX=${1:-0}; PREV_NET_TX=${2:-0}

log "MIRM2.COM monitor started: version=$AGENT_VERSION instance=$INSTANCE_CODE interval=${INTERVAL}s"

while :; do
  sleep "$INTERVAL"

  set -- $(cpu_total_idle); CUR_CPU_TOTAL=${1:-0}; CUR_CPU_IDLE=${2:-0}
  set -- $(disk_sectors); CUR_DISK_RD=${1:-0}; CUR_DISK_WR=${2:-0}
  set -- $(net_bytes); CUR_NET_RX=${1:-0}; CUR_NET_TX=${2:-0}

  CPU_DELTA_TOTAL=$((CUR_CPU_TOTAL - PREV_CPU_TOTAL))
  CPU_DELTA_IDLE=$((CUR_CPU_IDLE - PREV_CPU_IDLE))
  if [ "$CPU_DELTA_TOTAL" -gt 0 ] && [ "$CPU_DELTA_IDLE" -ge 0 ] && [ "$CPU_DELTA_IDLE" -le "$CPU_DELTA_TOTAL" ]; then
    CPU_PERCENT=$(awk -v dt="$CPU_DELTA_TOTAL" -v di="$CPU_DELTA_IDLE" 'BEGIN { p=(1-di/dt)*100; if (p<0) p=0; if (p>100) p=100; printf "%.2f", p }' || echo "0.00")
  else
    CPU_PERCENT="0.00"
  fi

  DISK_RD_DELTA=$((CUR_DISK_RD - PREV_DISK_RD))
  DISK_WR_DELTA=$((CUR_DISK_WR - PREV_DISK_WR))
  if [ "$DISK_RD_DELTA" -lt 0 ]; then DISK_RD_DELTA=0; fi
  if [ "$DISK_WR_DELTA" -lt 0 ]; then DISK_WR_DELTA=0; fi
  DISK_READ_KBPS=$(awk -v d="$DISK_RD_DELTA" -v s="$INTERVAL" 'BEGIN { printf "%.2f", d*512/1024/s }' || echo "0.00")
  DISK_WRITE_KBPS=$(awk -v d="$DISK_WR_DELTA" -v s="$INTERVAL" 'BEGIN { printf "%.2f", d*512/1024/s }' || echo "0.00")

  NET_RX_DELTA=$((CUR_NET_RX - PREV_NET_RX))
  NET_TX_DELTA=$((CUR_NET_TX - PREV_NET_TX))
  if [ "$NET_RX_DELTA" -lt 0 ]; then NET_RX_DELTA=0; fi
  if [ "$NET_TX_DELTA" -lt 0 ]; then NET_TX_DELTA=0; fi
  NET_RX_KBPS=$(awk -v d="$NET_RX_DELTA" -v s="$INTERVAL" 'BEGIN { printf "%.2f", d/1024/s }' || echo "0.00")
  NET_TX_KBPS=$(awk -v d="$NET_TX_DELTA" -v s="$INTERVAL" 'BEGIN { printf "%.2f", d/1024/s }' || echo "0.00")

  set -- $(mem_values); MEM_TOTAL_KB=${1:-0}; MEM_AVAIL_KB=${2:-0}; MEM_USED_KB=${3:-0}
  MEM_TOTAL_MB=$((MEM_TOTAL_KB / 1024))
  MEM_USED_MB=$((MEM_USED_KB / 1024))
  if [ "$MEM_TOTAL_KB" -gt 0 ]; then
    MEM_PERCENT=$(awk -v u="$MEM_USED_KB" -v t="$MEM_TOTAL_KB" 'BEGIN { printf "%.2f", u*100/t }' || echo "0.00")
  else
    MEM_PERCENT="0.00"
  fi

  set -- $(df -Pk / 2>/dev/null | awk 'NR==2 { printf "%.0f %.0f\n", $3, $2 }')
  DISK_USED_KB=${1:-0}; DISK_TOTAL_KB=${2:-0}
  if [ "$DISK_TOTAL_KB" -gt 0 ]; then
    DISK_USED_PERCENT=$(awk -v u="$DISK_USED_KB" -v t="$DISK_TOTAL_KB" 'BEGIN { printf "%.2f", u*100/t }' || echo "0.00")
    DISK_TOTAL_GB=$(awk -v k="$DISK_TOTAL_KB" 'BEGIN { printf "%.2f", k/1048576 }' || echo "0.00")
  else
    DISK_USED_PERCENT="0.00"
    DISK_TOTAL_GB="0.00"
  fi

  set -- $(awk '{ printf "%s %s %s\n", $1, $2, $3 }' /proc/loadavg 2>/dev/null || echo "0 0 0")
  LOAD1=${1:-0}; LOAD5=${2:-0}; LOAD15=${3:-0}
  UPTIME_SECONDS=$(awk '{ printf "%.0f", $1 }' /proc/uptime 2>/dev/null || echo 0)

  PAYLOAD=$(printf '{"agent_version":"%s","hostname":"%s","cpu_percent":%s,"mem_percent":%s,"mem_used_mb":%d,"mem_total_mb":%d,"load1":%s,"load5":%s,"load15":%s,"disk_read_kbps":%s,"disk_write_kbps":%s,"disk_used_percent":%s,"disk_total_gb":%s,"net_rx_kbps":%s,"net_tx_kbps":%s,"uptime_seconds":%d}' \
    "$AGENT_VERSION" "$HOSTNAME" "$CPU_PERCENT" "$MEM_PERCENT" "$MEM_USED_MB" "$MEM_TOTAL_MB" \
    "$LOAD1" "$LOAD5" "$LOAD15" "$DISK_READ_KBPS" "$DISK_WRITE_KBPS" "$DISK_USED_PERCENT" "$DISK_TOTAL_GB" \
    "$NET_RX_KBPS" "$NET_TX_KBPS" "$UPTIME_SECONDS")

  RESP=$(curl -sS --max-time 8 -X POST \
    -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' \
    --data "$PAYLOAD" \
    "$REPORT_URL" 2>/dev/null || true)
  if printf '%s' "$RESP" | grep -Eq '"code"[[:space:]]*:[[:space:]]*0([,}]|$)'; then
    :
  else
    log "MIRM2.COM report failed: $(printf '%s' "$RESP" | cut -c1-200)"
  fi

  PREV_CPU_TOTAL=$CUR_CPU_TOTAL
  PREV_CPU_IDLE=$CUR_CPU_IDLE
  PREV_DISK_RD=$CUR_DISK_RD
  PREV_DISK_WR=$CUR_DISK_WR
  PREV_NET_RX=$CUR_NET_RX
  PREV_NET_TX=$CUR_NET_TX
done
