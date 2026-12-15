#!/usr/bin/env bash
# ==============================================================================
#  05 - 开启 / 关闭 定时任务（crontab）
# ==============================================================================
#  把 config.env 里的三个 cron 表达式写进当前用户的 crontab，
#  用一对标记注释包住，方便重复执行 / 删除。
#
#  用法:
#    bash scripts/05-enable-schedule.sh           # 安装/更新定时任务
#    bash scripts/05-enable-schedule.sh --remove  # 移除定时任务
#    bash scripts/05-enable-schedule.sh --print   # 只打印将要写入的内容
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

banner "定时任务 (crontab)"

load_config

BEGIN_MARK="# >>> alipay-automation >>>"
END_MARK="# <<< alipay-automation <<<"

build_block() {
  echo "$BEGIN_MARK"
  if [[ "${CRON_ENABLED:-true}" == "true" ]]; then
    echo "${CRON_COLLECT_MORNING} cd \"${PROJECT_DIR}\" && /bin/bash scripts/run-task.sh forest >> \"${LOG_DIR}/cron.log\" 2>&1"
    echo "${CRON_COLLECT_EVENING} cd \"${PROJECT_DIR}\" && /bin/bash scripts/run-task.sh forest >> \"${LOG_DIR}/cron.log\" 2>&1"
    echo "${CRON_MANOR} cd \"${PROJECT_DIR}\" && /bin/bash scripts/run-task.sh manor >> \"${LOG_DIR}/cron.log\" 2>&1"
  else
    echo "# CRON_ENABLED=false —— 定时任务已停用"
  fi
  echo "$END_MARK"
}

BLOCK="$(build_block)"

if [[ "${1:-}" == "--print" ]]; then
  echo "$BLOCK"
  exit 0
fi

command -v crontab >/dev/null 2>&1 || die "找不到 crontab 命令。请先安装 cron: sudo apt install cron"

# 取当前 crontab 并去掉旧块
CUR="$(crontab -l 2>/dev/null || true)"
CLEAN="$(printf '%s\n' "$CUR" | awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
  $0 == b { skip=1; next }
  $0 == e { skip=0; next }
  !skip { print }
')"

if [[ "${1:-}" == "--remove" ]]; then
  printf '%s\n' "$CLEAN" | crontab -
  ok "已从 crontab 移除 alipay-automation 定时任务"
  crontab -l 2>/dev/null | sed 's/^/    /' || true
  exit 0
fi

# 组装新 crontab
TMP="$(mktemp)"
{
  printf '%s\n' "$CLEAN"
  printf '%s\n' "$BLOCK"
} > "$TMP"
crontab "$TMP" || die "crontab 写入失败"
rm -f "$TMP"

ok "已写入 crontab:"
crontab -l 2>/dev/null | sed 's/^/    /'

echo
log_info "确认 cron 服务在运行:"
if systemctl is-active --quiet cron 2>/dev/null || systemctl is-active --quiet crond 2>/dev/null; then
  ok "cron 服务运行中"
else
  warn "未检测到运行中的 cron 服务。请执行: sudo systemctl enable --now cron"
fi

echo
echo "提示: 定时任务按服务器本地时区执行，当前时区: $(date +%Z) $(date +%z)"
echo "     改时间请编辑 config/config.env 后重新执行本脚本。"
