/* ==========================================================================
   蚂蚁能量 · Web 控制台 前端逻辑
   ========================================================================== */
"use strict";

// file:// 直接打开时（截图/预览用）进入演示模式，无需后端
const DEMO = location.protocol === "file:";
let FIRST = true;

const PAGE_TITLES = {
  overview: "概览", deploy: "部署安装", tasks: "手动任务",
  schedule: "定时计划", config: "配置", logs: "容器日志",
};

// ------------------------------------------------------------- DEMO 数据 ---
function demoStatus() {
  return {
    mock: false, time: "", tz: "Asia/Shanghai",
    targets: { container: "alipay-redroid", adb: "alipay-redroid:5555" },
    container: { exists: true, running: true, status: "running", health: "healthy",
      image: "redroid/redroid:12.0.0_64only-latest", started_at: "" },
    android: { adb: true, boot_completed: true, release: "12", model: "redroid x86_64", resolution: "1080x1920" },
    apps: { alipay: true, autojs: true, accessibility: true },
    schedule: {
      available: true, enabled: true,
      running_jobs: [
        { id: "morning", name: "早间收能量", next: "2026-12-17 07:00:00" },
        { id: "evening", name: "晚间收能量", next: "2026-12-16 21:00:00" },
        { id: "manor", name: "喂小鸡", next: "2026-12-17 08:15:00" },
      ],
      configured: [
        { id: "morning", name: "早间收能量", cron: "0 7 * * *" },
        { id: "evening", name: "晚间收能量", cron: "0 21 * * *" },
        { id: "manor", name: "喂小鸡", cron: "15 8 * * *" },
      ],
    },
    config: {
      REDROID_IMAGE: "redroid/redroid:12.0.0_64only-latest", ADB_PORT: "5555",
      REDROID_CPUS: "2", REDROID_MEM_LIMIT: "8g",
      SCREEN_WIDTH: "1080", SCREEN_HEIGHT: "1920", SCREEN_DPI: "480", REDROID_GPU_MODE: "guest",
      ENABLE_ROOT: "true", ENABLE_SELINUX_PERMISSIVE: "true", ENGINE_MODE: "autojs",
      AUTOJS_SCRIPT_DIR: "/sdcard/脚本", CRON_ENABLED: "true",
      CRON_COLLECT_MORNING: "0 7 * * *", CRON_COLLECT_EVENING: "0 21 * * *", CRON_MANOR: "15 8 * * *",
      SCRIPT_TIMEOUT: "1800", NOTIFY_CHANNEL: "none",
    },
    recent_jobs: [],
    last_runs: [
      { title: "收能量", time: "2026-12-16 07:00:03", rc: 0, ok: true },
      { title: "喂小鸡", time: "2026-12-16 08:15:02", rc: 0, ok: true },
    ],
  };
}

function demoScreenshot() {
  const svg = `<svg xmlns='http://www.w3.org/2000/svg' width='360' height='640' viewBox='0 0 360 640'>
    <defs><linearGradient id='g' x1='0' y1='0' x2='0' y2='1'>
      <stop offset='0' stop-color='#c8f3d6'/><stop offset='1' stop-color='#eafbf0'/></linearGradient></defs>
    <rect width='360' height='640' fill='url(#g)'/>
    <rect x='0' y='0' width='360' height='88' fill='#12b76a'/>
    <text x='20' y='40' font-family='sans-serif' font-size='17' fill='#fff' font-weight='700'>蚂蚁森林</text>
    <text x='20' y='66' font-family='sans-serif' font-size='12' fill='#d4f7e3'>能量球 · 自动收取演示</text>
    <g font-family='sans-serif'>
      <circle cx='90' cy='210' r='46' fill='#ffe08a'/><text x='90' y='218' text-anchor='middle' font-size='30'>🌿</text>
      <circle cx='250' cy='300' r='40' fill='#b9ecff'/><text x='250' y='308' text-anchor='middle' font-size='26'>💧</text>
      <circle cx='120' cy='400' r='34' fill='#ffd1e0'/><text x='120' y='407' text-anchor='middle' font-size='22'>🍃</text>
    </g>
    <rect x='20' y='540' width='320' height='60' rx='30' fill='#12b76a'/>
    <text x='180' y='576' text-anchor='middle' font-family='sans-serif' font-size='17' fill='#fff' font-weight='700'>一键收取能量</text>
  </svg>`;
  return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
}

// --------------------------------------------------------------- 工具 ------
const $ = (sel, root = document) => root.querySelector(sel);
const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

