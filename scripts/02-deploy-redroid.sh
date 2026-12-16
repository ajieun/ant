#!/usr/bin/env bash
# ==============================================================================
#  02 - 部署 Redroid 容器
# ==============================================================================
#  根据 config/config.env 生成 docker-compose.yml，拉起 Android 容器，
#  等待 sys.boot_completed=1，并做基础验证。
#
#  用法: bash scripts/02-deploy-redroid.sh
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

banner "部署 Redroid Android 容器"

load_config
require_docker
# 面板模式（默认）：由控制台容器通过 adb 操作 Android，宿主机无需装 adb
if [[ "${PANEL_ENABLE:-true}" != "true" ]]; then
  require_adb
fi

# ------------------------------------------------------------ 前置检查 ------
step "检查宿主机 binder 环境..."
if ! mountpoint -q /dev/binderfs 2>/dev/null; then
  die "/dev/binderfs 未挂载。请先运行: sudo bash scripts/01-prepare-host.sh"
fi
for dev in binder hwbinder vndbinder; do
  [[ -c "/dev/$dev" ]] || die "/dev/$dev 不是字符设备。请先运行: sudo bash scripts/01-prepare-host.sh"
done
ok "binder 环境正常"

# ------------------------------------------------------------- 数据目录 -----
DATA_ABS="$DATA_DIR"
[[ "$DATA_ABS" != /* ]] && DATA_ABS="$PROJECT_DIR/${DATA_ABS#./}"
mkdir -p "$DATA_ABS"
log_info "数据目录: $DATA_ABS"

# ------------------------------------------------------ 生成 compose 文件 ----
COMPOSE_FILE="$PROJECT_DIR/docker-compose.yml"
step "生成 docker-compose.yml ..."

{
  cat <<EOF
# 本文件由 scripts/02-deploy-redroid.sh 根据 config/config.env 自动生成
# 请勿手动修改（改动会被下一次 deploy 覆盖）
services:
  alipay-redroid:
    image: ${REDROID_IMAGE}
    container_name: ${CONTAINER_NAME}
    hostname: ${CONTAINER_NAME}
    restart: unless-stopped
    privileged: true
    tty: true
    stdin_open: true
    cpus: ${REDROID_CPUS}
    pids_limit: ${REDROID_PIDS_LIMIT}
    mem_limit: ${REDROID_MEM_LIMIT}
    memswap_limit: ${REDROID_MEMSWAP_LIMIT}
    security_opt:
      - apparmor:unconfined
      - seccomp:unconfined
    volumes:
      - ${DATA_ABS}:/data
      - /dev/binderfs/binder:/dev/binder
      - /dev/binderfs/hwbinder:/dev/hwbinder
      - /dev/binderfs/vndbinder:/dev/vndbinder
      - /dev/null:/dev/kmsg
    ports:
      - "${ADB_BIND}:${ADB_PORT}:5555"
    command:
      - androidboot.redroid_gpu_mode=${REDROID_GPU_MODE}
      - androidboot.use_memfd=1
      - androidboot.redroid_width=${SCREEN_WIDTH}
      - androidboot.redroid_height=${SCREEN_HEIGHT}
      - androidboot.redroid_dpi=${SCREEN_DPI}
      - androidboot.redroid_fps=30
EOF

  if [[ "${ENABLE_ROOT:-false}" == "true" ]]; then
    echo "      - ro.secure=0"
    echo "      - ro.debuggable=1"
  fi
  if [[ "${ENABLE_SELINUX_PERMISSIVE:-true}" == "true" ]]; then
    echo "      - androidboot.selinux=permissive"
  fi

  cat <<EOF
    healthcheck:
      test: ["CMD-SHELL", "getprop sys.boot_completed | grep -q 1"]
      interval: 30s
      timeout: 10s
      retries: 20
      start_period: 180s
EOF

  # -------------------------------------------------- 可视化控制台容器 ----
  if [[ "${PANEL_ENABLE:-true}" == "true" ]]; then
    cat <<EOF

  control-panel:
    build: ./panel
    container_name: alipay-panel
    restart: unless-stopped
    depends_on:
      - ${CONTAINER_NAME}
    ports:
      - "${PANEL_BIND:-0.0.0.0}:${PANEL_PORT:-8080}:8080"
    environment:
      TZ: ${TZ:-Asia/Shanghai}
      PROJECT_DIR: /project
      REDROID_CONTAINER: ${CONTAINER_NAME}
      ADB_TARGET: ${CONTAINER_NAME}:5555
      PANEL_PORT: "8080"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - ${PROJECT_DIR}:/project
EOF
  fi
} > "$COMPOSE_FILE"

ok "已生成 $COMPOSE_FILE"

# ---------------------------------------------------------------- 启动 ------
step "拉取镜像并启动容器（首次拉取镜像 / 构建控制台可能较久）..."
compose -f "$COMPOSE_FILE" pull alipay-redroid || log_warn "拉取 redroid 镜像失败，将使用本地已有镜像"
compose -f "$COMPOSE_FILE" up -d --build || die "docker compose up 失败"

# ------------------------------------------------------- 面板模式 --------
if [[ "${PANEL_ENABLE:-true}" == "true" ]]; then
  ok "容器已启动，控制台正在后台构建/启动"
  echo
  echo "════════════════════════════════════════════════════════════════════"
  echo "  可视化控制台:  http://<本机IP>:${PANEL_PORT:-8080}"
  echo "  （Windows 在本机浏览器打开 http://localhost:${PANEL_PORT:-8080}）"
  echo "  安装支付宝 / AutoJs / 试跑 / 定时，全部在网页里完成。"
  echo "════════════════════════════════════════════════════════════════════"
  echo
  echo "  docker ps                      # 查看 redroid + panel 两个容器"
  echo "  docker logs -f alipay-panel    # 面板日志（构建期间也可看）"
  exit 0
fi

# 等待 ADB 端口就绪
step "等待 ADB 端口就绪..."
for _ in $(seq 1 30); do
  if adb connect "${ADB_BIND}:${ADB_PORT}" 2>&1 | grep -qiE "connected|already"; then
    break
  fi
  sleep 2
done

adb_connect || true
adb_connect || true

# 等待 Android 完全启动
if ! wait_for_boot 900; then
  log_error "启动超时。排查命令："
  log_error "  docker logs --tail 200 ${CONTAINER_NAME}"
  log_error "  adb logcat -b all -d | grep -iE 'exec format|lmkd|SurfaceFlinger'"
  log_error "详见 docs/TROUBLESHOOTING.md"
  exit 1
fi

# ---------------------------------------------------------------- 验证 ------
banner "验证"
log_info "Android 版本 : $(adb shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')"
log_info "设备型号    : $(adb shell getprop ro.product.model 2>/dev/null | tr -d '\r')"
log_info "设备指纹    : $(adb shell getprop ro.build.fingerprint 2>/dev/null | tr -d '\r')"
log_info "屏幕分辨率  : $(adb shell wm size 2>/dev/null | tr -d '\r')"

echo
ok "容器已启动: ${CONTAINER_NAME}"
echo "  - 查看状态:  bash scripts/06-status.sh"
echo "  - 下一步:    bash scripts/03-install-alipay.sh"
