# 支付宝 · 蚂蚁森林自动收能量 / 蚂蚁庄园自动喂鸡（Redroid 容器版）

在自家服务器上用 Docker 跑一个**真实的 Android**（Redroid），装支付宝 + AutoJs6，
每天定时自动收能量、喂小鸡。全程用 `adb` 驱动，**不需要实体手机**。

```
宿主机 Linux（binder_linux + binderfs + PSI）
└─ Docker: redroid/redroid:12.0.0_64only-latest        ← 不是模拟器，是跑在内核上的 Android
   ├─ 支付宝  com.eg.android.AlipayGphone
   ├─ AutoJs6 org.autojs.autojs6（无障碍服务已由 adb 开启）
   └─ /sdcard/脚本/ant-forest.js  ant-manor.js
        ▲
        │ adb @ 127.0.0.1:5555 （仅 loopback，走 SSH 隧道）
        │
   宿主机 cron → scripts/run-task.sh → adb intent → AutoJs6 → 收能量 / 喂鸡
   可选"闹钟"：GitHub Actions → SSH → 服务器执行同一个 run-task.sh
```

---

## 前置条件

| 项 | 要求 |
|---|---|
| 系统 | Linux，推荐 Ubuntu 22.04 / 24.04 |
| 架构 | x86_64 或 arm64 |
| 内存 | **8 GB 起**（Redroid 很吃内存，6 GB 是下限） |
| 内核 | 支持 `binder_linux` 模块（Ubuntu generic 内核装 `linux-modules-extra` 即可）+ PSI |
| 软件 | Docker、`adb`（`apt install android-tools-adb`）、`curl`、`jq` |
| 可选 | `scrcpy`（登录支付宝 / 看屏幕时要用） |

> ⚠️ **不是所有 VPS 都能跑**。需要宿主机内核提供 binder。
> 普通 KVM 虚拟化的 Ubuntu 一般可以；OpenVZ / LXC 这类容器化 VPS 通常不行。
> 先跑 `sudo bash scripts/01-prepare-host.sh`，它会明确告诉你能不能跑。

---

## 快速开始

在服务器上克隆仓库后，一条命令：

```bash
bash deploy.sh
```

它会依次：生成配置 → 宿主机准备（自动 sudo）→ 部署 Redroid → 安装支付宝，
然后**停下来等你扫码登录**（这一步无法自动化）：

```bash
scrcpy -s 127.0.0.1:5555        # 打开支付宝 → 手机扫码登录
bash deploy.sh continue         # 登录后继续：AutoJs6 → 试跑 → 开定时
```

<details>
<summary>或者手动一步步执行</summary>

```bash
bash scripts/00-init-config.sh
sudo bash scripts/01-prepare-host.sh
bash scripts/02-deploy-redroid.sh
bash scripts/03-install-alipay.sh     # 之后用 scrcpy 扫码登录
bash scripts/04-install-autojs.sh
bash scripts/run-task.sh forest
bash scripts/05-enable-schedule.sh
```

</details>

---

## 推送到你自己的 Git 仓库

这个目录**已经是一个 git 仓库**：已 `git init -b main`，并做了一次初始 commit。

```bash
# 1) 在 GitHub / Gitee 新建一个空仓库，然后本地加 remote
git remote add origin git@github.com:<你的用户名>/<仓库名>.git

# 2) 推送
git push -u origin main
```

之后在服务器上：

```bash
git clone git@github.com:<你的用户名>/<仓库名>.git
cd <仓库名>
bash deploy.sh
```

- `.gitignore` 已排除 `config/config.env`（含通知 token）、`data/`、`logs/`、`apk/`、`docker-compose.yml`
- `.gitattributes` 强制 **LF 行尾** —— 在 Windows 上提交也不会把 `.sh` 改成 CRLF
- `deploy.sh` 会自动调 `sudo` 跑宿主机准备，不用整条命令加 sudo

---

## 常用命令