function toast(msg, kind = "") {
  const el = document.createElement("div");
  el.className = "toast " + kind;
  el.textContent = msg;
  $("#toasts").appendChild(el);
  setTimeout(() => el.remove(), 4200);
}

async function api(path, opts) {
  const res = await fetch(path, opts);
  const ct = res.headers.get("content-type") || "";
  if (ct.includes("application/json")) return res.json();
  return res;
}
function postJSON(path, body) {
  return api(path, {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body || {}),
  });
}

// --------------------------------------------------------------- 状态 ------
async function refreshStatus() {
  let st;
  if (DEMO) st = demoStatus();
  else {
    try { st = await api("/api/status"); }
    catch (e) { setConn(false, "无法连接后端"); return; }
  }
  setConn(true, DEMO ? "演示模式" : "已连接");
  render(st, FIRST);
  FIRST = false;
}

function setConn(ok, text) {
  const b = $("#connBadge");
  b.classList.toggle("ok", ok);
  b.classList.toggle("bad", !ok);
  $("#connText").textContent = text;
}

const CARD_DEFS = [
  ["容器", s => ({ cls: s.container.running ? "good" : "bad",
    value: s.container.running ? "运行中" : (s.container.exists ? "已停止" : "未找到"),
    sub: s.container.image })],
  ["Android 启动", s => ({ cls: s.android.boot_completed ? "good" : "warn",
    value: s.android.boot_completed ? "已就绪" : (s.container.running ? "启动中…" : "未运行"),
    sub: s.android.boot_completed ? `Android ${s.android.release} · ${s.android.resolution}` : "等待 sys.boot_completed=1" })],
  ["支付宝", s => ({ cls: s.apps.alipay ? "good" : "warn",
    value: s.apps.alipay ? "已安装" : "未安装", sub: "com.eg.android.AlipayGphone" })],
  ["AutoJs6", s => ({ cls: s.apps.autojs ? "good" : "warn",
    value: s.apps.autojs ? "已安装" : "未安装", sub: "org.autojs.autojs6" })],
  ["无障碍服务", s => ({ cls: s.apps.accessibility ? "good" : "warn",
    value: s.apps.accessibility ? "已开启" : "未开启", sub: "AccessibilityServiceUsher" })],
  ["定时计划", s => ({ cls: s.schedule.enabled ? "good" : "warn",
    value: s.schedule.enabled ? "已启用" : "已停用",
    sub: `${(s.schedule.running_jobs || []).length} 个任务` })],
];

function render(st, full) {
  window.__st = st;
  const isEmu = st.backend === "emulator";
  // 顶部 pill
  const pc = $("#pillContainer");
  pc.className = "pill " + (st.container.running ? "ok" : st.container.exists ? "warn" : "bad");
  pc.textContent = (isEmu ? "模拟器: " : "容器: ") + (st.container.running ? "运行中" : st.container.exists ? "已停止" : "未找到");
  const pa = $("#pillAndroid");
  pa.className = "pill " + (st.android.boot_completed ? "ok" : "warn");
  pa.textContent = "Android: " + (st.android.boot_completed ? "就绪" : "启动中");
  if (st.targets) $("#targetInfo").textContent = `容器 ${st.targets.container} · adb ${st.targets.adb}`;

  // 状态卡
  $("#statusCards").innerHTML = CARD_DEFS.map(([label, fn], idx) => {
    const c = fn(st);
    const lab = (idx === 0 && isEmu) ? "模拟器" : label;
    let sub = c.sub || "";
    if (idx === 0 && isEmu && !st.container.running && st.container.reason) sub = st.container.reason;
    return `<div class="card ${c.cls}"><div class="label">${lab}</div>
      <div class="value ${c.value.length > 6 ? 'small' : ''}">${c.value}</div>
      <div class="sub">${sub}</div></div>`;
  }).join("");

  // 模拟器模式下，容器相关按钮改叫“模拟器”
  if (isEmu) {
    const relabel = { "container:restart": "↻ 重连模拟器", "container:stop": "■ 关闭模拟器", "container:start": "▲ 启动模拟器(手动)" };
    $$("[data-act]").forEach(b => { if (relabel[b.dataset.act]) b.textContent = relabel[b.dataset.act]; });
  }

  renderStepper(st);
  renderRecent(st);

  if (full) {
    renderConfigForm(st.config || {});
    renderSchedule(st);
  }
  // 每次都更新定时「下次运行」
  (st.schedule.running_jobs || []).forEach(j => {
    const el = document.getElementById("next_" + j.id);
    if (el) el.textContent = j.next || "—";
  });
  const hint = $("#recentHint");
  if (hint) hint.textContent = st.mock ? "（后端 MOCK 模式）" : "";
}

