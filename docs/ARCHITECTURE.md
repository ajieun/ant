# 架构说明（ARCHITECTURE）

本文说明这套方案为什么这样设计，以及每个环节的依据。

---

## 1. 为什么是 Redroid，而不是"模拟器"

**Redroid（Remote Android）** 不是模拟器。模拟器要翻译 CPU 指令、虚拟硬件，慢且容易被 App 识别。
Redroid 是**把真实的 Android 用户态直接跑在 Linux 内核上**，共享宿主机内核：
`binder_linux` + `binderfs` + `memfd` 这些 Android 依赖的内核设施由宿主机提供。

因此它：

- 启动快、性能接近真机（Android 11 在软渲染下也能用）
- 支付宝能正常安装运行
- 支持 `ro.*` / `androidboot.*` 属性注入（可伪装机型）

代价是它对**宿主机内核**有硬性要求 —— 下面详细说。

---

## 2. 宿主机必须先满足的两个内核条件

### 2.1 Binder —— Android 的"神经系统"

Android 里所有进程通信（ActivityManager、WindowManager…）都走 **Binder IPC**。
它由 `binder_linux` 内核模块提供，通过 `binderfs` 文件系统暴露成设备节点：

```
/dev/binderfs/binder     →  /dev/binder
/dev/binderfs/hwbinder   →  /dev/hwbinder
/dev/binderfs/vndbinder  →  /dev/vndbinder
```

`01-prepare-host.sh` 做的事情：
`modprobe binder_linux devices="binder,hwbinder,vndbinder"` → 挂 `binderfs` → bind mount 到
`/dev/*` → 写 systemd unit（`dev-binderfs.mount` + `binder-bindmounts.service`）保证重启后还在。

**如果宿主机内核没有 `binder_linux`**，这套方案就跑不了。普通 KVM 虚拟化的 Ubuntu
装 `linux-modules-extra-$(uname -r)` 就有；OpenVZ / LXC 这类容器化 VPS 通常没有。

### 2.2 PSI —— 没它 Android 永远起不来

Android 11+ 的 `lmkd`（低内存杀手）靠 **PSI（Pressure Stall Information）** 感知内存压力。
如果 `/proc/pressure/memory` 不存在，`lmkd` 会反复退出：

```
init: critical process 'lmkd' exited 4 times before boot completed
```

因为 `lmkd` 是 **critical service**，退出 4 次后 `init` 就放弃启动 —— 结果就是
**adb 能连上，但 `sys.boot_completed` 永远是空，scrcpy 报 "No service published for: input"**。

解决：内核参数加 `psi=1`（Ubuntu 的 generic 内核通常默认就开了 PSI，脚本会检测并提示）。
判断方法：`cat /proc/pressure/memory` 能打印 `some avg10=...` 就对了。

### 2.3 一个常见的误报（cgroup）

日志里会看到：

```
init: cpuset cgroup controller is not mounted!
init: Failed to mount cgroup v2
```

**这是无害的**，Redroid 维护者原话是 "All redroid releases should boot on cgroup v2"。
不要为它去折腾 cgroup v1 —— 不是它的原因。

---

## 3. 一次启动的完整链路（排查故障时看这里）

| 阶段 | 进程 | 作用 | 挂了会看到 |
|---|---|---|---|
| 1 | `/init` | Android 的 PID 1，读启动参数、挂文件系统 | 容器立即退出 / 启动循环 |
| 2 | `servicemanager` | 服务注册表 | "No service published for: X" |
| 3 | `surfaceflinger` | 显示合成器（headless 也要它） | 卡在 "Waiting for service SurfaceFlinger" |
| 4 | `lmkd` | 低内存杀手（critical） | "critical process 'lmkd' exited N times" |
| 5 | `zygote` | 所有 App 的模板进程 | 框架起不来 |
| 6 | `system_server` | 80 多个系统服务 | adb 连上但啥也不能干 |
| 7 | `sys.boot_completed=1` | 启动完成的标志 | 永远到不了 |

**经验**：绝大多数"能连 adb 但用不了"的情况 = `system_server` 没起来。
去读 logcat，不要猜。

---

## 4. 容器参数（`02-deploy-redroid.sh` 生成的 compose）

