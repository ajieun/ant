#!/usr/bin/env bash
# ==============================================================================
#  deploy-macos.sh —— macOS 部署入口
# ==============================================================================
#  ⚠️ 重要：Redroid 需要 Linux 内核的 binder（binderfs + PSI）。
#  macOS 本身没有该内核；Docker Desktop on Mac 用的 Linux 虚拟机内核是固定的、
#  无法替换、通常也没有 binder。所以 **无法在 Mac 本机的 Docker 里直接跑 Redroid**。
#
#  可行的两条路：
#   A) 在 Mac 上装 Colima/Lima，起一个"带 binder 的 Ubuntu 虚拟机"，
#      在那个 Linux 虚拟机里跑本项目的 Linux 流程（等同于 deploy-linux.sh）。
#   B) Redroid 跑在一台 Linux 服务器/云主机上，Mac 只当浏览器控制台：
#      打开  http://<Linux服务器IP>:8080
#
#  本脚本会先探测当前环境：若已处于一个带 binder 的 Linux 环境（例如 SSH 进了
#  那台 Linux 虚拟机），就直接转交给 deploy-linux.sh。
#
#  用法: bash deploy-macos.sh
# ==============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE" || exit 1

echo
echo "════════════════════════════════════════════════════════════════════"
echo "  macOS 部署"
echo "════════════════════════════════════════════════════════════════════"

# 已经在带 binder 的 Linux 环境（如 Linux 虚拟机 / 容器）里 → 直接走 Linux 流程
if grep -qw binder /proc/filesystems 2>/dev/null; then
  echo "[i] 检测到当前环境有 Linux binder，直接执行 Linux 部署流程。"
  exec bash deploy-linux.sh "$@"
fi

cat <<'EOM'

[!] 当前环境没有 Linux binder（典型就是 macOS 本机 / Docker Desktop 虚拟机），
    无法在这里运行 Redroid。请从下面两条路里选一条：

  A) 用 Colima/Lima 起一个带 binder 的 Linux 虚拟机（推荐，能"本机"跑）
     # 安装（brew）
     brew install colima docker docker-compose lima
     # 用 Ubuntu 模板起 VM（给足内存/磁盘）
     colima start --cpu 4 --memory 8 --disk 30 --vm-type=qemu
     # 进入 VM 的 shell，在里面克隆本项目并执行 Linux 部署
     colima ssh
       git clone <仓库地址> ~/alipay-auto && cd ~/alipay-auto
       sudo bash scripts/01-prepare-host.sh      # 若内核缺 binder，见 docs/WINDOWS-WSL.md 的"自编译内核"思路
       bash deploy-linux.sh

     ⚠️ 注意：Colima 默认虚拟机内核不一定带 binder。若 `01-prepare-host.sh`
        报"内核不支持 binder"，需要给该 VM 换一个带 binder 的内核（或改用方案 B）。

  B) Redroid 跑在一台 Linux 服务器上，Mac 只当控制台（最省事）
     - 在 Linux 服务器上执行:   bash deploy-linux.sh
     - 在 Mac 浏览器打开:       http://<Linux服务器IP>:8080

EOM
exit 0
