#!/usr/bin/env bash
# ==============================================================================
#  build-wsl-kernel.sh —— 构建带 binder 的 WSL2 内核
# ==============================================================================
#  Redroid 必须有 binder/binderfs + PSI，而 WSL2 官方内核默认不含。
#  本脚本从微软官方内核源码构建一个开启了这些选项的 bzImage，并拷到 Windows 用户目录。
#
#  要求：在 WSL2 的 Ubuntu 里运行；联网；~15GB 空闲磁盘；编译约 30~60 分钟（取决于 CPU）。
#  用法： bash windows/build-wsl-kernel.sh
# ==============================================================================
set -euo pipefail

echo "== 安装构建依赖（需要 sudo） =="
sudo apt-get update
sudo apt-get install -y build-essential flex bison libssl-dev libelf-dev \
    libncurses-dev bc dwarves git perl python3 ca-certificates

WORK="${HOME}/wsl-kernel-build"           # 一定放 WSL 家目录（ext4），别放 /mnt/c
mkdir -p "$WORK"
cd "$WORK"

AVAIL_KB=$(df -Pk "$WORK" | awk 'NR==2{print $4}')
if [[ "${AVAIL_KB:-0}" -lt 15000000 ]]; then
  echo "[!] 警告：$WORK 可用空间约 $((AVAIL_KB/1024/1024))GB，建议 ≥15GB，否则编译可能因磁盘不足失败。"
fi

if [[ ! -d WSL2-Linux-Kernel/.git ]]; then
  echo "== 克隆微软 WSL2 内核源码（浅克隆） =="
  # 优先尝试与当前内核主版本对齐的分支，失败则用默认分支
  KVER="$(uname -r)"
  MM="$(echo "$KVER" | grep -oE '^[0-9]+\.[0-9]+' || true)"
  if [[ -n "$MM" ]] && git clone --depth 1 -b "linux-msft-wsl-${MM}.y" \
        https://github.com/microsoft/WSL2-Linux-Kernel.git 2>/dev/null; then
    echo "[i] 使用分支 linux-msft-wsl-${MM}.y"
  else
    git clone --depth 1 https://github.com/microsoft/WSL2-Linux-Kernel.git
  fi
fi
cd WSL2-Linux-Kernel

echo "== 用微软官方默认 config 打底 =="
cp Microsoft/config-wsl .config

echo "== 打开 Redroid 需要的选项 =="
./scripts/config --enable  ANDROID_BINDER_IPC
./scripts/config --enable  ANDROID_BINDERFS
./scripts/config --set-str ANDROID_BINDER_DEVICES "binder,hwbinder,vndbinder"
./scripts/config --enable  PSI
./scripts/config --set-val PSI_DEFAULT_DISABLED n
./scripts/config --enable  MEMFD_CREATE

echo "== 关闭拖慢/易报错的选项（调试信息、模块签名、Werror） =="
./scripts/config --disable DEBUG_INFO
./scripts/config --disable DEBUG_INFO_BTF || true
./scripts/config --disable MODULE_SIG
./scripts/config --disable SYSTEM_TRUSTED_KEYS
./scripts/config --disable SYSTEM_REVOCATION_KEYS
./scripts/config --disable WERROR || true

make olddefconfig

echo "== 开始编译（-j$(nproc)）——大约 30~60 分钟，请耐心等待 =="
make -j"$(nproc)"

KERNEL="arch/x86/boot/bzImage"
if [[ ! -f "$KERNEL" ]]; then
  echo "[x] 没在 $KERNEL 找到内核镜像，尝试全盘查找 bzImage ..."
  FOUND="$(find . -name bzImage -type f 2>/dev/null | head -1 || true)"
  [[ -n "$FOUND" ]] && KERNEL="$FOUND" || { echo "[x] 编译似乎没有产出 bzImage"; exit 1; }
fi
ls -lh "$KERNEL"

echo "== 拷贝到 Windows 用户目录 =="
WINHOME="$(powershell.exe -NoProfile -Command '[Environment]::GetFolderPath("UserProfile")' 2>/dev/null | tr -d '\r' || true)"
if [[ -n "$WINHOME" ]]; then
  DEST_WSL="$(wslpath "$WINHOME")"
  mkdir -p "$DEST_WSL/wsl-kernel"
  cp "$KERNEL" "$DEST_WSL/wsl-kernel/bzImage"
  DEST_WIN="${WINHOME}\\wsl-kernel\\bzImage"
  echo "[✔] 已复制到 Windows: ${DEST_WIN}"
else
  DEST_WIN="(未自动检测到；请手动把 $WORK/WSL2-Linux-Kernel/$KERNEL 拷到 Windows)"
fi

cat <<EOM

────────────────────────────────────────────────────────────────────
下一步：
  1) 编辑（没有就新建）Windows 用户目录下的 .wslconfig:
       %UserProfile%\\.wslconfig
     写入：
       [wsl2]
       kernel=C:\\Users\\<你的用户名>\\wsl-kernel\\bzImage

     （本脚本已把内核放到: ${DEST_WIN}）

  2) Windows PowerShell 执行：
       wsl --shutdown

  3) 重新打开 WSL，验证并挂载：
       grep -w binder /proc/filesystems
       sudo bash windows/prepare-wsl.sh
────────────────────────────────────────────────────────────────────
EOM
