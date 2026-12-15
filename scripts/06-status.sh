#!/usr/bin/env bash
# ==============================================================================
#  06 - 状态一览 / 健康检查
# ==============================================================================
#  打印容器、Android、支付宝、AutoJs6、无障碍、定时任务 的当前状态，
#  并给出下一步该做什么。
#
#  用法: bash scripts/06-status.sh
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

banner "状态一览"

load_config

# ---------------------------------------------------------------- 容器 ------
if command -v docker >/dev/null 2>&1; then
  if container_exists "$CONTAINER_NAME"; then
    if container_running "$CONTAINER_NAME"; then
      ok "容器运行中: $CONTAINER_NAME"
      docker ps --filter "name=$CONTAINER_NAME" --format '    镜像: {{.Image}}  状态: {{.Status}}'
    else
      warn "容器存在但未运行: $CONTAINER_NAME"
      echo "    → 启动: docker start $CONTAINER_NAME"
    fi
  else
    warn "容器不存在: $CONTAINER_NAME"
    echo "    → 部署: bash scripts/02-deploy-redroid.sh"
  fi
else
  warn "未安装 docker"
fi

# ------------------------------------------------------------------ ADB -----
if command -v adb >/dev/null 2>&1; then
  adb_connect >/dev/null 2>&1 || true
  STATE="$(adb get-state 2>/dev/null | tr -d '\r' || true)"
  if [[ "$STATE" == "device" ]]; then
    ok "adb 已连接: ${ADB_SERIAL:-default}"

    BOOT="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n ')"
    if [[ "$BOOT" == "1" ]]; then
      ok "Android 启动完成"
      echo "    Android : $(adb shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')"
      echo "    型号    : $(adb shell getprop ro.product.model 2>/dev/null | tr -d '\r')"
    else
      warn "Android 未启动完成 (sys.boot_completed='$BOOT')"
    fi

    # 包
    if adb shell pm list packages 2>/dev/null | grep -q "$ALIPAY_PACKAGE"; then
      ok "支付宝已安装"
    else
      warn "支付宝未安装 → bash scripts/03-install-alipay.sh"
    fi

    if adb shell pm list packages 2>/dev/null | grep -q "$AUTOJS_PACKAGE"; then
      ok "AutoJs6 已安装"
    else
      warn "AutoJs6 未安装 → bash scripts/04-install-autojs.sh"
    fi

    # 无障碍
    A11Y="$(adb shell settings get secure enabled_accessibility_services 2>/dev/null | tr -d '\r')"
    if echo "$A11Y" | grep -q "AccessibilityServiceUsher"; then
      ok "AutoJs6 无障碍服务: 已启用"
    else
      warn "AutoJs6 无障碍服务: 未启用"
      echo "    → 重新执行: bash scripts/04-install-autojs.sh"
    fi

    # 脚本文件
    if adb shell ls "$AUTOJS_SCRIPT_DIR" 2>/dev/null | grep -q "ant-forest.js"; then
      ok "设备端脚本已就位: $AUTOJS_SCRIPT_DIR"
    else
      warn "设备端脚本缺失 → bash scripts/04-install-autojs.sh"
    fi
  else
    warn "adb 未连接 (state='$STATE')"
    echo "    → 容器起来了吗? 试: bash scripts/02-deploy-redroid.sh"
  fi
else
  warn "未安装 adb"
fi

# -------------------------------------------------------------- 定时任务 ----
if command -v crontab >/dev/null 2>&1; then
  if crontab -l 2>/dev/null | grep -q "alipay-automation"; then
    ok "crontab 定时任务已配置:"
    crontab -l 2>/dev/null | sed -n '/>>> alipay-automation >>>/,/<<< alipay-automation <<</p' | sed 's/^/    /'
  else
    warn "尚未配置 crontab 定时任务 → bash scripts/05-enable-schedule.sh"
  fi
fi

# ------------------------------------------------------------ 最近日志 ------
echo
step "最近的运行日志 (logs/run-task-*.log):"
latest="$(ls -t "$LOG_DIR"/run-task-*.log 2>/dev/null | head -1 || true)"
if [[ -n "$latest" ]]; then
  echo "    $latest"
  tail -8 "$latest" | sed 's/^/    /'
else
  echo "    (还没有)"
fi

echo
echo "常用操作:"
echo "  收能量一次   : bash scripts/run-task.sh forest"
echo "  喂鸡一次     : bash scripts/run-task.sh manor"
echo "  看容器日志   : docker logs --tail 100 $CONTAINER_NAME"
echo "  进 adb shell : adb connect ${ADB_BIND}:${ADB_PORT} && adb shell"
