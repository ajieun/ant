#!/usr/bin/env bash
# ==============================================================================
#  deploy-linux.sh —— Linux 一键部署入口
# ==============================================================================
#  在 Linux 主机（裸机 / KVM / 云服务器）上：
#    配置 → 宿主机 binder 准备 → 启动 redroid + 可视化控制台
#  结束后浏览器打开 http://<本机IP>:8080 操作全部流程。
#
#  用法: bash deploy-linux.sh
# ==============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE" || exit 1
source scripts/lib.sh

banner "Linux 一键部署 (Redroid + 控制台)"

# ---------------------------------------------------------------- 配置 ------
bash scripts/00-init-config.sh || exit 1

# ------------------------------------------------------ 宿主机 binder ------
step "检查宿主机 binder 环境..."
need_prep=0
mountpoint -q /dev/binderfs 2>/dev/null || need_prep=1
for dev in binder hwbinder vndbinder; do
  [[ -c "/dev/$dev" ]] || need_prep=1
done

if [[ $need_prep -eq 1 ]]; then
  warn "宿主机 binder 未就绪，运行 01-prepare-host.sh（系统级改动，需要 sudo）"
  if [[ ${EUID} -eq 0 ]]; then
    bash scripts/01-prepare-host.sh || exit 1
  else
    sudo bash scripts/01-prepare-host.sh || exit 1
  fi
else
  ok "宿主主机 binder 已就绪"
fi

# PSI 是 Android 11+ 的硬需求；若刚加入 psi=1 需要重启后生效
if ! grep -q 'some avg10' /proc/pressure/memory 2>/dev/null; then
  warn "PSI 未启用：若刚改过内核参数（psi=1），请重启后再运行本脚本；否则 Android 会卡在启动中。"
fi

# ------------------------------------------------- 启动容器栈（含控制台） ----
bash scripts/02-deploy-redroid.sh || exit 1

echo
ok "Linux 部署完成。浏览器打开: http://<本机IP>:8080"