| 参数 | 为什么 |
|---|---|
| `privileged: true` | Android 需要大量内核权限（mount、binder、cgroup） |
| `security_opt: apparmor:unconfined, seccomp:unconfined` | 宿主机 AppArmor/seccomp 会挡住 Android 的 mount/syscall |
| `/dev/binderfs/*` 挂进容器 | 宿主机准备好的 binder 设备 |
| `/dev/null:/dev/kmsg` | 防止 Android 的日志风暴灌满宿主机 dmesg |
| `ports: 127.0.0.1:5555:5555` | **只绑 loopback**，adb 必须走 SSH 隧道（公网 5555 = 裸奔，有被入侵的先例） |
| `androidboot.redroid_gpu_mode=guest` | headless 服务器没 GPU → 软件渲染 |
| `androidboot.use_memfd=1` | 新内核上 ashmem 已被废弃，用 memfd 替代 |
| `androidboot.redroid_width/height/dpi` | 屏幕参数（UI 自动化依赖它） |
| `ro.secure=0`、`ro.debuggable=1`、`androidboot.selinux=permissive` | 可选：root 相关（给 Magisk/LSPosed 路线铺路） |
| `mem_limit` / `pids_limit` | 保证把 Android 的胃口关在笼子里，别拖垮宿主机 |
| `healthcheck: getprop sys.boot_completed` | 容器健康状态一目了然 |

---

## 5. 自动化：为什么用 AutoJs6 + adb Intent

### 5.1 三种路线对比

| 路线 | 原理 | 需要 root | 优点 | 缺点 |
|---|---|---|---|---|
| **AutoJs6（本项目默认）** | 无障碍服务做 UI 自动化 | ❌ | 部署全自动，不用 root | 依赖界面文案，支付宝改版可能失效 |
| 芝麻粒 / Seedum (LSPosed) | Hook 支付宝内部方法，接口级调用 | ✅ 要 LSPosed | 功能全，稳 | 要 Magisk + LSPosed，装配复杂，有检测风险 |
| 纯 cookie + mtop API | 服务端复刻接口 | ❌ | 不用 Android | 有 x-sign 签名校验，风控，基本不可行 |

### 5.2 AutoJs6 零界面触发链（已核对源码）

AutoJs6 的 `AndroidManifest.xml` 里：

- `org.autojs.autojs.external.open.RunIntentActivity` 是 **exported=true** 的 Activity；
- 它调用 `ScriptIntents.prepareLaunch(context, intent)`，其中读的 key 是 **`path`**（`EXTRA_KEY_PATH = "path"`）。

所以从 adb 可以这样触发（`scripts/run-task.sh` 做的事）：

```bash
adb shell am start \
  -n org.autojs.autojs6/org.autojs.autojs.external.open.RunIntentActivity \
  -a android.intent.action.VIEW \
  --es path "/sdcard/脚本/ant-forest.js"
```

> 注意：`ScriptExecutionIntentService` 虽然同名，但它在 manifest 里**没有 exported**，
> Android 11+ 的 shell 生不了它 —— 所以必须走 `RunIntentActivity` 这条路。

### 5.3 无障碍服务（不用手动去设置里点）

AutoJs6 的无障碍服务组件是：

```
org.autojs.autojs6/org.autojs.autojs.core.accessibility.AccessibilityServiceUsher
```

（`AccessibilityServiceUsher` 继承自 core 的 `AccessibilityService`，就是真正的无障碍服务。）

用 adb 直接打开（`04-install-autojs.sh` 做的事）：

```bash
adb shell settings put secure enabled_accessibility_services \
  org.autojs.autojs6/org.autojs.autojs.core.accessibility.AccessibilityServiceUsher
adb shell settings put secure accessibility_enabled 1
```

---

## 6. 定时调度

两条路，二选一或者都用：

1. **宿主机 crontab**（`05-enable-schedule.sh`）：
   ```
   0 7 * * *  cd <项目目录> && bash scripts/run-task.sh forest
   0 21 * * * cd <项目目录> && bash scripts/run-task.sh forest
   15 8 * * * cd <项目目录> && bash scripts/run-task.sh manor
   ```
   用 `# >>> alipay-automation >>>` 标记块包起来，可以被重复执行/删除。

2. **GitHub Actions**（`.github/workflows/daily-trigger.yml`）：
   Actions 的 runner 里没有 Android —— 它只当"闹钟"，SSH 到服务器执行同一个 `run-task.sh`。

---

## 7. 目录与持久化

- Redroid 的 `/data` 挂到 `./data`（宿主机）→ 装过的 App、登录态、脚本都在里面，容器重建不丢。
- `apk/` 放下载好的 APK 缓存；`logs/` 放运行日志。
- `docker-compose.yml` 由 `02-deploy-redroid.sh` 根据 `config/config.env` 生成（勿手工改）。

---

## 8. 安全性

- **ADB 端口绝不可暴露公网**。`ports` 写死 `127.0.0.1:5555:5555`；
  远程看屏请用 SSH 隧道：`ssh -L 5555:127.0.0.1:5555 user@server` 再 `adb connect 127.0.0.1:5555`。
- Redroid 容器是 privileged，跑在你这台服务器上等于"这台机器归 Android 管" —— 只放自己的、可信的环境。
- 项目里不要提交 `config/config.env`（可能有通知 token）。
