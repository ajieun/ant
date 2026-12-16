"""
支付宝自动化控制台 —— 后端核心。

职责:
  - 读取/写入 config/config.env
  - 通过 docker CLI 观察/控制 redroid 容器（docker.sock 已挂载）
  - 通过 adb 观察 Android 状态、截图
  - 复用仓库里的 bash 脚本执行「装支付宝 / 装 AutoJs / 跑任务」，并把输出实时流给前端
  - 用 APScheduler 在容器内做定时（替代宿主机 crontab）

设计要点: 不假设一定连着真实 Docker/adb —— PANEL_MOCK=1 时全部返回假数据，
方便在没有容器的机器上预览 UI、跑单元自测。
"""
from __future__ import annotations

import os
import re
import json
import time
import shlex
import shutil
import threading
import subprocess
import uuid
from collections import deque
from datetime import datetime

# ---------------------------------------------------------------- 环境 ------
PROJECT_DIR = os.environ.get("PROJECT_DIR", "/project")
CONFIG_PATH = os.path.join(PROJECT_DIR, "config", "config.env")
LOG_DIR = os.path.join(PROJECT_DIR, "logs")
SCRIPTS_DIR = os.path.join(PROJECT_DIR, "scripts")

REDROID_CONTAINER = os.environ.get("REDROID_CONTAINER", "alipay-redroid")
ADB_TARGET = os.environ.get("ADB_TARGET", "alipay-redroid:5555")
TZ = os.environ.get("TZ", "Asia/Shanghai")
MOCK = os.environ.get("PANEL_MOCK", "0") == "1"
BACKEND = os.environ.get("PANEL_BACKEND", "redroid").strip().lower()

ALIPAY_PACKAGE = "com.eg.android.AlipayGphone"
AUTOJS_PACKAGE = "org.autojs.autojs6"
A11Y_COMPONENT = f"{AUTOJS_PACKAGE}/org.autojs.autojs.core.accessibility.AccessibilityServiceUsher"


def now_str() -> str:
    return datetime.now().strftime("%Y-%m-%d %H:%M:%S")


# ------------------------------------------------------------ 配置读写 ------
_KEY_RE = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$")


def read_config() -> dict:
    data: dict[str, str] = {}
    if not os.path.exists(CONFIG_PATH):
        return data
    with open(CONFIG_PATH, encoding="utf-8") as fh:
        for raw in fh:
            m = _KEY_RE.match(raw.rstrip("\n"))
            if not m:
                continue
            key, val = m.group(1), m.group(2)
            # 去掉包裹的引号
            if len(val) >= 2 and val[0] == val[-1] and val[0] in "\"'":
                val = val[1:-1]
            data[key] = val
    return data


def update_config(updates: dict) -> dict:
    """就地修改 config.env 中已存在的键（保留注释与顺序），未知键追加到末尾。"""
    if not os.path.exists(CONFIG_PATH):
        raise FileNotFoundError(CONFIG_PATH)
    with open(CONFIG_PATH, encoding="utf-8") as fh:
        lines = fh.readlines()

    remaining = dict(updates)
    out: list[str] = []
    for raw in lines:
        m = _KEY_RE.match(raw.rstrip("\n"))
        if m and m.group(1) in remaining:
            key = m.group(1)
            val = str(remaining.pop(key))
            val = val.replace("\\", "\\\\").replace('"', '\\"')
            out.append(f'{key}="{val}"\n')
        else:
            out.append(raw)

    if remaining:
        if out and not out[-1].endswith("\n"):
            out.append("\n")
        for key, val in remaining.items():
            val = str(val).replace("\\", "\\\\").replace('"', '\\"')
            out.append(f'{key}="{val}"\n')

    tmp = CONFIG_PATH + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.writelines(out)
    os.replace(tmp, CONFIG_PATH)
    return read_config()


