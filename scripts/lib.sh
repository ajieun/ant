#!/usr/bin/env bash
# ==============================================================================
#  支付宝偷能量 / 喂小鸡  —— 公共库
# ==============================================================================
#  所有脚本 source 本文件。提供：日志、颜色、ADB 封装、容器管理、配置加载。
# ==============================================================================

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_DIR="$PROJECT_DIR/config"
LOG_DIR="$PROJECT_DIR/logs"
APK_DIR="$PROJECT_DIR/apk"

mkdir -p "$LOG_DIR" "$APK_DIR"

# ---------------------------------------------------------------- 颜色 ------
if [[ -t 1 ]]; then
  C_RED='\033[0;31m'; C_GRN='\033[0;32m'; C_YLW='\033[0;33m'
  C_BLU='\033[0;34m'; C_CYN='\033[0;36m'; C_BLD='\033[1m'; C_RST='\033[0m'
else
  C_RED=''; C_GRN=''; C_YLW=''; C_BLU=''; C_CYN=''; C_BLD=''; C_RST=''
fi

# ---------------------------------------------------------------- 日志 ------
LOG_TARGET="${LOG_TARGET:-}"

_log() {
  local level="$1"; shift
  local msg="$*"
  local stamp; stamp="$(date '+%Y-%m-%d %H:%M:%S')"
  local color=''; case "$level" in
    ERROR) color="$C_RED" ;; WARN) color="$C_YLW" ;;
    INFO)  color="$C_BLU" ;; OK)   color="$C_GRN" ;; DEBUG) color="$C_CYN" ;;
  esac
  printf '%s[%s] [%s] %s%s\n' "$color" "$level" "$stamp" "$msg" "$C_RST"
  if [[ -n "$LOG_TARGET" ]]; then
    local d; d="$(dirname "$LOG_TARGET")"
    [[ -d "$d" ]] && printf '%s[%s] %s\n' "$stamp" "$level" "$msg" >> "$LOG_TARGET"
  fi
}

log_info()  { _log INFO  "$@"; }
log_ok()    { _log OK    "$@"; }
log_warn()  { _log WARN  "$@"; }
log_error() { _log ERROR "$@" >&2; }
log_debug() { [[ "${DEBUG:-0}" == "1" ]] && _log DEBUG "$@" || true; }

banner() {
  echo
  printf '%s══════════════════════════════════════════════════════════════════%s\n' "$C_CYN" "$C_RST"
  printf '%s  %s%s\n' "$C_BLD$C_CYN" "$1" "$C_RST"
  printf '%s══════════════════════════════════════════════════════════════════%s\n' "$C_CYN" "$C_RST"
  echo
}

step() { printf '%s▸ %s%s\n' "$C_BLU$C_BLD" "$*" "$C_RST"; }
ok()   { printf '%s✔ %s%s\n' "$C_GRN$C_BLD" "$*" "$C_RST"; }
warn() { printf '%s! %s%s\n' "$C_YLW$C_BLD" "$*" "$C_RST"; }
fail() { printf '%s✘ %s%s\n' "$C_RED$C_BLD" "$*" "$C_RST"; }
die()  { log_error "$*"; exit 1; }

# ------------------------------------------------------------ 配置加载 ------
load_config() {
  local cfg="$CONFIG_DIR/config.env"
  [[ -f "$cfg" ]] || die "找不到配置文件 $cfg，请先运行 scripts/00-init-config.sh"
  set -a
  # shellcheck disable=SC1090
  source "$cfg"
  set +a
  log_debug "已加载配置 $cfg"
}

# ------------------------------------------------------------ 容器管理 ------
require_docker() {
  command -v docker >/dev/null 2>&1 || die "未找到 docker 命令，请先安装 Docker。"
  docker info >/dev/null 2>&1 || die "无法连接 Docker 守护进程（可能需要 sudo）。"
}

container_exists()  { docker ps -a --format '{{.Names}}' | grep -qx "$1"; }
container_running() { [[ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == "true" ]]; }

