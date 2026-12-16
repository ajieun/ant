"""
支付宝自动化控制台 —— Flask 入口。

启动: python app.py   (容器里由 Dockerfile 的 CMD 拉起)
默认监听 0.0.0.0:8080，浏览器访问 http://<宿主机IP>:8080 即可操作。
"""
from __future__ import annotations

import os
import json
from flask import Flask, Response, request, jsonify, send_from_directory, abort

from core import Panel, read_config, update_config, MOCK, TZ

STATIC_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "static")

app = Flask(__name__, static_folder=None)
panel = Panel()
panel.log("控制台启动" + ("（MOCK 模式）" if MOCK else ""))
panel.scheduler.start()


# ------------------------------------------------------------- 静态资源 -----
@app.route("/")
def index():
    return send_from_directory(STATIC_DIR, "index.html")


@app.route("/style.css")
def _css():
    return send_from_directory(STATIC_DIR, "style.css")


@app.route("/app.js")
def _js():
    return send_from_directory(STATIC_DIR, "app.js")


@app.route("/favicon.ico")
def _favicon():
    return Response(status=204)


@app.route("/static/<path:fname>")
def static_files(fname):
    return send_from_directory(STATIC_DIR, fname)


# --------------------------------------------------------------- API -------
@app.get("/api/status")
def api_status():
    return jsonify(panel.status())


@app.get("/api/config")
def api_config_get():
    return jsonify({"config": read_config(), "path": "/project/config/config.env"})


@app.post("/api/config")
def api_config_set():
    body = request.get_json(silent=True) or {}
    updates = body.get("updates") or {}
    if not isinstance(updates, dict):
        return jsonify({"ok": False, "msg": "updates 必须是对象"}), 400
    try:
        new = update_config({k: v for k, v in updates.items()})
    except Exception as exc:  # noqa: BLE001
        return jsonify({"ok": False, "msg": str(exc)}), 500
    panel.log(f"配置已更新: {', '.join(updates.keys())}")
    return jsonify({"ok": True, "config": new})


@app.post("/api/container/<action>")
def api_container(action):
    if action not in ("start", "stop", "restart"):
        abort(400)
    return jsonify(panel.container_act(action))


@app.post("/api/action/<name>")
def api_action(name):
    res = panel.start_action(name)
    return jsonify(res), (200 if res.get("ok") else 400)


@app.get("/api/job/<jid>")
def api_job(jid):
    job = panel.jobs.get(jid)
    if not job:
        abort(404)
    return jsonify(job.snapshot())


@app.get("/api/job/<jid>/stream")
def api_job_stream(jid):
    job = panel.jobs.get(jid)
    if not job:
        abort(404)

    def gen():
        yield f"event: open\ndata: {json.dumps({'id': jid})}\n\n"
        yield from job.stream()

    return Response(gen(), mimetype="text/event-stream",
                    headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


@app.get("/api/logs/tail")
def api_logs_tail():
    n = int(request.args.get("n", 200))
    return jsonify({"log": panel.docker.logs_tail(n)})


@app.get("/api/logs/stream")
def api_logs_stream():
    def gen():
        yield ": connected\n\n"
        try:
            for line in panel.docker.logs_follow():
                yield f"data: {json.dumps({'line': line}, ensure_ascii=False)}\n\n"
        except Exception as exc:  # noqa: BLE001
            yield f"data: {json.dumps({'line': f'[panel] 日志流中断: {exc}'})}\n\n"

    return Response(gen(), mimetype="text/event-stream",
                    headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


@app.get("/api/screenshot")
def api_screenshot():
    png = panel.screenshot()
    if not png:
        return jsonify({"ok": False, "msg": "截屏失败（Android 未就绪？）"}), 503
    return Response(png, mimetype="image/png",
                    headers={"Cache-Control": "no-store"})


@app.post("/api/schedule/reload")
def api_schedule_reload():
    panel.scheduler.reload()
    return jsonify({"ok": True, "schedule": panel.scheduler.info()})


@app.get("/api/health")
def api_health():
    return jsonify({"ok": True, "mock": MOCK, "tz": TZ})


if __name__ == "__main__":
    port = int(os.environ.get("PANEL_PORT", "8080"))
    app.run(host="0.0.0.0", port=port, threaded=True)
