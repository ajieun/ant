# 在 Windows 上部署（WSL2 + Docker + 控制台）

> 目标：在 Windows 电脑上跑 Redroid（Android），装支付宝 + AutoJs6，定时收能量/喂鸡，
> 并用浏览器里的**可视化控制台**操作全部流程。

---

## 为什么不能"原生"跑在 Windows

Redroid 不是模拟器，它是一个跑在 **Linux 内核**上的 Android 容器，硬性依赖：

- **binder / binderfs**（Android 的进程间通信核心）
- **PSI**（内存压力监控，Android 11+ 的 lmkd 依赖）

Windows 内核没有这些，所以必须借助一个真正的 Linux 内核。**WSL2** 就是微软提供的轻量 Linux 虚拟机，
再配合 Docker Desktop，就能原样跑这套 Docker 方案。你要做的唯一"额外"事情是：
**给 WSL2 换一个带 binder 的内核**（WSL2 默认内核不含 binder）。

```
Windows
└─ WSL2（Ubuntu + 自定义内核：binder + PSI）
   └─ Docker（Docker Desktop 的 WSL2 后端）
      ├─ redroid 容器  → Android
      └─ panel 容器    → Web 控制台  →  浏览器 http://localhost:8080
```

---

## 前置条件

| 项 | 要求 |
|---|---|
| 系统 | Windows 10 21H2+ / Windows 11 |
| WSL2 | 已启用；装一个发行版，如 `wsl --install -d Ubuntu` |
| Docker | Docker Desktop，设置里开启 *Use the WSL 2 based engine*，并在 *Resources → WSL integration* 勾选你的 Ubuntu |
| 磁盘 | WSL 所在盘预留 ~15 GB（编译内核要 ~10 GB，可事后清理） |
| 内存 | 建议给 WSL 8 GB+（在 `.wslconfig` 里配） |

验证三件套（PowerShell 里）：

```powershell
wsl -l -v                      # 有 Ubuntu，VERSION=2
wsl -d Ubuntu -e bash -lc "docker version"   # 能看到 Server 版本
```

---

## 步骤

### 1. 把仓库放到 WSL 里（不要放 /mnt/c）

Docker 构建、bind mount 在 Windows 文件系统（`/mnt/c/...`）上**很慢**。建议克隆到 WSL 的家目录：

```bash
wsl -d Ubuntu
cd ~
# 用你自己的仓库地址
git clone <你的仓库地址> alipay-auto && cd alipay-auto
```

### 2. 构建带 binder 的 WSL2 内核（一次性）

在 WSL 里：

```bash
bash windows/build-wsl-kernel.sh
```

脚本会安装依赖、拉微软官方内核源码、打开 `ANDROID_BINDER_IPC / BINDERFS / PSI` 等选项并编译，
最后把内核拷到 `%UserProfile%\wsl-kernel\bzImage`。

> 编译 20~40 分钟。若报错，多半是缺依赖（脚本已 apt 安装）或磁盘不足。

### 3. 让 WSL 使用新内核

编辑（没有就新建）Windows 用户目录下的 `%UserProfile%\.wslconfig`（可参考 `windows/.wslconfig.example`）：

```ini
[wsl2]
kernel=C:\\Users\\<你的用户名>\\wsl-kernel\\bzImage
memory=8GB
swap=4GB
```

然后：

```powershell
wsl --shutdown
```

重新打开 WSL，验证：

```bash
grep -w binder /proc/filesystems        # 应输出 ...binder
```

### 4. 一键部署（Windows PowerShell，在仓库根目录）

```powershell
powershell -ExecutionPolicy Bypass -File deploy-windows.ps1
```

它会：检查 WSL / Docker → 检查 WSL 内核是否有 binder → 以 root 运行 `windows/prepare-wsl.sh`（挂载 binderfs）→
生成配置 → `docker compose up -d --build`（拉起 `redroid` + `panel`）→ 等控制台就绪 → 自动打开浏览器。