# --------------------------------------------------------------- 进程 ------
def run(cmd: list[str], timeout: int = 30, env: dict | None = None) -> tuple[int, str]:
    """跑一条命令，返回 (returncode, 合并输出)。超时/异常也返回字符串，不抛。"""
    e = os.environ.copy()
    e.setdefault("TZ", TZ)
    if env:
        e.update(env)
    try:
        p = subprocess.run(
            cmd, capture_output=True, text=True, timeout=timeout, env=e,
        )
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except FileNotFoundError:
        return 127, f"命令不存在: {cmd[0]}"
    except subprocess.TimeoutExpired:
        return 124, f"命令超时({timeout}s): {' '.join(cmd)}"
    except Exception as exc:  # noqa: BLE001
        return 1, f"执行异常: {exc}"


# --------------------------------------------------------------- Docker ----
class Docker:
    def __init__(self, name: str):
        self.name = name

    def _inspect(self) -> dict | None:
        if MOCK:
            return {
                "State": {"Running": True, "Status": "running",
                          "Health": {"Status": "healthy"}, "StartedAt": now_str()},
                "Config": {"Image": "redroid/redroid:12.0.0_64only-latest"},
            }
        rc, out = run(["docker", "inspect", self.name], timeout=15)
        if rc != 0:
            return None
        try:
            arr = json.loads(out)
            return arr[0] if arr else None
        except json.JSONDecodeError:
            return None

    def status(self) -> dict:
        info = self._inspect()
        if not info:
            return {"exists": False, "running": False, "status": "not-found", "health": "", "image": ""}
        state = info.get("State", {}) or {}
        health = (state.get("Health") or {}).get("Status", "")
        return {
            "exists": True,
            "running": bool(state.get("Running")),
            "status": state.get("Status", ""),
            "health": health,
            "image": (info.get("Config") or {}).get("Image", ""),
            "started_at": state.get("StartedAt", ""),
        }

    def act(self, action: str) -> tuple[bool, str]:
        if action not in ("start", "stop", "restart"):
            return False, f"未知容器操作: {action}"
        if MOCK:
            return True, f"[mock] docker {action} {self.name} 完成"
        rc, out = run(["docker", action, self.name], timeout=120)
        return rc == 0, out.strip()

    def logs_tail(self, n: int = 200) -> str:
        if MOCK:
            return "\n".join(
                f"[mock] {now_str()} android boot stage {i}" for i in range(max(0, min(n, 20)))
            )
        rc, out = run(["docker", "logs", "--tail", str(n), self.name], timeout=20)
        return out

    def logs_follow(self):
        """持续产出 redroid 容器日志行（生成器）。"""
        if MOCK:
            i = 0
            while True:
                yield f"[mock] {now_str()} heartbeat #{i}"
                i += 1
                time.sleep(3)
        proc = subprocess.Popen(
            ["docker", "logs", "-f", "--tail", "50", self.name],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, bufsize=1, env={**os.environ, "TZ": TZ},
        )
        try:
            assert proc.stdout is not None
            for line in proc.stdout:
                yield line.rstrip("\n")
        finally:
            proc.terminate()


# ----------------------------------------------------------------- ADB -----
class Adb:
    def __init__(self, target: str):
        self.target = target
        self._connected = False

    def _bin(self) -> str:
        return "adb"

    def connect(self, force: bool = False) -> bool:
        if MOCK:
            self._connected = True
            return True
        if self._connected and not force:
            return True
        run([self._bin(), "connect", self.target], timeout=15)
        self._connected = True
        return True

    def shell(self, cmd: str, timeout: int = 20) -> str:
        if MOCK:
            return self._mock_shell(cmd)
        self.connect()
        rc, out = run([self._bin(), "-s", self.target, "shell", cmd], timeout=timeout)
        return out.replace("\r", "").strip()

    def _mock_shell(self, cmd: str) -> str:
        if "sys.boot_completed" in cmd:
            return "1"
        if "ro.build.version.release" in cmd:
            return "12"
        if "ro.product.model" in cmd:
            return "redroid x86_64"
        if "wm size" in cmd:
            return "Physical size: 1080x1920"
        if "pm list packages" in cmd:
            return (f"package:{ALIPAY_PACKAGE}\npackage:{AUTOJS_PACKAGE}")
        if "enabled_accessibility_services" in cmd:
            return A11Y_COMPONENT
        return ""

    def prop(self, name: str) -> str:
        return self.shell(f"getprop {name}")

    def has_package(self, pkg: str) -> bool:
        return pkg in self.shell("pm list packages")

    def accessibility_on(self) -> bool:
        return "AccessibilityServiceUsher" in self.shell(
            "settings get secure enabled_accessibility_services"
        )

    def screenshot(self) -> bytes | None:
        if MOCK:
            return _placeholder_png()
        self.connect()
        try:
            p = subprocess.run(
                [self._bin(), "-s", self.target, "exec-out", "screencap", "-p"],
                capture_output=True, timeout=30, env={**os.environ, "TZ": TZ},
            )
            if p.returncode == 0 and p.stdout[:8] == b"\x89PNG\r\n\x1a\n":
                return p.stdout
        except Exception:  # noqa: BLE001
            return None
        return None


