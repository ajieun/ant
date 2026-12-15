# 故障排查（TROUBLESHOOTING）

> **第一原则：看日志，不要猜。**
> 几乎每个问题都能用下面这两条命令在几秒内定位。

```bash
# 1) 宿主机 / 容器日志
docker logs --tail 200 alipay-redroid

# 2) Android 的全量日志
adb logcat -b all -d > boot.log 2>&1
grep -iE 'exec format|lmkd|SurfaceFlinger|FATAL|boot_progress|dalvik-cache' boot.log | head -50
```

---

## 症状 → 原因 → 解决

| 看到什么 | 真正的原因 | 怎么办 |
|---|---|---|
| adb 能连，`sys.boot_completed` 空，scrcpy 说 *No service published for: input* | `system_server` 没起来 —— 90% 是下面两条之一 | 看下一行 |
| 拉镜像报 `failed to resolve reference "docker.io/redroid/redroid:xxx": not found` | 这个 tag 在 Docker Hub 上根本不存在（典型坑：`11.0.0_64only-latest`，Android 11 官方没有 `_64only` 版） | 换成本项目默认的 `redroid/redroid:12.0.0_64only-latest`；可用 tag 见 https://hub.docker.com/r/redroid/redroid/tags |
| `cannot execve('/system/bin/app_process32'): Exec format error` | 内核缺 32 位 COMPAT 或镜像不兼容 | 用 `_64only` 镜像（本项目的默认 `12.0.0_64only-latest` 就不会有这问题） |
| `critical process 'lmkd' exited 4 times before boot completed` | **PSI 没开** → lmkd 自杀 | 内核参数加 `psi=1`；重启后 `cat /proc/pressure/memory` 应有输出 |
| 卡在 `Waiting for service SurfaceFlinger` | GPU 模式不对 | 确认 compose 里有 `androidboot.redroid_gpu_mode=guest` |
| `init: cpuset cgroup controller is not mounted!` | **无害警告** | **忽略** |
| `Error creating cache dir /data/dalvik-cache` | `./data` 脏了 | 停容器，清 `./data`，重新 `02-deploy-redroid.sh` |
| `modprobe: FATAL: Module binder_linux not found` | 内核没有 binder 模块 | `apt install linux-modules-extra-$(uname -r)`，或换一台 VPS |
| `mount: unknown filesystem type 'binder'` | binder 模块还没加载 | 重跑 `01-prepare-host.sh`（先 `modprobe binder_linux ...` 等 5 秒） |
| adb 显示 `offline` / `unauthorized` | 系统还没起来 / 镜像崩了 | 先解决启动问题 |
| 一开始好的，重启后坏了 | systemd unit 没 enable | 检查 `systemctl status dev-binderfs.mount binder-bindmounts.service` |

---

## 逐步排查命令

### 0. 整体状态
```bash
bash scripts/06-status.sh
```

### 1. 宿主机是否合格
```bash
lsmod | grep binder                       # 有 binder_linux
cat /proc/pressure/memory                 # 有 some avg10=...
mountpoint /dev/binderfs && echo OK
ls -l /dev/binder /dev/hwbinder /dev/vndbinder   # 三个字符设备
```

### 2. 容器状态
```bash
docker ps -a --filter name=alipay-redroid
docker logs --tail 200 alipay-redroid
docker inspect -f '{{.State.Health.Status}}' alipay-redroid
```

### 3. Android 是否起来了
```bash
adb connect 127.0.0.1:5555
adb devices
adb shell getprop sys.boot_completed    # 必须是 1
adb shell getprop ro.build.version.release
```

### 4. 如果 `sys.boot_completed` 为空 —— 找出为什么
```bash
adb logcat -b all -d > /tmp/boot.log 2>&1
grep -iE 'exec format|app_process32|lmkd|SurfaceFlinger' /tmp/boot.log | head -30
```

- 有 `exec format` / `app_process32` → 换 `_64only` 镜像
- 有 `lmkd ... exited` → PSI（见上）
- 有 `SurfaceFlinger` → gpu 模式

如果 adb 都连不上，看 `docker logs` 和 `sudo dmesg | tail -250`。

---

## 自动化相关

### `am start` 报 Activity not found / Error

```bash
adb shell pm list packages | grep autojs
# 没有 → bash scripts/04-install-autojs.sh
```

正确触发方式（`scripts/run-task.sh` 已封装）：

```bash
adb shell am start \
  -n org.autojs.autojs6/org.autojs.autojs.external.open.RunIntentActivity \
  -a android.intent.action.VIEW \
  --es path "/sdcard/脚本/ant-forest.js"
```

### 脚本跑了但没效果 / 找不到控件

1. 先看 AutoJs6 的日志：
   ```bash
   adb logcat -d | grep -iE 'autojs|AutoJs' | tail -100
   ```
2. 用截屏看现场：
   ```bash
   adb exec-out screencap -p > /tmp/screen.png
   # 然后在你电脑上打开 /tmp/screen.png
   ```
   或者 `bash scripts/run-task.sh forest --screenshot`（60 秒后自动截屏到 logs/）。
3. 支付宝界面改版了 → 修改 `config/autojs/ant-forest.js` 的 `CFG` 和选择器字符串
   （`textContains(...)` / `descContains(...)`），重新 `bash scripts/04-install-autojs.sh` 推送脚本。

### 无障碍服务没生效

```bash
adb shell settings get secure enabled_accessibility_services
adb shell settings get secure accessibility_enabled
```

如果没有 `org.autojs.autojs.core.accessibility.AccessibilityServiceUsher`，重跑
`bash scripts/04-install-autojs.sh`。

### 屏幕黑屏 / 脚本被锁屏挡住

```bash
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb shell locksettings set-disabled true
```

---

## 彻底重置（重来一遍）

```bash
docker rm -f alipay-redroid
sudo rm -rf ./data      # ！会清掉 Android 里的一切（包括已登录的支付宝）
bash scripts/02-deploy-redroid.sh
bash scripts/03-install-alipay.sh
```

---

## 从这里挖到的英文原文（更详细的 Redroid 实战）

- Redroid 官方文档：https://github.com/remote-android/redroid-doc
- 一份 Oracle Cloud ARM64 + ReDroid + KernelSU + LSPosed 的完整实战手册：
  https://github.com/rishi058/REDROID
  （里面有大量 Android 启动失败的诊断记录，本项目 `01-prepare-host.sh` 的 systemd unit 写法就参考了它）
