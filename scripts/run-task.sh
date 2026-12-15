#!/usr/bin/env bash
# ==============================================================================
#  run-task.sh —— 触发一次自动化任务
# ==============================================================================
#  用法:
#    bash scripts/run-task.sh forest     # 收能量
#    bash scripts/run-task.sh manor      # 喂小鸡
#    bash scripts/run-task.sh all        # 两个都做
#
#  原理: 通过 adb intent 唤起 AutoJs6 的 RunIntentActivity，用它执行
#        /sdcard/脚本/ant-forest.js（或 ant-manor.js）。
#
#  说明: `am start` 返回后脚本在设备端异步运行，本脚本不会等它跑完。
#        需要看结果时加 --screenshot 参数（稍等后截屏保存到 logs/）。
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TASK="${1:-all}"
SCREENSHOT=0
[[ "${2:-}" == "--screenshot" ]] && SCREENSHOT=1

load_config
LOG_TARGET="$LOG_DIR/run-task-$(date +%Y%m%d).log"
export LOG_TARGET

banner "执行任务: $TASK"

require_adb
adb_connect || die "adb 未连接（容器没起？）"

if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n ')" != "1" ]]; then
  die "Android 尚未启动完成（sys.boot_completed != 1）"
fi

# 唤醒并解锁屏幕
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
sleep 1

# ---------------------------------------------------------------- 触发 ------
trigger_script() {
  local script_path="$1"
  log_info "触发脚本: $script_path"

  local out
  out="$(adb shell am start \
      -n "${AUTOJS_PACKAGE}/org.autojs.autojs.external.open.RunIntentActivity" \
      -a android.intent.action.VIEW \
      --es path "$script_path" 2>&1)"

  log_debug "am start 输出: $out"

  if echo "$out" | grep -qiE "Error|Exception|not found|does not exist"; then
    log_error "触发失败: $out"
    notify "支付宝自动化: 触发失败" "$script_path"
    return 1
  fi
  log_ok "已发送执行 Intent: $script_path"
  return 0
}

rc=0
case "$TASK" in
  forest)
    trigger_script "${AUTOJS_SCRIPT_DIR}/ant-forest.js" || rc=1
    ;;
  manor)
    trigger_script "${AUTOJS_SCRIPT_DIR}/ant-manor.js" || rc=1
    ;;
  all)
    trigger_script "${AUTOJS_SCRIPT_DIR}/ant-forest.js" || rc=1
    sleep 5
    trigger_script "${AUTOJS_SCRIPT_DIR}/ant-manor.js" || rc=1
    ;;
  *)
    die "未知任务: $TASK（可选: forest | manor | all）"
    ;;
esac

# ---------------------------------------------------------------- 记录 ------
if [[ $rc -eq 0 ]]; then
  log_ok "任务已提交: $TASK ($(date '+%F %T'))"
  notify "支付宝自动化" "已触发任务: $TASK"
else
  log_error "任务提交有失败项: $TASK"
fi

if [[ $SCREENSHOT -eq 1 ]]; then
  step "等待 60s 后截屏..."
  sleep 60
  shot="$LOG_DIR/screenshot-$(date +%Y%m%d-%H%M%S).png"
  if adb exec-out screencap -p > "$shot" 2>/dev/null; then
    ok "截图已保存: $shot"
  else
    warn "截屏失败"
  fi
fi

exit $rc