def _placeholder_png() -> bytes:
    """MOCK 模式下返回一张 1x1 的 PNG，避免前端报错。"""
    import base64
    return base64.b64decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
    )


# --------------------------------------------------------------- 任务(JOB) --
class Job:
    def __init__(self, title: str):
        self.id = uuid.uuid4().hex[:12]
        self.title = title
        self.lines: list[str] = []
        self.status = "running"  # running | done | error
        self.rc: int | None = None
        self.created = now_str()
        self._cv = threading.Condition()

    def emit(self, line: str):
        with self._cv:
            for part in str(line).rstrip("\n").split("\n"):
                self.lines.append(part)
            if len(self.lines) > 5000:  # 防止无限增长
                self.lines = self.lines[-5000:]
            self._cv.notify_all()

    def finish(self, rc: int):
        with self._cv:
            self.status = "done" if rc == 0 else "error"
            self.rc = rc
            self._cv.notify_all()

    def snapshot(self) -> dict:
        with self._cv:
            return {"id": self.id, "title": self.title, "status": self.status,
                    "rc": self.rc, "created": self.created, "lines": list(self.lines[-400:])}

    def stream(self):
        idx = 0
        while True:
            with self._cv:
                while idx >= len(self.lines) and self.status == "running":
                    self._cv.wait(timeout=15)
                batch = self.lines[idx:idx + 200]
                idx += len(batch)
                done = self.status != "running"
                status, rc = self.status, self.rc
            for ln in batch:
                yield f"data: {json.dumps({'line': ln}, ensure_ascii=False)}\n\n"
            if done and idx >= len(self.lines):
                yield f"event: done\ndata: {json.dumps({'status': status, 'rc': rc})}\n\n"
                return
            if not batch:
                yield ": ping\n\n"


class Jobs:
    def __init__(self):
        self._jobs: dict[str, Job] = {}
        self._lock = threading.Lock()

    def start(self, title: str, func) -> Job:
        job = Job(title)
        with self._lock:
            self._jobs[job.id] = job
            # 只保留最近 30 个
            if len(self._jobs) > 30:
                for old in list(self._jobs)[:-30]:
                    self._jobs.pop(old, None)

        def _run():
            try:
                rc = func(job.emit)
            except Exception as exc:  # noqa: BLE001
                job.emit(f"[panel] 执行异常: {exc}")
                rc = 1
            job.finish(int(rc or 0))

        threading.Thread(target=_run, daemon=True).start()
        return job

    def get(self, jid: str) -> Job | None:
        return self._jobs.get(jid)

    def recent(self) -> list[dict]:
        with self._lock:
            return [{"id": j.id, "title": j.title, "status": j.status,
                     "created": j.created} for j in list(self._jobs.values())[-10:][::-1]]


