# syntax=docker/dockerfile:1

# --- Stage 1: build the Vue SPA ------------------------------------------------
FROM node:26-alpine AS frontend
WORKDIR /src
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY frontend/ ./
RUN npm run build

# --- Stage 2: install Python dependencies into a venv -------------------------
FROM python:3.13-alpine AS backend
COPY --from=ghcr.io/astral-sh/uv:0.13.17 /uv /usr/local/bin/uv
WORKDIR /src
COPY pyproject.toml uv.lock ./
# installs exactly the versions in uv.lock, prebuilt wheels only; the app
# itself is not installed as package, it is copied into the runtime image
RUN UV_PROJECT_ENVIRONMENT=/venv UV_PYTHON=/usr/local/bin/python UV_PYTHON_DOWNLOADS=never \
    uv sync --locked --no-install-project --no-build --no-cache

# --- Stage 3: runtime ------------------------------------------------------------
FROM python:3.13-alpine
RUN addgroup -S -g 10001 app && adduser -S -u 10001 -G app -h /app app \
 && mkdir -p /data /etc/dnsmasq.d && chown app:app /data /etc/dnsmasq.d

COPY --from=backend /venv /venv
COPY LICENSE /app/LICENSE
COPY app/ /app/app/
COPY --from=frontend /src/dist/ /app/frontend/dist/

ENV PATH="/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_HOST=0.0.0.0 \
    APP_PORT=5000 \
    DNSMASQ_WEBMIN_CONF_DIR=/etc/dnsmasq.d \
    DNSMASQ_WEBMIN_DB_PATH=/data/db.json

WORKDIR /app
USER app
VOLUME ["/data", "/etc/dnsmasq.d"]
EXPOSE 5000

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${APP_PORT}/api/service" || exit 1

CMD ["python", "-m", "app.main"]