> 脚本为兼容 Windows PowerShell 5.1 **全程用英文提示**（旧版因中文编码导致解析报错，已修）。
> 可选参数：`-Distro <名称>`、`-RepoWslPath <WSL内路径>`、`-SkipPrepare`、`-SkipKernelCheck`。
> 脚本把所有命令**用 base64 中转**再在 WSL 内解码执行，所以**含中文的 `/mnt/c/...` 路径也能正确识别**（旧版会乱码）。
> 仍建议把仓库克隆到 WSL 家目录（如 `~/alipay-auto`）以提升构建/挂载速度，可用 `-RepoWslPath` 指定。

也可以手动分步（在 WSL 里）：

```bash
sudo bash windows/prepare-wsl.sh
bash scripts/00-init-config.sh
bash scripts/02-deploy-redroid.sh      # 生成 compose 并启动；首次会构建控制台镜像
```

### 5. 打开控制台

浏览器访问 **http://localhost:8080**。在里面：

1. 等「Android 启动」变为就绪（首次 1~3 分钟）；
2. 点「安装支付宝」；
3. 点「截屏看屏幕」，用手机**扫码登录**（这步无法自动化）；
4. 点「安装 AutoJs6 + 推送脚本」；
5. 点「试跑收能量」确认能跑；
6. 到「定时计划」里启用定时。

---

## 局域网 / 其它设备访问控制台

默认只转发到 Windows 本机 `localhost`。要让同局域网手机/别的电脑访问：

1. `config/config.env` 里 `PANEL_BIND="0.0.0.0"`（默认已是），`PANEL_PORT="8080"`；
2. Windows 防火墙放行 8080（管理员 PowerShell）：
   ```powershell
   New-NetFirewallRule -DisplayName "alipay-panel" -Direction Inbound -LocalPort 8080 -Protocol TCP -Action Allow
   ```
3. 用 `http://<这台Windows的局域网IP>:8080` 访问。

> ⚠️ 不要把 8080 直接暴露到公网（控制台能启停容器、截屏）。需要远程访问请走 SSH/VPN。

---

## 常见问题

| 现象 | 原因 / 解决 |
|---|---|
| `prepare-wsl.sh` 报「内核不支持 binder」 | 还没换内核：跑 `build-wsl-kernel.sh` → 配 `.wslconfig` → `wsl --shutdown` → 重试 |
| Redroid 卡在启动，`sys.boot_completed` 一直空 | 多半是 **PSI 没开**：用 `build-wsl-kernel.sh` 的内核（已开 PSI）；或看 `docker logs alipay-redroid` |
| `docker version` 在 WSL 里报连不上 | Docker Desktop 没开启该发行版的 WSL 集成；在 Docker Desktop 设置里勾选 |
| 控制台容器 `docker.sock` 权限错误 | 保持 compose 默认（挂载 `/var/run/docker.sock`，容器内以 root 运行）即可；Docker Desktop 下默认可用 |
| 构建/启动特别慢 | 仓库放在了 `/mnt/c`，挪到 WSL 家目录 `~` 下 |
| 浏览器打不开 `localhost:8080` | 等镜像构建完成；`docker logs -f alipay-panel` 看进度；确认 `docker ps` 里 `alipay-panel` 在运行 |
| 想彻底重来 | `docker compose down`；`sudo rm -rf data`；再 `bash scripts/02-deploy-redroid.sh` |

---

## 说明

- WSL2 里 Redroid 只能用**软件渲染**（`androidboot.redroid_gpu_mode=guest`），跑 UI 自动化够用，不适合游戏/视频。
- 编译好的内核在 WSL 内核升级后需要按需重编（一般 Windows 更新不会强制换掉你在 `.wslconfig` 指定的内核）。
- 若你不想折腾 WSL2 内核，另一条稳妥路线是**装一个完整 Linux 虚拟机**（Hyper-V/VMware）在里面跑本项目的 Linux 流程，
  控制台照样在 `http://<VM IP>:8080` 打开。