function renderStepper(st) {
  const set = (k, cls, txt) => {
    const el = document.querySelector(`[data-ss="${k}"]`);
    if (el) { el.className = "step-status " + cls; el.textContent = txt; }
  };
  set("container", st.container.running ? "ok" : "bad", st.container.running ? "运行中" : "未运行");
  set("boot", st.android.boot_completed ? "ok" : "", st.android.boot_completed ? "已就绪" : "启动中");
  set("alipay", st.apps.alipay ? "ok" : "", st.apps.alipay ? "已安装" : "未安装");
  set("autojs", st.apps.autojs ? "ok" : "", st.apps.autojs ? "已安装" : "未安装");
  const ranForest = (st.last_runs || []).some(r => r.title.includes("收能量") && r.ok);
  set("tryrun", ranForest ? "ok" : "", ranForest ? "已试跑" : "待执行");
}

function renderRecent(st) {
  const runs = st.last_runs || [];
  const box = $("#recentRuns");
  if (!runs.length) { box.innerHTML = '<div class="muted" style="padding:14px 0">暂无记录</div>'; return; }
  box.innerHTML = runs.map(r =>
    `<div class="list-row"><span>${r.title} <span class="ln">${r.time || ""}</span></span>
     <span class="step-status ${r.ok ? 'ok' : 'bad'}">${r.ok ? '成功' : '失败 rc=' + (r.rc ?? "?")}</span></div>`
  ).join("");
}

// ------------------------------------------------------------- 配置表单 ----
const CONFIG_SCHEMA = [
  ["group", "容器与网络"],
  ["REDROID_IMAGE", "Redroid 镜像", "text", "改镜像需重启容器"],
  ["ADB_PORT", "ADB 端口", "number", "仅绑定 127.0.0.1"],
  ["group", "资源"],
  ["REDROID_CPUS", "CPU 核数", "text", ""],
  ["REDROID_MEM_LIMIT", "内存上限", "text", "例如 8g"],
  ["group", "屏幕"],
  ["SCREEN_WIDTH", "宽", "number", ""],
  ["SCREEN_HEIGHT", "高", "number", ""],
  ["SCREEN_DPI", "DPI", "number", ""],
  ["REDROID_GPU_MODE", "GPU 模式", "select:guest|host", "无 GPU 服务器用 guest"],
  ["group", "自动化"],
  ["ENGINE_MODE", "引擎", "select:autojs|sesame", "autojs 无需 root"],
  ["ENABLE_ROOT", "启用 Root", "select:true|false", "装 Magisk/LSPosed 需要"],
  ["ENABLE_SELINUX_PERMISSIVE", "SELinux Permissive", "select:true|false", ""],
  ["AUTOJS_SCRIPT_DIR", "设备脚本目录", "text", ""],
  ["group", "通知"],
  ["NOTIFY_CHANNEL", "通知方式", "select:none|bark|webhook|telegram", ""],
];

function renderConfigForm(cfg) {
  const form = $("#configForm");
  form.innerHTML = CONFIG_SCHEMA.map(([key, label, type, hint]) => {
    if (key === "group") return `<div class="group-title">${label}</div>`;
    const val = cfg[key] ?? "";
    let input;
    if (type.startsWith("select:")) {
      const opts = type.slice(7).split("|");
      input = `<select data-cfg="${key}">${opts.map(o =>
        `<option value="${o}" ${o === val ? "selected" : ""}>${o}</option>`).join("")}</select>`;
    } else {
      input = `<input data-cfg="${key}" type="${type}" value="${String(val).replace(/"/g, "&quot;")}">`;
    }
    return `<div class="field"><label><b>${key}</b> · ${label}</label>${input}
      ${hint ? `<span class="hint">${hint}</span>` : ""}</div>`;
  }).join("");
}

async function saveConfig() {
  const updates = {};
  $$("[data-cfg]").forEach(el => { updates[el.dataset.cfg] = el.value; });
  try {
    const r = DEMO ? { ok: true } : await postJSON("/api/config", { updates });
    if (r.ok) { toast("配置已保存", "ok"); $("#cfgHint").textContent = "已保存 ✓"; refreshStatus(); }
    else toast("保存失败", "bad");
  } catch (e) { toast("保存失败: " + e, "bad"); }
}