# ----------------------------------------------------------- 脚本执行流 -----
def stream_bash(job_emit, script: str, *args: str) -> int:
    """执行仓库内 bash 脚本，把输出逐行喂给 job。返回退出码。"""
    path = os.path.join(SCRIPTS_DIR, script)
    if MOCK:
        job_emit(f"[mock] 将要执行: bash {path} {' '.join(args)}")
        for i in range(1, 6):
            time.sleep(0.6)
            job_emit(f"[mock] {now_str()} step {i}/5 ...")
        job_emit("[mock] 完成（模拟）")
        return 0
    if not os.path.exists(path):
        job_emit(f"[panel] 找不到脚本: {path}")
        return 2
    env = {
        **os.environ,
        "TZ": TZ,
        "ADB_TARGET_OVERRIDE": ADB_TARGET,
        "TERM": "dumb",
        "PANEL": "1",
    }
    cmd = ["bash", path, *args]
    job_emit(f"$ {' '.join(shlex.quote(c) for c in cmd)}")
    proc = subprocess.Popen(
        cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, bufsize=1, env=env, cwd=PROJECT_DIR,
    )
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            job_emit(line)
        rc = proc.wait(timeout=1800)
    except subprocess.TimeoutExpired:
        proc.kill()
        job_emit("[panel] 脚本超时，已终止")
        rc = 124
    except Exception as exc:  # noqa: BLE001
        proc.kill()
        job_emit(f"[panel] 脚本异常: {exc}")
        rc = 1
    return rc


# --------------------------------------------------------------- 调度器 ----
class Scheduler:
    """容器内 APScheduler。把 config.env 的三条 cron 映射成任务。"""

    def __init__(self, panel: "Panel"):
        self.panel = panel
        self._sched = None
        self._error = ""
        try:
            from apscheduler.schedulers.background import BackgroundScheduler  # noqa: F401
            self._available = True
        except Exception as exc:  # noqa: BLE001
            self._available = False
            self._error = f"APScheduler 未安装: {exc}"

    def _tasks_from_config(self) -> list[tuple[str, str, str]]:
        cfg = read_config()
        return [
            ("morning", "早间收能量", cfg.get("CRON_COLLECT_MORNING", "0 7 * * *")),
            ("evening", "晚间收能量", cfg.get("CRON_COLLECT_EVENING", "0 21 * * *")),
            ("manor", "喂小鸡", cfg.get("CRON_MANOR", "15 8 * * *")),
        ]

    def start(self):
        if not self._available:
            return
        from apscheduler.schedulers.background import BackgroundScheduler
        from apscheduler.triggers.cron import CronTrigger
        self._sched = BackgroundScheduler(timezone=TZ)
        self._sched.start()
        self.reload()

    def reload(self):
        if not self._sched:
            return
        from apscheduler.triggers.cron import CronTrigger
        cfg = read_config()
        enabled = cfg.get("CRON_ENABLED", "true") == "true"
        # 清掉旧的
        for j in self._sched.get_jobs():
            try:
                self._sched.remove_job(j.id)
            except Exception:  # noqa: BLE001
                pass
        if not enabled:
            return
        for tid, name, cron in self._tasks_from_config():
            try:
                trig = CronTrigger.from_crontab(cron, timezone=TZ)
                task = "manor" if tid == "manor" else "forest"
                self._sched.add_job(
                    self.panel.scheduled_run, trig, id=tid,
                    name=name, args=[task], replace_existing=True,
                    misfire_grace_time=600, coalesce=True,
                )
            except Exception as exc:  # noqa: BLE001
                self.panel.log(f"定时任务 {tid} 解析失败: {exc}")

    def info(self) -> dict:
        cfg = read_config()
        enabled = cfg.get("CRON_ENABLED", "true") == "true"
        jobs = []
        if self._sched:
            for j in self._sched.get_jobs():
                nrt = getattr(j, "next_run_time", None)
                jobs.append({
                    "id": j.id, "name": j.name,
                    "next": nrt.strftime("%Y-%m-%d %H:%M:%S") if nrt else None,
                })
        # 即使没跑，也把配置里的 cron 回给前端展示
        configured = [{"id": t, "name": n, "cron": c} for t, n, c in self._tasks_from_config()]
        return {
            "available": self._available, "error": self._error,
            "enabled": enabled, "running_jobs": jobs, "configured": configured,
        }


