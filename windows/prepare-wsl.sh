#!/usr/bin/env bash
# ==============================================================================
#  prepare-wsl.sh —— 在 WSL2 里准备 binder 环境（Redroid 前置）
# ==============================================================================
#  Redroid 需要 Linux 内核提供 binder/binderfs 和 PSI。WSL2 默认内核通常没有，
#  所以要先换一个带 binder 的内核（见 windows/build-wsl-kernel.sh），
#  本脚本负责：检查内核 → 挂载 binderfs → 绑定设备 → 写入开机自动挂载。
#
#  用法（在 WSL 里，用 root）:
#      sudo bash windows/prepare-wsl.sh
# ==============================================================================
set -uo pipefail

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "请用 root 运行:  sudo bash windows/prepare-wsl.sh" >&2
  exit 1
fi

echo "== 1) 检查 WSL2 内核是否支持 binder =="
if ! grep -qw binder /proc/filesystems 2>/dev/null; then
  echo "[i] 未检测到 binder，尝试加载 binder_linux 模块（有些内核提供该模块）..."
  modprobe binder_linux devices=binder,hwbinder,vndbinder 2>/dev/null || true
fi
if ! grep -qw binder /proc/filesystems 2>/dev/null; then
  cat >&2 <<'EOM'

[✘] 当前 WSL2 内核不支持 binder 文件系统，Redroid 无法启动。

  需要给 WSL2 换一个带 binder 的内核，步骤：
    1) 在 WSL 里执行:            bash windows/build-wsl-kernel.sh
    2) 按脚本末尾提示，在 Windows 的 %UserProfile%\.wslconfig 里写入 kernel= 指向新内核
    3) Windows PowerShell 执行:   wsl --shutdown
    4) 重新打开 WSL，再次运行:     sudo bash windows/prepare-wsl.sh

EOM
  exit 1
fi
echo "[✔] 内核支持 binder"

echo "== 2) 挂载 binderfs 并绑定设备到 /dev =="
mkdir -p /dev/binderfs
if mountpoint -q /dev/binderfs; then
  echo "[i] /dev/binderfs 已挂载"
else
  mount -t binder binder /dev/binderfs && echo "[✔] binderfs 挂载成功"
fi
for dev in binder hwbinder vndbinder; do
  [[ -e "/dev/$dev" ]] || touch "/dev/$dev"
  if mountpoint -q "/dev/$dev"; then
    echo "[i] /dev/$dev 已绑定"
  else
    mount --bind "/dev/binderfs/$dev" "/dev/$dev" && echo "[✔] /dev/$dev 绑定成功"
  fi
done
ls -l /dev/binder /dev/hwbinder /dev/vndbinder 2>/dev/null | sed 's/^/    /'

echo "== 3) 检查 PSI（Android 11+ 的 lmkd 依赖） =="
if grep -q 'some avg10' /proc/pressure/memory 2>/dev/null; then
  echo "[✔] PSI 已启用"
else
  echo "[!] PSI 未启用。若 Redroid 卡在启动中，请用 build-wsl-kernel.sh 重建内核（已默认开启 CONFIG_PSI）。"
fi

echo "== 4) 写入 WSL 启动自动挂载 =="
cat > /usr/local/sbin/redroid-binderfs.sh <<'EOS'
#!/usr/bin/env bash
mkdir -p /dev/binderfs
mountpoint -q /dev/binderfs || mount -t binder binder /dev/binderfs 2>/dev/null || true
for d in binder hwbinder vndbinder; do
  [ -e "/dev/$d" ] || touch "/dev/$d"
  mountpoint -q "/dev/$d" || mount --bind "/dev/binderfs/$d" "/dev/$d" 2>/dev/null || true
done
EOS
chmod +x /usr/local/sbin/redroid-binderfs.sh

if [[ -f /etc/wsl.conf ]] && grep -q '^\[boot\]' /etc/wsl.conf; then
  echo "[i] /etc/wsl.conf 已有 [boot] 段。请确认其中包含下面这行（没有就手动加）:"
  echo "      command=/usr/local/sbin/redroid-binderfs.sh"
else
  cat >> /etc/wsl.conf <<'EOW'

[boot]
command=/usr/local/sbin/redroid-binderfs.sh
EOW
  echo "[✔] 已写入 /etc/wsl.conf，WSL 每次启动会自动挂载 binderfs"
fi

echo
echo "[✔] WSL2 binder 环境就绪。下一步：回到 Windows 运行 deploy-windows.ps1，"
echo "    或在 WSL 里执行: bash scripts/02-deploy-redroid.sh"
