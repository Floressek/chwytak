# syntax=docker/dockerfile:1
# Build context: repository root (docker build -f admin/Dockerfile .).
FROM ghcr.io/astral-sh/uv:0.13.5 AS uv
FROM python:3.14.9-slim-trixie AS builder
COPY --from=uv /uv /bin/uv
ENV UV_LINK_MODE=copy UV_PYTHON_DOWNLOADS=never
WORKDIR /app
COPY admin/pyproject.toml admin/uv.lock admin/.python-version ./
# Railway requires cache mount ids as s/<service id>-<target>; env vars are not allowed in ids.
RUN --mount=type=cache,id=s/b5e1765f-da15-47cb-8206-62ddc7f2ba60-/root/.cache/uv,target=/root/.cache/uv \
    uv sync --locked --no-dev --no-install-project

FROM python:3.14.9-slim-trixie AS runtime
RUN groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app
ENV PATH="/app/.venv/bin:${PATH}" PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 \
    ADMIN_BIND_ADDRESS=0.0.0.0 PORT=8501 ADMIN_CATALOG_DIR=/app/data/hangboards
WORKDIR /app
COPY --from=builder /app/.venv /app/.venv
COPY admin/panel ./panel
COPY admin/.streamlit/config.toml ./.streamlit/config.toml
COPY backend/data/hangboards/catalog.draft.json backend/data/hangboards/beastmaker-1000.png backend/data/hangboards/beastmaker-2000.png ./data/hangboards/
USER app
EXPOSE 8501
CMD ["python", "-m", "panel.launch"]