| 命令 | 作用 |
|---|---|
| `bash deploy.sh` | 一键全流程（到扫码登录那步停下） |
| `bash deploy.sh continue` | 扫码登录后继续：AutoJs6 → 试跑 → 定时 |
| `bash scripts/00-init-config.sh` | 生成 `config/config.env`（已有则保留） |
| `sudo bash scripts/01-prepare-host.sh` | 宿主机准备：binder / PSI / systemd 持久化 |
| `bash scripts/02-deploy-redroid.sh` | 生成 compose 并启动 Redroid，等到 `sys.boot_completed=1` |
| `bash scripts/03-install-alipay.sh` | 下载/安装支付宝 APK |
| `bash scripts/04-install-autojs.sh` | 安装 AutoJs6、开启无障碍、推送脚本 |
| `bash scripts/run-task.sh forest` | 收能量（一次） |
| `bash scripts/run-task.sh manor` | 喂小鸡（一次） |
| `bash scripts/run-task.sh all --screenshot` | 两个都做，60 秒后截屏存到 logs/ |
| `bash scripts/05-enable-schedule.sh` | 写入 crontab 定时任务 |
| `bash scripts/05-enable-schedule.sh --remove` | 移除定时任务 |
| `bash scripts/06-status.sh` | 状态一览 / 健康检查 |

---

## 配置（`config/config.env`）

全部参数集中在 `config/config.env`，改完不用重装。

| 变量 | 默认值 | 说明 |
|---|---|---|
| `REDROID_IMAGE` | `redroid/redroid:12.0.0_64only-latest` | 镜像。`_64only` 系列任何内核都能启动 |
| `CONTAINER_NAME` | `alipay-redroid` | 容器名 |
| `DATA_DIR` | `./data` | Android `/data` 的宿主机持久化目录 |
| `ADB_PORT` | `5555` | 只绑 `127.0.0.1`，**切勿暴露公网** |
| `REDROID_CPUS` / `REDROID_MEM_LIMIT` | `2` / `8g` | 资源限制 |
| `ENABLE_ROOT` | `true` | 打开 `ro.secure=0` / `ro.debuggable=1`（装 Magisk/LSPosed 时用） |
| `ENGINE_MODE` | `autojs` | `autojs`（默认）或 `sesame`（需自己配 LSPosed） |
| `AUTOJS_SCRIPT_DIR` | `/sdcard/脚本` | 设备端脚本目录 |
| `CRON_COLLECT_MORNING` | `0 7 * * *` | 早间收能量时间 |
| `CRON_COLLECT_EVENING` | `0 21 * * *` | 晚间收能量时间 |
| `CRON_MANOR` | `15 8 * * *` | 喂鸡时间 |
| `NOTIFY_CHANNEL` | `none` | `none` / `bark` / `webhook` / `telegram` |

---

## GitHub Actions 当"闹钟"

`.github/workflows/daily-trigger.yml` 已经写好。

**要点**：Actions 跑在 GitHub 的容器里，那里**没有 Android**，所以它不能直接执行任务。
它只负责当调度器 —— 通过 SSH 连到你的服务器执行 `scripts/run-task.sh`。

在仓库 `Settings → Secrets and variables → Actions` 添加：

| Secret | 内容 |
|---|---|
| `ALIPAY_SSH_HOST` | 服务器地址 |
| `ALIPAY_SSH_USER` | SSH 用户名 |
| `ALIPAY_SSH_KEY` | SSH 私钥（完整内容） |
| `ALIPAY_SSH_PORT` | SSH 端口（可选，默认 22） |
| `ALIPAY_PROJECT_DIR` | 服务器上本项目的绝对路径 |

> 注意：GitHub 的 cron 用 **UTC 时间**，且高峰期可能延迟几分钟。
> 北京时间 07:00 = UTC 23:00（前一天）。

---

> 想用更稳的 **LSPosed + 芝麻粒（Seedum）** 接口级方案？
> 见 [docs/SESAME-OPTIONAL.md](docs/SESAME-OPTIONAL.md)（需要 root，本项目默认不启用）。

## 工作原理

1. `01-prepare-host.sh` 加载 `binder_linux` 内核模块、挂载 `binderfs`，并写入 systemd 单元使其开机自启。
2. `02-deploy-redroid.sh` 用一组经过验证的 `androidboot.*` 参数启动 Redroid：
   `gpu_mode=guest`（无 GPU 时软件渲染）、`use_memfd=1`（替代废弃的 ashmem）等。
