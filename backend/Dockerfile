# syntax=docker/dockerfile:1
# Build context: backend/  (docker build backend  |  railway up backend --path-as-root)

ARG PYTHON_IMAGE=python:3.14.9-slim-trixie

FROM ghcr.io/astral-sh/uv:0.13.5 AS uv

# --- builder: resolve the locked runtime dependencies into /app/.venv ----------
FROM ${PYTHON_IMAGE} AS builder
COPY --from=uv /uv /bin/uv
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never
WORKDIR /app
# Railway requires cache mount ids as s/<service id>-<target>; env vars are not allowed in ids.
RUN --mount=type=cache,id=s/c7f73820-8378-4178-9145-2305dc15b6d1-/root/.cache/uv,target=/root/.cache/uv \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    --mount=type=bind,source=.python-version,target=.python-version \
    uv sync --locked --no-dev --no-install-project

# --- runtime: same interpreter, no uv, non-root ------------------------------
FROM ${PYTHON_IMAGE} AS runtime
RUN groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app
ENV PATH="/app/.venv/bin:${PATH}" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8000
WORKDIR /app
# Code stays root-owned and read-only for the app user.
COPY --from=builder /app/.venv /app/.venv
COPY alembic.ini ./
COPY migrations ./migrations
COPY app ./app
USER app
EXPOSE 8000
# Shell form only to expand $PORT (injected by Railway); exec keeps uvicorn as PID 1.
CMD ["sh", "-c", "exec uvicorn app.main:create_app --factory --host 0.0.0.0 --port \"$PORT\" --proxy-headers --forwarded-allow-ips='*'"]
