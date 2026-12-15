#!/usr/bin/env bash
# ==============================================================================
#  00 - 生成配置文件
# ==============================================================================
#  把 config/config.env.example 复制为 config/config.env（不覆盖已有文件）。
#
#  用法:
#    bash scripts/00-init-config.sh            # 生成配置
#    bash scripts/00-init-config.sh --force    # 覆盖已有配置（先备份）
# ==============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

banner "生成配置文件"

TPL="$CONFIG_DIR/config.env.example"
CFG="$CONFIG_DIR/config.env"

[[ -f "$TPL" ]] || die "缺少模板文件: $TPL"

if [[ -f "$CFG" ]]; then
  if [[ "${1:-}" == "--force" ]]; then
    cp "$CFG" "$CFG.bak.$(date +%Y%m%d%H%M%S)"
    cp "$TPL" "$CFG"
    ok "已覆盖配置（原文件已备份）: $CFG"
  else
    ok "配置已存在，保留不动: $CFG"
    echo "    如需重新生成: bash $0 --force"
  fi
else
  cp "$TPL" "$CFG"
  ok "已生成配置: $CFG"
fi

echo
echo "接下来请按需编辑 $CFG ，然后依次运行："
echo "  1. sudo bash scripts/01-prepare-host.sh     # 宿主机准备（一次性）"
echo "  2. bash scripts/02-deploy-redroid.sh        # 部署 Android 容器"
echo "  3. bash scripts/03-install-alipay.sh        # 安装支付宝"
echo "  4. bash scripts/04-install-autojs.sh        # 安装 AutoJs6 + 脚本"
echo "  5. bash scripts/05-enable-schedule.sh       # 开启定时任务"
echo
