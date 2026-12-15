# 可选升级路线：LSPosed + 芝麻粒（Seedum）

> 本项目默认用 **AutoJs6（无障碍 UI 自动化）**，不需要 root。
> 如果你想要更稳、功能更全的"接口级"方案，可以再往上叠 **LSPosed + 芝麻粒**。
> 这一条**没有脚本化**（它需要 GUI 手动步骤），下面是路径指引。

## 为什么要升级

| | AutoJs6（默认） | 芝麻粒 Seedum（LSPosed） |
|---|---|---|
| 原理 | 点屏幕（无障碍） | Hook 支付宝内部方法，直接调接口 |
| 需要 root | ❌ | ✅（Magisk / KernelSU） |
| 稳定性 | 依赖界面文案，改版可能失效 | 稳 |
| 功能 | 收能量 / 喂鸡 | 森林、庄园、农场、新村、海洋… |

## 前置：当前镜像已启用 root 相关属性

`config/config.env` 里默认：

```
ENABLE_ROOT="true"
ENABLE_SELINUX_PERMISSIVE="true"
```

这会给容器加上 `ro.secure=0`、`ro.debuggable=1`、`androidboot.selinux=permissive`，
是后面装 Magisk 的前提。改完要重新 `bash scripts/02-deploy-redroid.sh` 生效。

## 路线 A：预置 Magisk 的镜像（最省事）

社区有一个带 Magisk 的 Android 11 Redroid 镜像（ARM 架构）：

```
abing7k/redroid:a11_gapps_magisk_arm
```

把 `REDROID_IMAGE` 改成它，重新 `02-deploy-redroid.sh`。
（参考：https://github.com/abing7k/redroid-script）

## 路线 B：在自建镜像上 bootless Magisk（更折腾）

可以参考这份实战手册的 Part 7（Step 10 ~ 13.5）：
https://github.com/rishi058/REDROID/blob/HEAD/Magisk_setup/vps-redroid-magisk-setup.md

要点（该手册的实测结论）：

- 装完等 2-3 分钟首次 Magisk setup；Magisk 显示 N/A 时手动跑一遍 setup 命令。
- **LSPosed 必须通过 Magisk App 的 GUI 安装**（"模块 → 从本地安装"），
  直接把模块目录塞进 `/data/adb/modules/` 会出现"假成功"（Manager 显示 Not installed）。
- 打开 Zygisk：Magisk 设置里开；GUI 存不上时，可以用 sqlite 写 `magisk.db`。
- **不要**在 GUI 里点 Reboot（会 boot-loop）—— 用 `docker restart alipay-redroid`。
- Android 13 的 bootless Magisk 在部分 ARM64 主机上会遇到 `magiskpolicy` SIGABRT，
  用 Android 11 镜像规避。

## 装芝麻粒模块

下载：https://github.com/LazyImmortal/Seedum （芝麻粒原版已迁移到这个项目）

* 安装 APK → 在 LSPosed 里勾选作用域 `com.eg.android.AlipayGphone` → 重启容器
* 打开芝麻粒的设置界面，勾要做的任务（收能量、喂鸡、农场…）
* 具体功能与配置看项目 README / Wiki

## 切换 ENGINE_MODE = sesame 之后

`config/config.env` 里 `ENGINE_MODE="sesame"` 只是一个标记，告诉你自己用哪条路；
`run-task.sh` 的 `forest` / `manor` 还是走 AutoJs6 的 Intent。

如果要定时触发芝麻粒的任务，可以在 crontab 里改成直接拉起支付宝（芝麻粒会自己按配置跑）：

```bash
adb shell am start -n com.eg.android.AlipayGphone/.AlipayLogin
```

（或者用芝麻粒自己内置的定时任务。）