# --------------------------------------------------------------- 面板 ------
class Panel:
    def __init__(self):
        self.backend = BACKEND
        self.logbuf: deque[str] = deque(maxlen=500)
        self._lock = threading.Lock()
        self.docker = Docker(REDROID_CONTAINER)
        self.adb = Adb(ADB_TARGET)
        self.dev = self.adb
        if self.backend == "emulator":
            try:
                from device import Device
                self.dev = Device()
                # 后台尝试连接常见模拟器端口，不阻塞启动
                threading.Thread(target=lambda: self.dev.resolve(force=True, sweep=True), daemon=True).start()
            except Exception as exc:  # noqa: BLE001
                self.log(f"加载模拟器后端失败: {exc}")
        self.jobs = Jobs()
        self.scheduler = Scheduler(self)
        self.last_runs: list[dict] = []

    # ---- 日志（面板自身） ----
    def log(self, msg: str):
        with self._lock:
            self.logbuf.append(f"[{now_str()}] {msg}")

    # ---- 给 UI 的总状态 ----
    def status(self) -> dict:
        st = {"mock": MOCK, "time": now_str(), "tz": TZ, "backend": self.backend,
              "targets": {"container": REDROID_CONTAINER,
                          "adb": (getattr(self.dev, "target", "") or ADB_TARGET)}}
        if self.backend == "emulator":
            st["container"] = self._emulator_status()
        else:
            st["container"] = self.docker.status()
        dev = self.dev
        android = {"adb": False, "boot_completed": False, "release": "", "model": "", "resolution": ""}
        apps = {"alipay": False, "autojs": False, "accessibility": False}
        if st["container"].get("running"):
            try:
                boot = dev.prop("sys.boot_completed")
                android["adb"] = True
                android["boot_completed"] = boot == "1"
                if android["boot_completed"]:
                    android["release"] = dev.prop("ro.build.version.release")
                    android["model"] = dev.prop("ro.product.model")
                    android["resolution"] = dev.shell("wm size").replace("Physical size:", "").strip()
                    apps["alipay"] = dev.has_package(ALIPAY_PACKAGE)
                    apps["autojs"] = dev.has_package(AUTOJS_PACKAGE)
                    apps["accessibility"] = dev.accessibility_on()
            except Exception as exc:  # noqa: BLE001
                self.log(f"读取 Android 状态失败: {exc}")
        st["android"] = android
        st["apps"] = apps
        st["schedule"] = self.scheduler.info()
        try:
            cfg = read_config()
            st["config"] = {
                k: cfg.get(k, "") for k in (
                    "REDROID_IMAGE", "ADB_PORT", "REDROID_CPUS", "REDROID_MEM_LIMIT",
                    "SCREEN_WIDTH", "SCREEN_HEIGHT", "SCREEN_DPI", "REDROID_GPU_MODE",
                    "ENABLE_ROOT", "ENABLE_SELINUX_PERMISSIVE", "ENGINE_MODE",
                    "AUTOJS_SCRIPT_DIR", "CRON_ENABLED", "CRON_COLLECT_MORNING",
                    "CRON_COLLECT_EVENING", "CRON_MANOR", "SCRIPT_TIMEOUT",
                    "NOTIFY_CHANNEL",
                )
            }
        except Exception:  # noqa: BLE001
            st["config"] = {}
        st["recent_jobs"] = self.jobs.recent()
        st["last_runs"] = self.last_runs[-8:][::-1]
        return st

    def _emulator_status(self) -> dict:
        if MOCK:
            return {"exists": True, "running": True, "status": "online", "health": "",
                    "image": "Windows Android 模拟器", "started_at": "", "reason": ""}
        reason = ""
        try:
            _adb_ok, _devs, reason = self.dev.quick_status()
            ok = self.dev.resolve()
        except Exception as exc:  # noqa: BLE001
            self.log(f"检测模拟器失败: {exc}")
            ok = False
            reason = str(exc)
        return {"exists": ok, "running": ok, "status": "online" if ok else "offline",
                "health": "", "image": "Windows Android 模拟器",
                "started_at": getattr(self.dev, "target", ""),
                "reason": "" if ok else (reason or "未检测到模拟器")}

    # ---- 动作：容器 ----
    def container_act(self, action: str) -> dict:
        if self.backend == "emulator":
            if action == "restart":
                self.dev.reconnect()
                ok, msg = True, "已尝试重连模拟器"
            elif action == "start":
                ok, msg = False, "请在模拟器程序里启动它，然后点刷新"
            elif action == "stop":
                ok, msg = False, "请在模拟器程序里关闭它"
            else:
                ok, msg = False, f"未知操作: {action}"
            self.log(f"模拟器 {action}: {msg}")
            return {"ok": ok, "msg": msg, "container": self._emulator_status()}
        ok, msg = self.docker.act(action)
        self.log(f"容器 {action}: {'成功' if ok else '失败'} {msg}")
        return {"ok": ok, "msg": msg, "container": self.docker.status()}

    # ---- 动作：脚本类（长任务，返回 job） ----
    def start_script_job(self, title: str, script: str, *args: str) -> Job:
        self.log(f"开始任务: {title}")

        def func(emit):
            rc = stream_bash(emit, script, *args)
            self.last_runs.append({"title": title, "time": now_str(),
                                   "rc": rc, "ok": rc == 0})
            return rc

        return self.jobs.start(title, func)

    def _diag_job(self, emit) -> int:
        try:
            for ln in self.dev.diag_lines():
                emit(ln)
        except Exception as exc:  # noqa: BLE001
            emit(f"[x] 诊断失败: {exc}")
            return 1
        return 0

    def start_device_job(self, title: str, fn) -> Job:
        self.log(f"开始任务: {title}")

        def func(emit):
            rc = fn(emit) or 0
            self.last_runs.append({"title": title, "time": now_str(),
                                   "rc": rc, "ok": rc == 0})
            return rc

        return self.jobs.start(title, func)

    def start_action(self, name: str) -> dict:
        if self.backend == "emulator":
            dm = {
                "install_alipay": ("安装支付宝", lambda emit: self.dev.install_alipay(emit)),
                "install_autojs": ("安装 AutoJs6 + 脚本", lambda emit: self.dev.install_autojs(emit)),
                "run_forest": ("收能量", lambda emit: self.dev.run_task("forest", emit)),
                "run_manor": ("喂小鸡", lambda emit: self.dev.run_task("manor", emit)),
                "run_all": ("收能量 + 喂鸡", lambda emit: self.dev.run_task("all", emit)),
                "adb_diag": ("adb 诊断", lambda emit: self._diag_job(emit)),
            }
            if name not in dm:
                return {"ok": False, "msg": f"未知动作: {name}"}
            title, fn = dm[name]
            job = self.start_device_job(title, fn)
            return {"ok": True, "job_id": job.id, "title": title}
        mapping = {
            "install_alipay": ("安装支付宝", "03-install-alipay.sh", ()),
            "install_autojs": ("安装 AutoJs6 + 脚本", "04-install-autojs.sh", ()),
            "run_forest": ("收能量", "run-task.sh", ("forest",)),
            "run_manor": ("喂小鸡", "run-task.sh", ("manor",)),
            "run_all": ("收能量 + 喂鸡", "run-task.sh", ("all",)),
        }
        if name not in mapping:
            return {"ok": False, "msg": f"未知动作: {name}"}
        title, script, args = mapping[name]
        job = self.start_script_job(title, script, *args)
        return {"ok": True, "job_id": job.id, "title": title}

    def scheduled_run(self, task: str):
        title = f"[定时] {'喂小鸡' if task == 'manor' else '收能量'}"
        if self.backend == "emulator":
            self.start_device_job(title, lambda emit: self.dev.run_task(task, emit))
        else:
            self.start_script_job(title, "run-task.sh", task)

    def screenshot(self) -> bytes | None:
        return self.dev.screenshot()
