#!/usr/bin/env bash
# ==============================================================================
#  01 - 准备宿主机（一次性）
# ==============================================================================
#  Redroid 需要宿主机提供两样东西，缺一不可：
#    1. Binder  —— Android 的 IPC 核心，binder_linux 内核模块 + binderfs
#    2. PSI    —— 内存压力感知，Android 11+ 的 lmkd 靠它判断杀进程
#                PSI 缺失 → lmkd 反复自杀 → init 放弃 → 永远启动不了
#
#  本脚本会：
#    - 诊断当前状态
#    - 安装缺失的内核模块
#    - 挂载 binderfs 并绑定到 /dev/binder 等标准路径
#    - 写入 systemd 单元，开机自动生效
#    - 校验结果
#
#  用法: sudo bash scripts/01-prepare-host.sh
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BANNER="宿主机准备 (Binder + PSI)"

[[ $EUID -eq 0 ]] || die "请用 root 运行: sudo bash $0"

banner "$BANNER"

# ---------------------------------------------------------------- 诊断 ------
step "诊断宿主机环境..."

PSI_STATE="OFF"
if [[ -r /proc/pressure/memory ]] && grep -q "some avg10" /proc/pressure/memory 2>/dev/null; then
  PSI_STATE="ON"; ok "PSI 内存压力监控: 已启用"
else
  warn "PSI 内存压力监控: 未启用"
  log_warn "PSI 关闭会导致 lmkd 反复退出，Android 永远无法启动完成。"
fi

if modinfo binder_linux >/dev/null 2>&1; then
  ok "binder_linux 内核模块: 可用"
else
  warn "binder_linux 内核模块: 缺失"
fi

if grep -qw binder /proc/filesystems 2>/dev/null; then
  ok "binder 文件系统: 内核已支持"
else
  warn "binder 文件系统: 内核不支持"
fi

info_kernel="$(uname -r)"
info_cgroup="$(stat -fc %T /sys/fs/cgroup/ 2>/dev/null || echo unknown)"
info_arch="$(uname -m)"
log_info "内核版本 : $info_kernel"
log_info "CPU 架构 : $info_arch"
log_info "cgroup   : $info_cgroup （cgroup2fs / tmpfs 都可以，不必修改）"

# ------------------------------------------------------------ 修复 PSI ------
if [[ "$PSI_STATE" != "ON" ]]; then
  step "尝试启用 PSI (psi=1)..."
  if [[ -f /etc/default/grub ]]; then
    if grep -q "psi=1" /etc/default/grub; then
      ok "grub 已包含 psi=1（需重启后生效）"
    else
      sed -i 's/GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 psi=1"/' /etc/default/grub
      update-grub >/dev/null 2>&1 || grub-mkconfig -o /boot/grub/grub.cfg >/dev/null 2>&1 || true
      ok "已写入 psi=1 到 grub 配置，需重启生效"
      NEED_REBOOT=1
    fi
  else
    warn "未找到 /etc/default/grub，无法自动写入 psi=1，请手动在 bootloader 添加内核参数 psi=1"
  fi
fi

# --------------------------------------------------- 安装 binder 模块 ------
if ! modinfo binder_linux >/dev/null 2>&1; then
  step "安装 binder 内核模块..."
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq >/dev/null 2>&1 || true
    if apt-get install -y "linux-modules-extra-$(uname -r)" 2>/dev/null; then
      ok "已安装 linux-modules-extra-$(uname -r)"
    else
      warn "linux-modules-extra 安装失败，可能该内核没有对应包"
    fi
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y "kernel-modules-extra-$(uname -r)" || warn "内核模块安装失败"
  elif command -v yum >/dev/null 2>&1; then
    yum install -y "kernel-modules-extra-$(uname -r)" || warn "内核模块安装失败"
  else
    warn "未识别的包管理器，请手动安装 binder_linux 模块"
  fi
fi

# ------------------------------------------------------- 加载 binder 模块 ----
step "加载 binder_linux 模块..."
if modprobe binder_linux devices="binder,hwbinder,vndbinder" 2>/dev/null; then
  ok "binder_linux 已加载"
else
  # 内核可能内建了 binder 而非以模块提供
  if grep -qw binder /proc/filesystems 2>/dev/null; then
    ok "binder 已内建于内核，无需 modprobe"
  else
    die "无法加载 binder_linux 模块，且内核不支持 binder 文件系统。Redroid 无法在此宿主机运行。
请更换支持 binder 的内核，或使用支持 ARM64 且带 binder 的云主机（Oracle Cloud ARM / 大多数 ARM VPS 可以）。"
  fi
