#!/usr/bin/env bash
# ==============================================================================
#  04 - 安装 AutoJs6 + 推送自动化脚本 + 授权
# ==============================================================================
#  做四件事:
#    1. 下载/安装 AutoJs6（按宿主 CPU 架构选对应 APK）
#    2. 用 adb 直接启用无障碍服务（无需在界面上手动点）
#    3. 给 AutoJs6 必要权限（悬浮窗 / 电池白名单等）
#    4. 把 config/autojs/*.js 推到 /sdcard/脚本/
#
#  用法: bash scripts/04-install-autojs.sh
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

banner "安装 AutoJs6 并部署脚本"

load_config
require_adb
adb_connect || die "adb 未连接。请确认容器已启动: bash scripts/02-deploy-redroid.sh"

if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n ')" != "1" ]]; then
  die "Android 尚未启动完成"
fi

# ----------------------------------------------------------- 选架构 ---------
case "$(uname -m)" in
  x86_64|amd64)  AJ_ARCH_KEY="x86_64"     ; AJ_ARCH_LABEL="x86_64"  ;;
  aarch64|arm64) AJ_ARCH_KEY="arm64-v8a"  ; AJ_ARCH_LABEL="arm64"   ;;
  armv7l)        AJ_ARCH_KEY="armeabi-v7a"; AJ_ARCH_LABEL="arm32"   ;;
  *)             AJ_ARCH_KEY="universal"  ; AJ_ARCH_LABEL="universal" ;;
esac
log_info "宿主机架构: $(uname -m) → 选 AutoJs6 的 ${AJ_ARCH_LABEL} 包"

# ------------------------------------------------------- 获取 AutoJs6 -------
AJ_APK="$(ls -t "$APK_DIR"/autojs6*.apk 2>/dev/null | head -1 || true)"

if [[ -z "$AJ_APK" ]]; then
  step "查询 AutoJs6 最新 release 并下载..."
  REL_JSON="$(curl -fsSL -m 30 "https://api.github.com/repos/SuperMonster003/AutoJs6/releases/latest" || true)"
  [[ -n "$REL_JSON" ]] || die "查询 AutoJs6 release 失败（网络受限？）。可手动下载 APK 放到 $APK_DIR/autojs6*.apk"

  TAG="$(echo "$REL_JSON" | jq -r '.tag_name // empty')"
  AJ_URL="$(echo "$REL_JSON" | jq -r --arg k "$AJ_ARCH_KEY" \
      '[.assets[] | select(.name | test($k))][0].browser_download_url // empty')"
  [[ -n "$AJ_URL" ]] || die "release $TAG 中找不到 ${AJ_ARCH_KEY} 的 APK"

  AJ_APK="$APK_DIR/autojs6-${AJ_ARCH_LABEL}.apk"
  log_info "版本: $TAG"
  log_info "下载: $AJ_URL"
  download "$AJ_URL" "$AJ_APK" 3 || die "AutoJs6 下载失败"
  ok "AutoJs6 已下载: $(human_size "$(stat -c %s "$AJ_APK")")"
else
  log_info "使用本地已有的 AutoJs6: $AJ_APK"
fi

# ---------------------------------------------------------------- 安装 ------
step "安装 AutoJs6 ..."
adb install -r -d "$AJ_APK" 2>&1 | tee -a "${LOG_DIR}/install-autojs.log"

if ! adb shell pm list packages 2>/dev/null | grep -q "$AUTOJS_PACKAGE"; then
  die "AutoJs6 安装失败（未找到包 $AUTOJS_PACKAGE）"
fi
ok "AutoJs6 已安装: $AUTOJS_PACKAGE"

# -------------------------------------------------------- 无障碍服务 --------
step "用 adb 直接启用 AutoJs6 的无障碍服务..."
A11Y_COMPONENT="${AUTOJS_PACKAGE}/org.autojs.autojs.core.accessibility.AccessibilityServiceUsher"

CUR_A11Y="$(adb shell settings get secure enabled_accessibility_services 2>/dev/null | tr -d '\r')"
case "$CUR_A11Y" in
  *"$A11Y_COMPONENT"*) ok "无障碍服务已处于启用状态" ;;
  *[![:space:]]*)
    # 已有别的服务，追加我们的
    adb shell settings put secure enabled_accessibility_services "${CUR_A11Y}:${A11Y_COMPONENT}"
    ok "无障碍服务已追加: $A11Y_COMPONENT"
    ;;
  *)
    adb shell settings put secure enabled_accessibility_services "$A11Y_COMPONENT"
    ok "无障碍服务已设置: $A11Y_COMPONENT"
    ;;
esac
adb shell settings put secure accessibility_enabled 1 >/dev/null
ok "accessibility_enabled = 1"

# ------------------------------------------------------------ 其它权限 ------
step "授予必要权限..."
# 悬浮窗（有些脚本用到悬浮窗，给上更保险）
adb shell appops set "$AUTOJS_PACKAGE" SYSTEM_ALERT_WINDOW allow 2>/dev/null && ok "悬浮窗权限 ✓" || warn "悬浮窗权限设置失败"
# 电池优化白名单
adb shell dumpsys deviceidle whitelist "+$AUTOJS_PACKAGE" >/dev/null 2>&1 && ok "电池优化白名单 ✓" || true
# 部分运行时权限（失败不致命）
for perm in android.permission.READ_PHONE_STATE android.permission.READ_CONTACTS; do
  adb shell pm grant "$AUTOJS_PACKAGE" "$perm" 2>/dev/null || true
done

# 关闭锁屏，避免脚本被锁屏挡住
adb shell locksettings set-disabled true 2>/dev/null || true
# 屏幕常亮（只在充电时生效，容器里等同于一直生效）
adb shell svc power stayon true 2>/dev/null || true
# 延长熄屏时间
adb shell settings put system screen_off_timeout 2147483647 2>/dev/null || true

# --------------------------------------------------------- 推送脚本 ---------
step "推送自动化脚本到设备 $AUTOJS_SCRIPT_DIR ..."
adb shell mkdir -p "$AUTOJS_SCRIPT_DIR" 2>/dev/null || true

for f in ant-forest.js ant-manor.js; do
  src="$CONFIG_DIR/autojs/$f"
  [[ -f "$src" ]] || { warn "缺少脚本: $src"; continue; }
  if adb push "$src" "$AUTOJS_SCRIPT_DIR/$f" >/dev/null 2>&1; then
    ok "已推送: $AUTOJS_SCRIPT_DIR/$f"
  else
    warn "推送失败: $f"
  fi
done

step "确认设备上的脚本："
adb shell ls -l "$AUTOJS_SCRIPT_DIR" 2>/dev/null | tr -d '\r' | sed 's/^/    /'

echo
ok "AutoJs6 部署完成"
echo
echo "下一步: 先手动试一次收能量:"
echo "    bash scripts/run-task.sh forest"
echo "然后开启定时任务:"
echo "    bash scripts/05-enable-schedule.sh"