// --------------------------------------------------------------- 定时 ------
function renderSchedule(st) {
  const s = st.schedule || {};
  $("#cronEnabled").checked = !!s.enabled;
  const keyOf = { morning: "CRON_COLLECT_MORNING", evening: "CRON_COLLECT_EVENING", manor: "CRON_MANOR" };
  const nextOf = {}; (s.running_jobs || []).forEach(j => nextOf[j.id] = j.next);
  $("#schedRows").innerHTML = (s.configured || []).map(c => `
    <div class="sched-row">
      <div class="nm">${c.name}<small>${c.id}</small></div>
      <input type="text" id="cron_${c.id}" value="${c.cron}" placeholder="分 时 日 月 周">
      <div class="nx">下次: <span id="next_${c.id}">${nextOf[c.id] || "—"}</span></div>
      <div class="right"><span class="muted" style="font-family:var(--mono);font-size:11px">${keyOf[c.id] || ""}</span></div>
    </div>`).join("");
  $("#schedNextHint").textContent = s.available ? "" : (s.error || "调度器不可用");
}

async function saveSchedule() {
  const updates = { CRON_ENABLED: $("#cronEnabled").checked ? "true" : "false" };
  const map = { morning: "CRON_COLLECT_MORNING", evening: "CRON_COLLECT_EVENING", manor: "CRON_MANOR" };
  Object.entries(map).forEach(([id, k]) => {
    const el = document.getElementById("cron_" + id);
    if (el) updates[k] = el.value.trim();
  });
  try {
    if (!DEMO) {
      await postJSON("/api/config", { updates });
      await postJSON("/api/schedule/reload");
    }
    toast("定时计划已保存并应用", "ok"); refreshStatus();
  } catch (e) { toast("保存失败: " + e, "bad"); }
}

// ------------------------------------------------------------- 动作/任务 ----
async function doContainer(action) {
  try {
    const r = DEMO ? { ok: true, msg: "mock " + action } : await api("/api/container/" + action, { method: "POST" });
    toast(`容器 ${action}: ${r.ok ? "成功" : "失败"}`, r.ok ? "ok" : "bad");
    setTimeout(refreshStatus, 1200);
  } catch (e) { toast("操作失败: " + e, "bad"); }
}

function openDrawer(title) {
  $("#drawer").classList.add("open");
  $("#drawerTitle").textContent = title || "运行输出";
  $("#drawerStatus").textContent = "运行中…";
  $("#drawerLog").innerHTML = "";
}
function closeDrawer() { $("#drawer").classList.remove("open"); }

function logLine(pre, line) {
  const s = document.createElement("span");
  if (/\[ERROR\]|✘|失败|Exception|error|not found/i.test(line)) s.className = "err";
  else if (/✔|成功|完成|OK|已启动|已安装|installed/i.test(line)) s.className = "ok";
  s.textContent = line + "\n";
  pre.appendChild(s);
  pre.scrollTop = pre.scrollHeight;
}

async function runAction(name) {
  const titles = { run_forest: "收能量", run_manor: "喂小鸡", run_all: "全部任务",
    install_alipay: "安装支付宝", install_autojs: "安装 AutoJs6 + 脚本", adb_diag: "adb 诊断" };
  openDrawer(titles[name] || name);
  if (DEMO) return demoStream(name);
  try {
    const r = await postJSON("/api/action/" + name);
    if (!r.ok) { toast(r.msg || "启动失败", "bad"); return; }
    streamJob(r.job_id);
  } catch (e) { toast("启动失败: " + e, "bad"); }
}

function streamJob(jobId) {
  const pre = $("#drawerLog");
  const es = new EventSource(`/api/job/${jobId}/stream`);
  es.onmessage = ev => { try { logLine(pre, JSON.parse(ev.data).line); } catch (e) {} };
  es.addEventListener("done", ev => {
    try {
      const d = JSON.parse(ev.data);
      $("#drawerStatus").textContent = d.status === "done" ? "已完成 ✓" : `失败 (rc=${d.rc})`;
      $("#drawerStatus").style.color = d.status === "done" ? "var(--green)" : "var(--red)";
    } catch (e) {}
    es.close(); setTimeout(refreshStatus, 800);
  });
  es.onerror = () => { es.close(); };
}

