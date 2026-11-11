# Hangboard Trainer

Training app for hangboard (fingerboard) workouts: pick a board, see the highlighted hold for each
hand, follow the hang/rest timer, watch exercise videos and train together in a live shared session.

This monorepo holds the Python backend (FastAPI + PostgreSQL) and a placeholder for the Flutter
Android app. Architecture and decisions: [docs/architecture-decisions.md](docs/architecture-decisions.md).
Rules for coding agents and contributors: [AGENTS.md](AGENTS.md).

| Path | Contents |
| --- | --- |
| `backend/` | FastAPI API, async SQLAlchemy 2, Alembic migrations, tests, Dockerfile |
| `mobile/` | Placeholder for the Flutter project |
| `docs/` | Documentation; `docs/diagrams/` holds `.dot` and `.mmd` sources |
| `scripts/` | Helper scripts |
| `.github/workflows/` | `ci.yml` (lint, tests, Sonar, build), `deploy.yml` (Railway) |

## Tech stack

Python 3.14, uv, FastAPI, SQLAlchemy 2 (asyncpg), Alembic, pydantic-settings, httpx,
PostgreSQL 18, Docker, GitHub Actions, SonarQube Cloud, Railway.

## Local setup

Requirements: [uv](https://docs.astral.sh/uv/) **0.13.5 or newer** and Docker with Compose.
uv downloads Python 3.14 if it is missing.

1. `cp .env.example .env`. The default `DATABASE_URL` points at the Postgres from `docker-compose.yml`.
2. `docker compose up -d db`. This starts PostgreSQL 18 on `localhost:5432`. If that port is taken,
   set `POSTGRES_PORT` in `.env` and use the same port in `DATABASE_URL`.
3. `cd backend && uv sync`. This installs the locked dependencies from `uv.lock`, dev tools included.
4. `uv run alembic upgrade head`. This applies the migrations.
5. `uv run uvicorn app.main:create_app --factory --reload`. The API runs at <http://localhost:8000>,
   Swagger at <http://localhost:8000/docs> and the healthcheck at <http://localhost:8000/health>.

Install the pre-commit hooks once, from the repository root:
`uv run --directory backend pre-commit install`. They run ruff, mypy and basic file checks.

### Make shortcuts

A root `Makefile` wraps the steps above. Run `make` to list all targets. The most common ones:

```bash
make install   # step 3
make dev       # steps 2, 4 and 5: start Postgres, migrate, run the API with reload
make lint      # ruff + mypy
make test      # unit tests with the CI coverage gates
make check     # lint + test, run before opening a PR
```

Targets that start containers or run migrations need Docker and a `.env` file. On Windows, GNU Make
is available from Chocolatey or Scoop (`choco install make`).

## Tests and quality checks

Run these from `backend/`:

```bash
uv run ruff check . && uv run ruff format --check .                # lint + format
uv run mypy                                                       # mypy --strict on app/
uv run pytest tests/unit --cov=app --cov-branch --cov-fail-under=90
uv run coverage report --include='app/domain/*' --fail-under=90    # domain: 90% branches
uv run pytest tests/integration                                   # needs Postgres + DATABASE_URL
```

Unit tests use no database and no network. The integration test checks `/health` against a real
PostgreSQL and skips itself when `DATABASE_URL` is not set.

## Pipeline

**CI** (`.github/workflows/ci.yml`) runs on every pull request and on every push to `dev` or `main`:

| Job | What it does | Blocks merge |
| --- | --- | --- |
| `backend-lint` | `ruff check`, `ruff format --check`, `mypy` | yes |
| `backend-unit` | pytest + coverage (90% overall and in domain); uploads `coverage.xml` | yes |
| `backend-integration` | pytest against a Postgres service container | no (`continue-on-error`) |
| `sonar` | SonarQube Cloud scan with `coverage.xml` and the Quality Gate | yes |
| `build` | `docker build` of the backend image, without pushing it | yes |
| `mobile` | Commented out; enabled once the Flutter project exists | – |

**CD** (`.github/workflows/deploy.yml`) runs after a green CI run for a push. A push to `dev`
deploys to `staging` and a push to `main` deploys to `production`. The deploy job is skipped until
the repository variable `DEPLOY_ENABLED` is set to `true` (Settings → Secrets and variables →
Actions → Variables):

1. `railway up backend --path-as-root --ci --service api` builds the image from `backend/Dockerfile`.
2. Railway runs the pre-deploy command `alembic upgrade head`. If it fails, the deploy stops and the
   previous version keeps serving.
3. Railway switches traffic once `/health` returns 200. That happens only after a successful
   `SELECT 1`; otherwise the endpoint returns 503.
4. A smoke test in Actions requires `GET $APP_URL/health` to return 200.

## Configuration and secrets

All configuration comes from environment variables. The full list is in [`.env.example`](.env.example).
The repository contains no secrets.

**GitHub environments** (Settings → Environments): `staging` for `dev` and `production` for `main`.
Each one has its own values:

| Environment secret | Purpose |
| --- | --- |
| `RAILWAY_TOKEN` | Project token of the matching Railway environment (`railway up`) |
| `APP_URL` | Public URL of the service, e.g. `https://api-staging.up.railway.app` (smoke test) |

**Repository secret** (Settings → Secrets and variables → Actions):

| Secret | Purpose |
| --- | --- |
| `SONAR_TOKEN` | SonarQube Cloud analysis token |

**Railway variables** (service `api`, per environment):

| Variable | Value |
| --- | --- |
| `DATABASE_URL` | `${{Postgres.DATABASE_URL}}`. `postgresql://` is rewritten to asyncpg in code. |
| `ENVIRONMENT` | `staging` or `production` |
| `JWT_SECRET`, `GOOGLE_CLIENT_ID` | Authentication (not used yet) |
| `CF_ACCOUNT_ID`, `CF_STREAM_TOKEN`, `CF_WEBHOOK_SECRET` | Cloudflare Stream (not used yet) |
| `LOG_LEVEL` | Optional, defaults to `INFO` |

Railway injects `PORT` and the container listens on it.

**Railway service settings** (configured in the dashboard): Dockerfile builder, Dockerfile path
`Dockerfile` (the upload uses `backend/` as its root), healthcheck path `/health`, pre-deploy
command `alembic upgrade head`, and GitHub autodeploy off. Railway deprecated config as code
(`railway.toml`) for new services, so these settings are not stored in the repository yet.

## Diagrams

Diagram sources live in `docs/diagrams/`. GitHub renders Mermaid (`.mmd`) natively but not
Graphviz, so `scripts/render-diagrams.sh` converts every `.dot` file to SVG. The script needs `dot`
from Graphviz.