3. `03-install-alipay.sh` 从支付宝官方 CDN 下载 APK 并 `adb install`。
4. `04-install-autojs.sh` 安装 AutoJs6，并通过 `settings put secure enabled_accessibility_services`
   **直接用 adb 打开无障碍服务** → 用 `am start ...RunIntentActivity --es path ...` 可以无界面跑脚本。
5. `run-task.sh` 发一个 Intent 给 AutoJs6 的 `RunIntentActivity`，带上 `path` 参数，
   AutoJs6 读取该脚本并执行（收能量 / 喂鸡的 UI 自动化）。
6. `05-enable-schedule.sh` 把三条 cron 写进 crontab，每天定时调用 `run-task.sh`。

更详细的设计说明见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

---

## 出问题了？

先看 [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)。

最常见的三条：

| 症状 | 原因 | 解决 |
|---|---|---|
| Android 一直起不来，`sys.boot_completed` 空 | 宿主机 PSI 没开 → `lmkd` 反复退出 | 内核参数加 `psi=1`，重启后 `cat /proc/pressure/memory` 有输出 |
| `docker compose up` 报 binder 相关错误 | 没跑 `01-prepare-host.sh`，或 /dev/binderfs 没挂 | `sudo bash scripts/01-prepare-host.sh` |
| `am start` 说 Activity not found | AutoJs6 没装 / 包名不对 | `bash scripts/06-status.sh` 看哪一步缺失 |

---

## 风险与免责

- 这类自动化**可能违反支付宝用户协议**；账号被风控（限流、验证码、限制登录）的风险**由使用者自行承担**。
- 建议用**小号**先试，不要拿主账号。
- 不要频繁调用；本项目的默认频率是每天 2 ~ 3 次，这是有意为之。
- 本项目仅供学习/个人使用，请勿用于任何非法用途。

---

## 项目结构

```
.
├── README.md
├── deploy.sh                  # ★ 一键部署入口
├── Makefile
├── .gitattributes             # 强制 LF 行尾
├── LICENSE
├── config/
│   ├── config.env.example     # 配置模板
│   └── autojs/
│       ├── ant-forest.js      # 蚂蚁森林 收能量脚本
│       └── ant-manor.js       # 蚂蚁庄园 喂鸡脚本
├── scripts/
│   ├── lib.sh                 # 公共库
│   ├── 00-init-config.sh
│   ├── 01-prepare-host.sh
│   ├── 02-deploy-redroid.sh
│   ├── 03-install-alipay.sh
│   ├── 04-install-autojs.sh
│   ├── 05-enable-schedule.sh
│   ├── 06-status.sh
│   └── run-task.sh            # 触发一次任务
├── docs/
│   ├── ARCHITECTURE.md
│   ├── TROUBLESHOOTING.md
│   └── SESAME-OPTIONAL.md    # 可选升级：LSPosed + 芝麻粒
├── .github/workflows/daily-trigger.yml
├── apk/                       # 下载的 APK（gitignore）
├── logs/                      # 运行日志（gitignore）
└── data/                      # Android /data（gitignore）
```

---

## 说明：本仓库的验证程度

- **接口约定均来自真实源码**：AutoJs6 的 `RunIntentActivity` / `ScriptIntents`（`path` extra）、
  无障碍服务组件名 `org.autojs.autojs.core.accessibility.AccessibilityServiceUsher`、
  支付宝官方 APK 直链、Redroid 的 `androidboot.*` 参数 —— 都逐个核对过。
- **未做端到端实跑**：编写环境里没有 Docker，所以没有真正把这套流程跑一遍。
  **首次部署请按上面的 5 步逐条执行**，每步都会有校验输出；卡住就看 TROUBLESHOOTING。
- AutoJs6 的 UI 选择器（`textContains(...)`）依赖支付宝界面文案，**支付宝改版后可能需要调整**
  `config/autojs/*.js` 里的 `CFG` / 选择器字符串 —— 脚本已经做了防御，找不到控件时会安全退出，不会乱点。
