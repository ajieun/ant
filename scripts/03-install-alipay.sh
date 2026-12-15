#!/usr/bin/env bash
# ==============================================================================
#  03 - 在 Android 容器中安装支付宝
# ==============================================================================
#  安装包来源（优先级从高到低）:
#    1. config.env 里的 ALIPAY_APK 指定的文件
#    2. apk/ 目录下的 alipay*.apk
#    3. 支付宝官方 CDN（自动下载，64 位约 185MB）
#
#  用法: bash scripts/03-install-alipay.sh
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

banner "安装支付宝 APK"

load_config
require_adb
adb_connect || die "adb 未连接。请确认容器已启动: bash scripts/02-deploy-redroid.sh"

if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n ')" != "1" ]]; then
  die "Android 尚未启动完成，请先运行 scripts/02-deploy-redroid.sh 并等待就绪"
fi

# ------------------------------------------------------------ 找 APK --------
APK_PATH=""

if [[ -n "${ALIPAY_APK:-}" ]]; then
  candidate="$ALIPAY_APK"
  [[ "$candidate" != /* ]] && candidate="$PROJECT_DIR/$candidate"
  if [[ -f "$candidate" ]]; then
    APK_PATH="$candidate"
    log_info "使用配置中指定的 APK: $APK_PATH"
  else
    warn "config.env 的 ALIPAY_APK 指向的文件不存在: $candidate"
  fi
fi

if [[ -z "$APK_PATH" ]]; then
  # 在 apk/ 目录里找 alipay*.apk（按修改时间取最新）
  APK_PATH="$(ls -t "$APK_DIR"/alipay*.apk 2>/dev/null | head -1 || true)"
  [[ -n "$APK_PATH" ]] && log_info "使用 apk/ 目录中的安装包: $APK_PATH"
fi

if [[ -z "$APK_PATH" ]]; then
  step "未找到本地 APK，从支付宝官方 CDN 下载..."

  # 官方 APK 直链（来自 mobile.alipay.com 下载页）
  URL_64="https://tfs.alipayobjects.com/L1/71/100/and/alipay_wap_main_64.apk"
  URL_32="https://t.alipayobjects.com/L1/71/100/and/alipay_wap_main.apk"

  if [[ "$REDROID_IMAGE" == *64only* ]]; then
    APK_URL="$URL_64"; APK_FILE="$APK_DIR/alipay_64.apk"
  else
    APK_URL="$URL_32"; APK_FILE="$APK_DIR/alipay_universal.apk"
  fi

  log_info "下载地址: $APK_URL"
  if ! download "$APK_URL" "$APK_FILE" 3; then
    die "自动下载失败。请手动下载支付宝 APK 放到 $APK_DIR/ 后再运行本脚本。
下载渠道: 支付宝官网 https://www.alipay.com 或手机应用商店备份出的 APK"
  fi
  APK_PATH="$APK_FILE"
  ok "下载完成: $(human_size "$(stat -c %s "$APK_PATH")")"
fi

# --------------------------------------------------------- 校验 APK ---------
step "校验 APK ..."
sz=$(stat -c %s "$APK_PATH")
if (( sz < 50000000 )); then
  die "APK 文件太小 (${sz} bytes)，可能下载不完整: $APK_PATH"
fi
# APK 就是 zip，检查能不能列出内容
if command -v unzip >/dev/null 2>&1 && ! unzip -l "$APK_PATH" >/dev/null 2>&1; then
  die "APK 不是有效的 zip 包: $APK_PATH"
fi
ok "APK 校验通过: $APK_PATH ($(human_size "$sz"))"

# ------------------------------------------------------------ 安装 ----------
step "安装到 Android 容器（约 1-3 分钟）..."
adb install -r -d "$APK_PATH" 2>&1 | tee -a "${LOG_DIR}/install-alipay.log"

# ------------------------------------------------------------ 验证 ----------
if adb shell pm list packages 2>/dev/null | grep -q "$ALIPAY_PACKAGE"; then
  ok "支付宝已安装: $ALIPAY_PACKAGE"
  log_info "版本: $(adb shell dumpsys package "$ALIPAY_PACKAGE" 2>/dev/null | grep -m1 versionName | tr -d '\r' | sed 's/^ *//')"
else
  die "安装后未找到包 $ALIPAY_PACKAGE，请检查上面的 adb install 输出"
fi

echo
banner "下一步：请手动登录支付宝（无法自动化）"
cat <<'EOF'
    1. 在电脑上安装 scrcpy 并连上容器（或直接用 adb 截屏）:
         adb connect 127.0.0.1:5555
         scrcpy -s 127.0.0.1:5555
    2. 在 scrcpy 窗口里打开支付宝，用手机扫码登录
    3. 登录后保持在首页，然后运行:
         bash scripts/04-install-autojs.sh
EOF
