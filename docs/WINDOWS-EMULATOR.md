# Windows 部署（安卓模拟器 + AutoJs6，不用 Docker）

> 这是 Windows 上**最省事、成功率最高**的路线：用一个 Windows 安卓模拟器当"手机"，
> 装支付宝 + AutoJs6，用本项目自带的 **Web 控制台**（本机 Python 跑，浏览器打开）来操作。

## 为什么用模拟器而不是 Redroid

Redroid 是"Android 直接跑在 Linux 内核上"，硬性依赖内核有 `binder`。WSL2 的内核没有、也改不动，
所以在 Windows 上要么自编译 WSL 内核（折腾），要么换一条路。
**安卓模拟器自带它自己的 Android（QEMU 虚拟出来的完整系统），完全不依赖 Windows/WSL 的内核**，
装好就能用，所以这条路最稳。

代价：放弃 Docker/Redroid 这套，改成"模拟器 + adb"。但控制台、AutoJs 脚本、定时这些全都能复用。

---

## 1. 装一个安卓模拟器

任选一个（都自带 adb 调试能力）：

| 模拟器 | 开启 ADB 调试 | 默认 adb 连接地址 |
|---|---|---|
| **雷电模拟器 LDPlayer 9** | 设置 → 其它设置 → 打开「ADB 调试」→「开启本地连接」 | `127.0.0.1:5555`（多开依次 5555/5557…） |
| **MuMu 模拟器 12** | 设置 → 其他 → 打开「ADB 调试」 | `127.0.0.1:16384`（多开 +32） |
| **BlueStacks 5** | 设置 → 高级 → 「Android 调试 (ADB)」开启 | 端口随机，见其设置里的 `adb connect` 提示 |
| **Google AVD** | 用 Android Studio 创建 AVD，用 SDK 自带 adb | `emulator-5554`（自动出现在 adb devices） |

**建议用雷电或 MuMu**（都带 ARM 兼容层，跑支付宝这类 App 成功率更高）。

启动模拟器，进入系统桌面，并登录一个**小号**（后面要在里面扫码登录支付宝）。

---

## 2. 准备 adb

控制台靠 `adb` 连模拟器。三种任一即可：

- 装 Android **platform-tools**（含 `adb.exe`）并加入 PATH；或
- 直接用模拟器自带的 adb：
  - 雷电：`C:\LDPlayer\LDPlayer9\adb.exe`
  - MuMu：`C:\Program Files\Netease\MuMu Player 12\shell\adb.exe`
- 运行启动脚本时用 `-AdbPath "C:\...\adb.exe"` 指定。

验证（在 PowerShell）：

```powershell
adb devices
# 应能看到类似  127.0.0.1:5555    device   或   emulator-5554   device
```

如果**没有设备**：回到模拟器设置把「ADB 调试 / 本地连接」打开再试。

> 装了多个设备/多开时，用 `-AdbSerial 127.0.0.1:5555` 指定；或在 `config/config.env` 里设 `ADB_SERIAL`。

---

## 3. 启动 Web 控制台

在仓库根目录，PowerShell：

```powershell
powershell -ExecutionPolicy Bypass -File deploy-windows-emulator.ps1
```

它会：检测 Python → 建虚拟环境装依赖（Flask/APScheduler）→ 找到 adb → 打印当前 adb 设备 →
启动控制台并打开浏览器 `http://localhost:8080`。

可选参数：`-Port 8080`、`-AdbSerial 127.0.0.1:5555`、`-AdbPath "C:\...\adb.exe"`。
这个窗口保持开着就是服务在跑；`Ctrl+C` 或关窗口即停止。

> 需要 Python 3（安装时勾选 "Add python.exe to PATH"）。

---

## 4. 在控制台里操作

浏览器打开 `http://localhost:8080`（顶部「模拟器」卡片变成"运行中"即连上了）：

1. 等「Android 启动」= 已就绪；
2. 点 **安装支付宝**（自动下载/安装 APK）；
3. 点 **截屏看屏幕** → 用真手机**扫码登录**支付宝（这步无法自动化）；
4. 点 **安装 AutoJs6 + 推送脚本**（自动按模拟器架构选包、开无障碍、推脚本）；
5. 点 **试跑收能量** 确认能跑；
6. 到「定时计划」里启用定时。

---

## 5. 常见问题

| 现象 | 处理 |
|---|---|
| 控制台里模拟器一直"未连接/offline" | 面板会**自动扫描常见端口**；仍不行就点「手动任务 → adb 诊断」，它会列出 adb 路径、`adb devices`、各端口尝试结果。对照上面的端口表：MuMu12=16384、雷电/蓝叠=5555、夜神=62001。必要时用 `-AdbSerial 127.0.0.1:<端口>` 或 `-AdbPath "C:\...\adb.exe"` |
| `adb` 命令找不到 | 装 platform-tools 入 PATH，或 `-AdbPath` 指到某个 adb.exe |
| 安装支付宝失败 / 装了闪退 | 换 MuMu/雷电（带 ARM 兼容层），或手动下载支付宝 APK 放到 `apk/alipay*.apk` 再重试 |
| AutoJs6 装上了但无障碍没开 | 面板再点一次「安装 AutoJs6」，或到系统设置里手动给 AutoJs6 开无障碍 |
| 支付宝提示环境异常 / 风控 | 模拟器确实可能被支付宝风控；用**小号**、降低频率；这也是本项目的通用风险 |
| 端口 8080 被占用 | 换端口：`-Port 8090` |

---

## 6. 和 Docker/Redroid 路线的关系

- 三种系统里，**Linux 仍推荐 Redroid（Docker）**（`deploy-linux.sh`）。
- **Windows 推荐本路线的模拟器**（`deploy-windows-emulator.ps1`）。
- 控制台是同一套 `panel/`：`PANEL_BACKEND=redroid` 时管 Docker 容器，`PANEL_BACKEND=emulator`
  时用 adb 管模拟器；其余（装 App、跑任务、定时、日志、截屏）完全一致。