fi

# ---------------------------------------------------- 挂载 binderfs ------
step "挂载 binderfs..."
mkdir -p /dev/binderfs
if mountpoint -q /dev/binderfs; then
  ok "binderfs 已挂载"
elif mount -t binder binder /dev/binderfs 2>/dev/null; then
  ok "binderfs 挂载成功"
else
  sleep 3
  if mount -t binder binder /dev/binderfs 2>/dev/null; then
    ok "binderfs 挂载成功（重试后）"
  else
    die "binderfs 挂载失败: 'unknown filesystem type binder'
通常是 binder_linux 模块未加载。请确认上面 '加载 binder_linux 模块' 是否成功。"
  fi
fi

log_info "binderfs 内容: $(ls /dev/binderfs 2>/dev/null | tr '\n' ' ')"

# ---------------------------------------------- 绑定到标准设备路径 ------
step "绑定 binder 设备到标准路径..."
for dev in binder hwbinder vndbinder; do
  if [[ ! -e "/dev/$dev" ]]; then
    touch "/dev/$dev"
  fi
  if mountpoint -q "/dev/$dev"; then
    ok "/dev/$dev 已绑定"
  elif mount --bind "/dev/binderfs/$dev" "/dev/$dev" 2>/dev/null; then
    ok "/dev/$dev 绑定成功"
  else
    warn "/dev/$dev 绑定失败"
  fi
done

ls -la /dev/binder /dev/hwbinder /dev/vndbinder 2>/dev/null | sed 's/^/    /'

# --------------------------------------------------- systemd 持久化 ------
step "写入 systemd 单元实现开机自启..."
echo "binder_linux" > /etc/modules-load.d/binder.conf
echo 'options binder_linux devices=binder,hwbinder,vndbinder' > /etc/modprobe.d/binder.conf

cat > /etc/systemd/system/dev-binderfs.mount << 'UNIT'
[Unit]
Description=binderfs filesystem
After=systemd-modules-load.service
Requires=systemd-modules-load.service

[Mount]
What=binder
Where=/dev/binderfs
Type=binder

[Install]
WantedBy=multi-user.target
UNIT

cat > /etc/systemd/system/binder-bindmounts.service << 'UNIT'
[Unit]
Description=Bind mount binderfs devices to /dev
After=dev-binderfs.mount
Requires=dev-binderfs.mount

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStartPre=/usr/bin/touch /dev/binder /dev/hwbinder /dev/vndbinder
ExecStart=/usr/bin/mount --bind /dev/binderfs/binder /dev/binder
ExecStart=/usr/bin/mount --bind /dev/binderfs/hwbinder /dev/hwbinder
ExecStart=/usr/bin/mount --bind /dev/binderfs/vndbinder /dev/vndbinder

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable dev-binderfs.mount binder-bindmounts.service >/dev/null 2>&1 || true
systemctl enable --now dev-binderfs.mount >/dev/null 2>&1 || true
systemctl enable --now binder-bindmounts.service >/dev/null 2>&1 || true
ok "systemd 单元已写入并启用"

# ------------------------------------------------------------ 校验 ------
banner "宿主机准备完成 — 校验"
all_ok=1

if lsmod | grep -q binder_linux || grep -qw binder /proc/filesystems 2>/dev/null; then
  ok "✔ binder 内核支持"
else
  fail "✘ binder 内核支持"; all_ok=0
fi

if mountpoint -q /dev/binderfs; then
  ok "✔ binderfs 已挂载"
else
  fail "✘ binderfs 未挂载"; all_ok=0
fi

for dev in binder hwbinder vndbinder; do
  if [[ -c "/dev/$dev" ]]; then
    ok "✔ /dev/$dev 字符设备就绪"
  else
    fail "✘ /dev/$dev 缺失"; all_ok=0
  fi
done

if grep -q "some avg10" /proc/pressure/memory 2>/dev/null; then
  ok "✔ PSI 已启用"
else
  warn "△ PSI 未启用 —— 需重启后生效，或手动在 bootloader 加 psi=1"
  warn "  若不解决，Android 会卡在启动中（lmkd 反复退出）"
fi

echo
if [[ $all_ok -eq 1 ]]; then
  ok "宿主机环境就绪，可以继续执行 scripts/02-deploy-redroid.sh"
else
  fail "部分检查未通过，请先解决上面的问题"
  exit 1
fi

if [[ "${NEED_REBOOT:-0}" == "1" ]]; then
  echo
  warn "本次修改了内核命令行（psi=1），需要重启后完全生效：sudo reboot"
fi
