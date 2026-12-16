# ==============================================================================
#  支付宝自动化 · Web 控制台 镜像
#  - 内置 adb（连 redroid 容器）、jq/unzip/curl（复用仓库里装 App 的脚本）
#  - 内置静态 docker CLI（通过挂载 /var/run/docker.sock 观察/控制 redroid 容器）
# ==============================================================================
FROM python:3.12-slim-bookworm

ARG TARGETARCH=amd64

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    TZ=Asia/Shanghai \
    PROJECT_DIR=/project \
    PANEL_PORT=8080

# ---- 系统依赖：adb / 脚本所需的 jq unzip curl + 时区 ----
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl jq unzip procps tzdata bash; \
    # adb：优先用发行版包，缺失则回退到 Google 官方 platform-tools（amd64）
    if apt-get install -y --no-install-recommends android-tools-adb; then \
        echo "adb from apt OK"; \
    else \
        echo "apt 无 adb，改用 platform-tools"; \
        curl -fsSL https://dl.google.com/android/repository/platform-tools-latest-linux.zip -o /tmp/pt.zip; \
        unzip -q /tmp/pt.zip -d /opt; \
        ln -sf /opt/platform-tools/adb /usr/local/bin/adb; \
        rm -f /tmp/pt.zip; \
    fi; \
    ln -sf /usr/share/zoneinfo/$TZ /etc/localtime; echo "$TZ" > /etc/timezone; \
    rm -rf /var/lib/apt/lists/*

# ---- 静态 docker CLI（只为 inspect/logs/start/stop 用，不要 docker daemon）----
RUN set -eux; \
    case "${TARGETARCH}" in \
        amd64) darch=x86_64 ;; \
        arm64) darch=aarch64 ;; \
        *)     darch=x86_64 ;; \
    esac; \
    curl -fsSL "https://download.docker.com/linux/static/stable/${darch}/docker-27.3.1.tgz" -o /tmp/docker.tgz; \
    tar -xzf /tmp/docker.tgz -C /tmp; \
    install -m0755 /tmp/docker/docker /usr/local/bin/docker; \
    rm -rf /tmp/docker /tmp/docker.tgz; \
    docker --version

# ---- Python 依赖 ----
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# ---- 应用代码 ----
COPY app.py core.py ./
COPY static ./static

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD python -c "import urllib.request;urllib.request.urlopen('http://127.0.0.1:8080/api/health')" || exit 1

CMD ["python", "app.py"]
