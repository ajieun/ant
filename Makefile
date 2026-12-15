# 支付宝偷能量 / 喂小鸡 —— 常用命令入口
# 用法: make <目标>

SHELL := /bin/bash

.PHONY: help deploy continue init host container alipay autojs schedule status unschedule forest manor all

help:
	@echo "可用目标:"
	@echo "  make deploy      # ★ 一键全流程：配置 → 宿主机 → 容器 → 支付宝（到扫码登录为止）"
	@echo "  make continue    # 扫码登录之后：AutoJs6 → 试跑 → 开定时"
	@echo "  make init        # 生成 config/config.env"
	@echo "  make host        # 宿主机准备 (sudo, 一次性)"
	@echo "  make container   # 只部署 Redroid 容器"
	@echo "  make alipay      # 安装支付宝"
	@echo "  make autojs      # 安装 AutoJs6 + 推送脚本"
	@echo "  make schedule    # 开启 crontab 定时"
	@echo "  make unschedule  # 关闭 crontab 定时"
	@echo "  make status      # 状态一览"
	@echo "  make forest      # 手动跑一次：收能量"
	@echo "  make manor       # 手动跑一次：喂小鸡"
	@echo "  make all         # 两个都做（带截屏）"

deploy:     ; bash deploy.sh
continue:   ; bash deploy.sh continue
init:       ; bash scripts/00-init-config.sh
host:       ; sudo bash scripts/01-prepare-host.sh
container:  ; bash scripts/02-deploy-redroid.sh
alipay:     ; bash scripts/03-install-alipay.sh
autojs:     ; bash scripts/04-install-autojs.sh
schedule:   ; bash scripts/05-enable-schedule.sh
unschedule: ; bash scripts/05-enable-schedule.sh --remove
status:     ; bash scripts/06-status.sh
forest:     ; bash scripts/run-task.sh forest
manor:      ; bash scripts/run-task.sh manor
all:        ; bash scripts/run-task.sh all --screenshot