# ------------------------------------------------------------ ADB 封装 ------
# 宿主机 adb 通过 loopback + SSH 隧道连接容器内 Android。
# 优先使用 ADB_SERIAL，其次 ADB_HOST:ADB_PORT，最后默认。
adb() {
  if [[ -n "${ADB_TARGET_OVERRIDE:-}" ]]; then
    # 控制台容器内使用：设备地址为 compose 网络里的 alipay-redroid:5555
    command adb -s "$ADB_TARGET_OVERRIDE" "$@"
  elif [[ -n "${ADB_SERIAL:-}" ]]; then
    command adb -s "$ADB_SERIAL" "$@"
  elif [[ -n "${ADB_HOST:-}" ]]; then
    command adb -H "${ADB_HOST}" -P "${ADB_PORT:-5037}" "$@"
  else
    command adb "$@"
  fi
}

require_adb() {
  command -v adb >/dev/null 2>&1 || die "未找到 adb，请安装: apt install android-tools-adb"
}

# 等待容器内 Android 启动完成
wait_for_boot() {
  local timeout="${1:-300}" waited=0
  step "等待 Android 启动完成（最长 ${timeout}s）..."
  while (( waited < timeout )); do
    if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n ')" == "1" ]]; then
      ok "Android 已启动完成（耗时 ${waited}s）"
      return 0
    fi
    sleep 5; waited=$((waited + 5))
    (( waited % 30 == 0 )) && log_info "仍在启动... 已等待 ${waited}s"
  done
  fail "Android 在 ${timeout}s 内未启动完成，参考 docs/TROUBLESHOOTING.md"
  return 1
}

# -------------------------------------------------------------- 工具函数 ----
download() {
  local url="$1" dest="$2" tries="${3:-3}" i
  for i in $(seq 1 "$tries"); do
    if curl -fSL --connect-timeout 20 --max-time 900 -o "$dest" "$url"; then
      return 0
    fi
    warn "下载失败 (第 ${i}/${tries} 次): $url"
    sleep $((i * 3))
  done
  return 1
}

human_size() { numfmt --to=iec --suffix=B "${1:-0}" 2>/dev/null || echo "${1:-0}B"; }

# 读取容器内文件到宿主机
pull_from_container() {
  local container="$1" remote="$2" local="$3"
  docker cp "$container:$remote" "$local"
}

# 在容器内执行 shell
in_container() {
  local container="$1"; shift
  docker exec "$container" "$@"
}

# ------------------------------------------------------------ Compose ------
# 兼容 docker compose v2 与老版 docker-compose
compose() {
  if docker compose version >/dev/null 2>&1; then
    docker compose "$@"
  elif command -v docker-compose >/dev/null 2>&1; then
    docker-compose "$@"
  else
    die "未找到 docker compose（v2）或 docker-compose"
  fi
}

# 检查 adb 是否已连接，未连接则尝试 connect
adb_connect() {
  local target="${ADB_TARGET_OVERRIDE:-${ADB_BIND:-127.0.0.1}:${ADB_PORT:-5555}}"
  if adb get-state >/dev/null 2>&1; then
    log_debug "adb 已连接: $(adb get-state 2>/dev/null)"
    return 0
  fi
  step "连接 adb: $target"
  adb connect "$target" >/dev/null 2>&1 || true
  sleep 2
  if adb get-state >/dev/null 2>&1; then
    ok "adb 已连接: $target"
    return 0
  fi
  warn "adb 连接失败: $target"
  return 1
}

# ------------------------------------------------------------ 通知 --------
# 简单通知：none | bark | webhook | telegram
notify() {
  local title="${1:-支付宝自动化}" body="${2:-}"
  case "${NOTIFY_CHANNEL:-none}" in
    bark)
      [[ -n "${BARK_DEVICE_KEY:-}" ]] || return 0
      local srv="${BARK_SERVER:-https://api.day.app}"
      curl -s -m 15 --get --data-urlencode "title=$title" --data-urlencode "body=$body" \
        "$srv/${BARK_DEVICE_KEY}" >/dev/null 2>&1 || true
      ;;
    webhook)
      [[ -n "${WEBHOOK_URL:-}" ]] || return 0
      curl -s -m 15 -H 'Content-Type: application/json' \
        -d "{\"title\":\"$title\",\"body\":\"$body\"}" "$WEBHOOK_URL" >/dev/null 2>&1 || true
      ;;
    telegram)
      [[ -n "${TELEGRAM_BOT_TOKEN:-}" && -n "${TELEGRAM_CHAT_ID:-}" ]] || return 0
      curl -s -m 15 --get \
        --data-urlencode "text=[$title] $body" \
        "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage?chat_id=${TELEGRAM_CHAT_ID}" >/dev/null 2>&1 || true
      ;;
    *) return 0 ;;
  esac
}
