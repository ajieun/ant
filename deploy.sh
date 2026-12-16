#!/usr/bin/env bash
# ==============================================================================
#  deploy.sh —— 一键自动化部署入口
# ==============================================================================
#  git clone 之后，在仓库根目录执行:
#      bash deploy.sh
#
#  全流程: 生成配置 → 宿主机准备 → 部署 Redroid → 安装支付宝
#          →（停下来，等你用 scrcpy 扫码登录）→ bash deploy.sh continue
#
#  也可以只跑某一个阶段:
#      bash deploy.sh host|deploy|alipay|autojs|schedule|status|forest|manor
# ==============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE" || exit 1

if [[ -t 1 ]]; then
  G='\033[0;32m'; Y='\033[0;33m'; C='\033[0;36m'; R='\033[0m'
else
  G=''; Y=''; C=''; R=''
fi

usage() {
  cat <<'EOF'
用法: bash deploy.sh [阶段]

不传参数 / all   全流程: 配置 → 宿主机 → 容器 → 支付宝 → 停(等你扫码登录)
continue         扫码登录之后继续: AutoJs6 → 试跑一次 → 开定时 → 状态
config           生成 config/config.env
host             宿主机准备 (binder + PSI，会调用 sudo)
deploy           部署 Redroid 容器
alipay           安装支付宝 APK
autojs           安装 AutoJs6 + 推送脚本 + 开无障碍
schedule         开启 crontab 定时任务
status           查看状态
forest           手动跑一次：收能量
manor            手动跑一次：喂小鸡
EOF
}

host_ready() {
  mountpoint -q /dev/binderfs 2>/dev/null \
    && [[ -c /dev/binder && -c /dev/hwbinder && -c /dev/vndbinder ]]
}

psi_ready() {
  grep -q 'some avg10' /proc/pressure/memory 2>/dev/null
}

run_host() {
  if [[ $EUID -eq 0 ]]; then
    bash scripts/01-prepare-host.sh
  else
    sudo bash scripts/01-prepare-host.sh
  fi
}

run_all() {
  echo -e "${C}═══ [1/4] 生成配置 ═══${R}"
  bash scripts/00-init-config.sh || exit 1

  echo -e "${C}═══ [2/4] 宿主机准备 ═══${R}"
  if host_ready; then
    echo -e "${G}宿主机 binder 环境已就绪，跳过。${R}"
  else
    run_host || exit 1
  fi
  if ! psi_ready; then
    echo -e "${Y}PSI 尚未生效 —— 请先重启服务器 (sudo reboot)，重启后重新执行: bash deploy.sh${R}"
    exit 1
  fi

  echo -e "${C}═══ [3/4] 部署 Redroid 容器 ═══${R}"
  bash scripts/02-deploy-redroid.sh || exit 1

  # 面板模式：剩余步骤（装支付宝 / AutoJs / 定时）都在网页里完成
  if grep -qE '^[[:space:]]*PANEL_ENABLE="?true"?' config/config.env 2>/dev/null; then
    echo
    echo -e "${G}可视化控制台已启动： http://localhost:8080${R}"
    echo "安装支付宝 / AutoJs / 试跑 / 定时，请打开上面网址在网页里完成。"
    exit 0
  fi

  echo -e "${C}═══ [4/4] 安装支付宝 ═══${R}"
  bash scripts/03-install-alipay.sh || exit 1

  cat <<'EOF'

════════════════════════════════════════════════════════════════════
  接下来需要你手动操作（只有这一步无法自动化）：

  1) 在能访问服务器的机器上运行 scrcpy 看容器屏幕：
        scrcpy -s 127.0.0.1:5555
     （如果在远程服务器，先建隧道：
        ssh -L 5555:127.0.0.1:5555 user@server）

  2) 在 scrcpy 窗口里打开支付宝 → 用手机扫码登录

  3) 登录完之后，回到服务器执行：
        bash deploy.sh continue
════════════════════════════════════════════════════════════════════
EOF
}

run_continue() {
  echo -e "${C}═══ 安装 AutoJs6 ═══${R}"
  bash scripts/04-install-autojs.sh || exit 1

  echo -e "${C}═══ 试跑一次：收能量 ═══${R}"
  bash scripts/run-task.sh forest || true

  echo -e "${C}═══ 开启定时任务 ═══${R}"
  bash scripts/05-enable-schedule.sh || exit 1

  echo -e "${C}═══ 状态 ═══${R}"
  bash scripts/06-status.sh || true

  echo
  echo -e "${G}🎉 部署完成。${R} 常用："
  echo "    bash scripts/run-task.sh forest   # 手动收能量"
  echo "    bash scripts/run-task.sh manor    # 手动喂小鸡"
  echo "    bash scripts/06-status.sh         # 状态"
  echo "    bash scripts/05-enable-schedule.sh --remove   # 关定时"
}

case "${1:-all}" in
  all|"")       run_all ;;
  continue)     run_continue ;;
  config)       bash scripts/00-init-config.sh ;;
  host)         run_host ;;
  deploy)       bash scripts/02-deploy-redroid.sh ;;
  alipay)       bash scripts/03-install-alipay.sh ;;
  autojs)       bash scripts/04-install-autojs.sh ;;
  schedule)     bash scripts/05-enable-schedule.sh ;;
  status)       bash scripts/06-status.sh ;;
  forest)       bash scripts/run-task.sh forest ;;
  manor)        bash scripts/run-task.sh manor ;;
  help|-h|--help) usage ;;
  *)            echo "未知阶段: $1"; echo; usage; exit 1 ;;
esac
