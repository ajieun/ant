"""
device.py —— Windows 安卓模拟器后端（adb 直连）

不依赖 Docker / bash：直接通过 Windows 上的 adb 连接本地模拟器（MuMu / 雷电 /
BlueStacks / Google AVD 等），用 Python 完成「装支付宝 / 装 AutoJs6 / 跑任务 / 截屏」。

和 core.Adb 保持相同的设备接口（prop/shell/has_package/accessibility_on/screenshot），
所以 core.Panel 在 emulator 模式下可以无差别复用。
"""
from __future__ import annotations

import os
import re
import time
import json
import subprocess
import urllib.request

from core import PROJECT_DIR, read_config, MOCK, _placeholder_png

APK_DIR = os.path.join(PROJECT_DIR, "apk")
ALIPAY_PACKAGE = "com.eg.android.AlipayGphone"
AUTOJS_PACKAGE = "org.autojs.autojs6"
A11Y_COMPONENT = f"{AUTOJS_PACKAGE}/org.autojs.autojs.core.accessibility.AccessibilityServiceUsher"
URL_ALIPAY_64 = "https://tfs.alipayobjects.com/L1/71/100/and/alipay_wap_main_64.apk"
URL_ALIPAY_32 = "https://t.alipayobjects.com/L1/71/100/and/alipay_wap_main.apk"

# 常见 Windows 模拟器的 adb 端口（雷电/蓝叠 5555，MuMu12 16384，夜神 62001，MEmu 21503…）
COMMON_ADB_PORTS = [5555, 7555, 16384, 16385, 62001, 62025, 21503, 5556, 5585]