function demoStream(name) {
  const pre = $("#drawerLog");
  const lines = [
    `[mock] 开始执行 ${name} ...`,
    `[mock] adb connect alipay-redroid:5555`,
    `[mock] connected`,
    `[mock] 唤醒屏幕 / 解锁 ...`,
    `[mock] am start RunIntentActivity --es path /sdcard/脚本/ant-forest.js`,
    `[mock] 已发送执行 Intent：/sdcard/脚本/ant-forest.js`,
    `[mock] 等待设备执行 ...`,
    `[mock] 完成（模拟），已记录到运行日志`,
  ];
  let i = 0;
  const t = setInterval(() => {
    if (i >= lines.length) {
      clearInterval(t);
      $("#drawerStatus").textContent = "已完成 ✓";
      $("#drawerStatus").style.color = "var(--green)";
      return;
    }
    logLine(pre, lines[i++]);
  }, 500);
}

// --------------------------------------------------------------- 截图 ------
async function doScreenshot(openModal = true) {
  let src;
  if (DEMO) src = demoScreenshot();
  else {
    try { src = "/api/screenshot?t=" + Date.now(); }
    catch (e) { toast("截屏失败", "bad"); return; }
  }
  const frame = $("#shotFrame");
  frame.innerHTML = `<img src="${src}" alt="截图">`;
  $("#shotTime").textContent = "更新于 " + new Date().toLocaleTimeString();
  if (openModal) {
    $("#shotModalImg").src = src;
    $("#shotModal").classList.add("open");
  }
  if (!DEMO) {
    // 真实模式下检测失败
    const img = frame.querySelector("img");
    img.onerror = () => { frame.innerHTML = '<span class="muted">截屏失败：Android 可能未就绪</span>'; };
  }
}

// --------------------------------------------------------------- 日志 ------
let logES = null;
async function tailLogs() {
  if (DEMO) {
    $("#containerLog").textContent = Array.from({ length: 12 },
      (_, i) => `[mock] 12-16 10:0${i} system_server: boot stage ${i}`).join("\n");
    return;
  }
  try {
    const r = await api("/api/logs/tail?n=200");
    $("#containerLog").textContent = r.log || "(空)";
    $("#containerLog").scrollTop = $("#containerLog").scrollHeight;
  } catch (e) { toast("读取日志失败", "bad"); }
}
function toggleFollow(on) {
  if (logES) { logES.close(); logES = null; }
  if (!on) return;
  if (DEMO) return;
  const pre = $("#containerLog");
  logES = new EventSource("/api/logs/stream");
  logES.onmessage = ev => { try { logLine(pre, JSON.parse(ev.data).line); } catch (e) {} };
}

// --------------------------------------------------------------- 导航 ------
function bindNav() {
  $$(".nav-item").forEach(btn => {
    btn.addEventListener("click", () => {
      $$(".nav-item").forEach(b => b.classList.remove("active"));
      btn.classList.add("active");
      const v = btn.dataset.view;
      $$(".view").forEach(s => s.classList.remove("active"));
      $("#view-" + v).classList.add("active");
      $("#pageTitle").textContent = PAGE_TITLES[v] || v;
      if (v === "logs") tailLogs();
    });
  });
}

function bindButtons() {
  $("#btnRefresh").addEventListener("click", refreshStatus);
  $("#drawerClose").addEventListener("click", closeDrawer);
  $("#btnSaveConfig").addEventListener("click", saveConfig);
  $("#btnSaveSched").addEventListener("click", saveSchedule);
  $("#btnTailLogs").addEventListener("click", tailLogs);
  $("#followLogs").addEventListener("change", e => toggleFollow(e.target.checked));
  $("#shotModalClose").addEventListener("click", () => $("#shotModal").classList.remove("open"));
  $("#shotRefresh").addEventListener("click", () => doScreenshot(true));
  $("#shotModal").addEventListener("click", e => { if (e.target.id === "shotModal") $("#shotModal").classList.remove("open"); });

  // 事件委托：data-act
  document.body.addEventListener("click", e => {
    const btn = e.target.closest("[data-act]");
    if (!btn) return;
    const [kind, val] = btn.dataset.act.split(":");
    if (kind === "container") doContainer(val);
    else if (kind === "action") runAction(val);
    else if (btn.dataset.act === "shot") doScreenshot(true);
  });
}

document.addEventListener("DOMContentLoaded", () => {
  bindNav();
  bindButtons();
  refreshStatus();
  if (DEMO) {
    setConn(true, "演示模式");
    // 演示模式下把截图区放一张默认屏幕，好看
    const f = $("#shotFrame");
    if (f) f.innerHTML = `<img src="${demoScreenshot()}" alt="演示屏幕">`;
  } else {
    setInterval(refreshStatus, 5000);
  }
});