class Device:
    def __init__(self):
        self.cfg = read_config()
        self.bin = os.environ.get("ADB_BIN", "adb")
        self.target = (self.cfg.get("ADB_SERIAL") or os.environ.get("ADB_TARGET") or "").strip()
        self._swept = False

    # ------------------------------------------------------------- adb ----
    def _raw(self, args, timeout=30):
        try:
            p = subprocess.run([self.bin, *args], capture_output=True, timeout=timeout)
            return p.returncode, (p.stdout + p.stderr).decode("utf-8", "replace")
        except FileNotFoundError:
            return 127, "adb not found（未找到 adb，请安装 platform-tools 或设置环境变量 ADB_BIN 指向 adb.exe）"
        except subprocess.TimeoutExpired:
            return 124, "adb 超时"

    def _dev(self, args, timeout=60, binary=False):
        cmd = [self.bin]
        if self.target:
            cmd += ["-s", self.target]
        cmd += args
        try:
            p = subprocess.run(cmd, capture_output=True, timeout=timeout)
            if binary:
                return p.returncode, p.stdout
            return p.returncode, (p.stdout + p.stderr).decode("utf-8", "replace")
        except FileNotFoundError:
            return 127, (b"" if binary else "adb not found")
        except subprocess.TimeoutExpired:
            return 124, (b"" if binary else "adb 超时")

    def _list_devices(self):
        rc, out = self._raw(["devices"])
        ds = []
        for ln in out.splitlines():
            parts = ln.split("\t")
            if len(parts) >= 2 and parts[1].strip() == "device":
                ds.append(parts[0].strip())
        return ds

    def resolve(self, force=False, sweep=False) -> bool:
        """确认/选定一个可用模拟器设备。sweep=True 时会尝试连接常见模拟器端口。"""
        if MOCK:
            self.target = self.target or "emulator-5554"
            return True
        ds = self._list_devices()
        if self.target and self.target in ds:
            return True
        # 明确给了 host:port → 先连它
        if self.target and ":" in self.target and self.target not in ds:
            self._raw(["connect", self.target], timeout=10)
            ds = self._list_devices()
            if self.target in ds:
                return True
        # 已有在线设备 → 优先挑模拟器
        pick = None
        for d in ds:
            if d.startswith("emulator-") or d.startswith("127.0.0.1:"):
                pick = d
                break
        if not pick and ds:
            pick = ds[0]
        if pick:
            self.target = pick
            return True
        # 扫描常见端口（每个 adb connect 一次）
        if sweep and not self._swept:
            self._swept = True
            for port in COMMON_ADB_PORTS:
                self._raw(["connect", f"127.0.0.1:{port}"], timeout=4)
            ds = self._list_devices()
            for d in ds:
                if d.startswith("127.0.0.1:") or d.startswith("emulator-"):
                    self.target = d
                    return True
            if ds:
                self.target = ds[0]
                return True
        return False

    def reconnect(self) -> bool:
        if MOCK:
            return True
        if self.target:
            self._raw(["disconnect", self.target], timeout=10)
        self._swept = False
        return self.resolve(force=True, sweep=True)

    def quick_status(self):
        """快速（不扫端口）返回 (adb_ok, devices, reason)。"""
        if MOCK:
            return True, ["emulator-5554"], ""
        rc, _ = self._raw(["version"], timeout=8)
        if rc == 127:
            return False, [], f"未找到 adb（ADB_BIN={self.bin}）"
        _, out = self._raw(["devices"], timeout=8)
        devs = [ln.split("\t")[0].strip() for ln in out.splitlines() if "\tdevice" in ln]
        if not devs:
            return True, [], "adb 已找到，但没有在线设备。请确认模拟器已开「ADB 调试」，或点「诊断 adb」。"
        return True, devs, ""

    def diag_lines(self):
        lines = []
        rc, out = self._raw(["version"], timeout=10)
        if rc == 127:
            lines.append(f"[x] 找不到 adb（ADB_BIN={self.bin}）。请安装 platform-tools，或用 -AdbPath 指到某个 adb.exe。")
            return lines
        lines.append(f"[i] adb: {self.bin}  ({' '.join(out.split()[:3])})")
        _, out = self._raw(["devices"], timeout=10)
        lines.append("[i] adb devices（当前）:")
        for ln in out.splitlines():
            if ln.strip():
                lines.append("    " + ln)
        if not any("\tdevice" in ln for ln in out.splitlines()):
            lines.append("[!] 没有在线设备，正在尝试常见模拟器端口 ...")
            for port in COMMON_ADB_PORTS:
                addr = f"127.0.0.1:{port}"
                _, o2 = self._raw(["connect", addr], timeout=5)
                o2 = (o2 or "").strip().replace("\n", " ")
                ok = ("connected" in o2.lower()) or ("already" in o2.lower())
                lines.append(f"    {addr}: {'OK 已连接' if ok else o2[:70]}")
            _, out = self._raw(["devices"], timeout=10)
            lines.append("[i] adb devices（重试后）:")
            for ln in out.splitlines():
                if ln.strip():
                    lines.append("    " + ln)
            self._swept = True
            self.resolve(force=True, sweep=False)
        lines.append(f"[i] 当前选中设备: {self.target or '(无)'}")
        return lines

    # -------------------------------------------------- 设备接口（同 Adb）----
    def shell(self, cmd, timeout=30) -> str:
        if MOCK:
            return self._mock_shell(cmd)
        if not self.resolve():
            return ""
        _, out = self._dev(["shell", cmd], timeout=timeout)
        return out.replace("\r", "").strip()

    def prop(self, name) -> str:
        return self.shell(f"getprop {name}")

    def has_package(self, pkg) -> bool:
        return pkg in self.shell("pm list packages")

    def accessibility_on(self) -> bool:
        return "AccessibilityServiceUsher" in self.shell(
            "settings get secure enabled_accessibility_services")

    def screenshot(self):
        if MOCK:
            return _placeholder_png()
        if not self.resolve():
            return None
        rc, out = self._dev(["exec-out", "screencap", "-p"], timeout=30, binary=True)
        if rc == 0 and isinstance(out, bytes) and out[:8] == b"\x89PNG\r\n\x1a\n":
            return out
        return None

    def _mock_shell(self, cmd):
        if "sys.boot_completed" in cmd: return "1"
        if "ro.build.version.release" in cmd: return "12"
        if "ro.product.model" in cmd: return "Windows Android Emulator"
        if "ro.product.cpu.abi" in cmd: return "x86_64"
        if "wm size" in cmd: return "Physical size: 1080x1920"
        if "pm list packages" in cmd: return f"package:{ALIPAY_PACKAGE}\npackage:{AUTOJS_PACKAGE}"
        if "enabled_accessibility_services" in cmd: return A11Y_COMPONENT
        return ""

    def _ensure_device(self, emit) -> bool:
        """确认设备可用；没有就自动诊断（adb 路径 / devices / 常见端口）并再试一次。"""
        if self.resolve():
            return True
        emit("[!] 没检测到模拟器，自动诊断并尝试常见端口 ...")
        try:
            for ln in self.diag_lines():
                emit(ln)
        except Exception as exc:  # noqa: BLE001
            emit(f"[x] 诊断异常: {exc}")
        if self.resolve():
            emit("[✔] 已连上模拟器，继续执行")
            return True
        emit("[x] 仍找不到模拟器。请确认：模拟器已启动 + 设置里打开了「ADB 调试」；把上面输出发我。")
        return False

    # ------------------------------------------------------------ 操作 ----
    def install_alipay(self, emit) -> int:
        emit("[panel] 检查模拟器连接 ...")
        if MOCK:
            for i in range(1, 5):
                time.sleep(0.4); emit(f"[mock] adb install alipay ... {i}/4")
            emit("[✔] 支付宝已安装（mock）")
            return 0
        if not self._ensure_device(emit):
            return 1
        apk = self._find_apk("alipay")
        if apk and os.path.getsize(apk) < 50 * 1024 * 1024:
            emit(f"[!] 本地 {os.path.basename(apk)} 只有 {os.path.getsize(apk)//1024} KB，疑似不完整，忽略并重新下载")
            apk = None
        if not apk:
            apk = os.path.join(APK_DIR, "alipay_64.apk")
            emit(f"[panel] 本地无支付宝 APK，从官方 CDN 下载 ...")
            emit(f"        {URL_ALIPAY_64}")
            if not self._download(URL_ALIPAY_64, apk, emit):
                emit("[x] 下载失败。可手动下载支付宝 APK 放到 apk/ 目录（alipay*.apk）后重试。")
                return 1
        emit(f"[panel] 安装: {os.path.basename(apk)}（约 1-3 分钟）")
        if MOCK:
            for i in range(1, 5):
                time.sleep(0.4); emit(f"[mock] adb install ... {i}/4")
        else:
            _, out = self._dev(["install", "-r", "-d", apk], timeout=900)
            emit(out.strip())
        if not MOCK and not self.has_package(ALIPAY_PACKAGE):
            emit("[x] 安装后未找到支付宝包，失败。")
            return 1
        emit("[✔] 支付宝已安装")
        return 0

    def install_autojs(self, emit) -> int:
        if MOCK:
            time.sleep(0.3); emit("[mock] adb install autojs6 ...")
            time.sleep(0.3); emit("[✔] AutoJs6 + 脚本就绪（mock）")
            return 0
        if not self._ensure_device(emit):
            return 1
        abi = self.shell("getprop ro.product.cpu.abi")
        key = self._aj_arch(abi)
        emit(f"[panel] 设备 ABI = {abi or '?'}  →  选 AutoJs6 「{key}」包")
        apk = self._find_apk("autojs6")
        if not apk:
            emit("[panel] 本地无 AutoJs6，查询 GitHub 最新 release ...")
            apk = self._download_autojs(key, emit)
            if not apk:
                return 1
        emit(f"[panel] 安装: {os.path.basename(apk)}")
        if MOCK:
            time.sleep(0.5); emit("[mock] adb install autojs6 ...")
        else:
            _, out = self._dev(["install", "-r", "-d", apk], timeout=600)
            emit(out.strip())
        if not MOCK and not self.has_package(AUTOJS_PACKAGE):
            emit("[x] AutoJs6 安装失败（未找到包）。")
            return 1
        emit("[✔] AutoJs6 已安装")

        # 无障碍服务
        cur = self.shell("settings get secure enabled_accessibility_services")
        if "AccessibilityServiceUsher" in (cur or ""):
            emit("[i] 无障碍服务已在开启状态")
        else:
            val = f"{cur}:{A11Y_COMPONENT}" if cur and cur.strip() else A11Y_COMPONENT
            self.shell(f'settings put secure enabled_accessibility_services "{val}"')
            self.shell("settings put secure accessibility_enabled 1")
            emit("[✔] 已开启无障碍服务")
        # 其它权限（失败不致命）
        self.shell(f"appops set {AUTOJS_PACKAGE} SYSTEM_ALERT_WINDOW allow")
        self.shell(f"dumpsys deviceidle whitelist +{AUTOJS_PACKAGE}")
        self.shell("locksettings set-disabled true")
        self.shell("svc power stayon true")
        self.shell("settings put system screen_off_timeout 2147483647")

        # 推送脚本
        script_dir = self.cfg.get("AUTOJS_SCRIPT_DIR", "/sdcard/脚本")
        self.shell(f'mkdir -p "{script_dir}"')
        for f in ("ant-forest.js", "ant-manor.js"):
            src = os.path.join(PROJECT_DIR, "config", "autojs", f)
            if not os.path.exists(src):
                emit(f"[!] 缺少脚本 {f}")
                continue
            if MOCK:
                emit(f"[mock] push {f}")
            else:
                rc, out = self._dev(["push", src, f"{script_dir}/{f}"])
                emit(f"[i] push {f}: {'ok' if rc == 0 else out.strip()}")
        emit("[✔] AutoJs6 + 脚本就绪")
        return 0

    def run_task(self, task, emit) -> int:
        if not MOCK and not self._ensure_device(emit):
            return 1
        if not MOCK:
            boot = self.prop("sys.boot_completed")
            if boot != "1":
                emit(f"[x] Android 尚未启动完成 (sys.boot_completed='{boot}')")
                return 1
        self.shell("input keyevent KEYCODE_WAKEUP")
        self.shell("wm dismiss-keyguard")
        script_dir = self.cfg.get("AUTOJS_SCRIPT_DIR", "/sdcard/脚本")

        def start(name):
            path = f"{script_dir}/{name}"
            emit(f"[panel] am start RunIntentActivity --es path {path}")
            if MOCK:
                time.sleep(0.4); emit("[mock] intent 已发送"); return 0
            _, out = self._dev([
                "shell", "am", "start",
                "-n", f"{AUTOJS_PACKAGE}/org.autojs.autojs.external.open.RunIntentActivity",
                "-a", "android.intent.action.VIEW", "--es", "path", path,
            ])
            out = (out or "").strip()
            emit(out)
            if re.search(r"Error|Exception|not found|does not exist", out, re.I):
                return 1
            return 0

        rc = 0
        if task in ("forest", "all"):
            rc |= start("ant-forest.js")
        if task in ("manor", "all"):
            if task == "all":
                time.sleep(3)
            rc |= start("ant-manor.js")
        emit("[✔] 任务已提交" if rc == 0 else "[x] 任务提交有失败")
        return rc

    # ---------------------------------------------------------- 工具 ----
    def _find_apk(self, prefix):
        try:
            cands = [os.path.join(APK_DIR, f) for f in os.listdir(APK_DIR)
                     if f.lower().startswith(prefix) and f.lower().endswith(".apk")]
            cands.sort(key=lambda p: os.path.getmtime(p), reverse=True)
            return cands[0] if cands else None
        except Exception:  # noqa: BLE001
            return None

    def _download(self, url, dest, emit) -> bool:
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
            with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as fh:
                total = int(r.headers.get("Content-Length", 0) or 0)
                got = 0
                while True:
                    chunk = r.read(262144)
                    if not chunk:
                        break
                    fh.write(chunk)
                    got += len(chunk)
                    if total:
                        emit(f"[panel] 下载 {got // 1048576}/{total // 1048576} MB")
            emit(f"[✔] 下载完成: {os.path.basename(dest)}")
            return True
        except Exception as exc:  # noqa: BLE001
            emit(f"[x] 下载失败: {exc}")
            return False

    def _download_autojs(self, key, emit):
        try:
            req = urllib.request.Request(
                "https://api.github.com/repos/SuperMonster003/AutoJs6/releases/latest",
                headers={"User-Agent": "panel"})
            data = json.loads(urllib.request.urlopen(req, timeout=30).read())
            tag = data.get("tag_name", "")
            url = None
            for a in data.get("assets", []):
                n = a.get("name", "").lower()
                if n.endswith(".apk") and key.lower() in n:
                    url = a.get("browser_download_url"); break
            if not url:
                for a in data.get("assets", []):
                    if a.get("name", "").lower().endswith(".apk"):
                        url = a.get("browser_download_url"); break
            if not url:
                emit("[x] release 中没有 APK 资源"); return None
            emit(f"[panel] AutoJs6 {tag} → {os.path.basename(url)}")
            dest = os.path.join(APK_DIR, f"autojs6-{key}.apk")
            return dest if self._download(url, dest, emit) else None
        except Exception as exc:  # noqa: BLE001
            emit(f"[x] 获取 AutoJs6 release 失败: {exc}（可手动放 apk/autojs6*.apk）")
            return None

    def _aj_arch(self, abi) -> str:
        abi = (abi or "").lower()
        if "arm64" in abi: return "arm64-v8a"
        if "armeabi" in abi: return "armeabi-v7a"
        if "x86_64" in abi: return "x86_64"
        if "x86" in abi: return "x86"
        return "universal"
