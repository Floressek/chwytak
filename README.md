# Hangboard Trainer

Training app for hangboard (fingerboard) workouts: pick a board, see the highlighted hold for each
hand, follow the hang/rest timer, watch exercise videos and train together in a live shared session.

This monorepo holds the Python backend (FastAPI + PostgreSQL), the Streamlit administrator panel,
and the Flutter app for Android and iOS. Architecture and decisions:
[docs/architecture-decisions.md](docs/architecture-decisions.md).
Rules for coding agents and contributors: [AGENTS.md](AGENTS.md).

| Path | Contents |
| --- | --- |
| `backend/` | FastAPI API, async SQLAlchemy 2, Alembic migrations, tests, Dockerfile |
| `admin/` | Streamlit panel: Google sign-in, hold editor, shared workouts and versions |
| `mobile/` | [Flutter app and setup](mobile/README.md), Android and iOS projects, tests |
| `docs/` | Documentation; `docs/diagrams/` holds `.dot` and `.mmd` sources |
| `scripts/` | Helper scripts |
| `.github/workflows/` | `ci.yml` (lint, tests, Sonar, build), `deploy.yml` (Railway) |

## Tech stack

Python 3.14, uv, FastAPI, SQLAlchemy 2 (asyncpg), Alembic, pydantic-settings, httpx,
PostgreSQL 18, Docker, GitHub Actions, SonarQube Cloud, Railway.

## Current backend scope

The backend implements Google ID-token exchange for mobile API tokens, refresh-token rotation,
logout, and Google-based administrator authorization at `/api/v1/admin/me`. The mobile client and
web panel use separate Google OAuth client IDs. See [the mobile contract](mobile/README.md).

The media foundation supports private Cloudflare R2 objects, JPEG/PNG/MP4 signature checks,
actual file-size limits, and short-lived signed GET URLs. Format checks recognize container
signatures; they do not fully decode or transcode files. Storage calls run outside the event loop.
Administrator board publications and owner-only execution recordings use these checks. Signed
read URLs are issued only through their authorized board or execution resource, with `Cache-Control:
no-store`; there is no standalone public file API. Upload requests are bounded while receiving
the body, including chunked requests, before the multipart parser can spool an oversized file.

Initial draft hold regions for the user-provided Beastmaker 1000 and 2000 images are in
[the draft catalog](backend/data/hangboards/catalog.draft.json). Coordinates refer to the full,
unchanged source images. Types need review; depths are left unset for administrator entry.
These files are not imported into PostgreSQL or uploaded to R2 automatically.

Media writes use one service-owned commit with automatic flushing. Confirmed constraint or
data errors trigger rollback and object cleanup; an unknown commit outcome preserves the
object and is logged.

The backend now includes versioned boards and holds, shared and private workout definitions,
immutable workout versions, restoration of an older active version, execution history, and optional
MP4 recordings. Definitions are relational PostgreSQL data and require no R2 writes. Shared
workouts are administered through the panel API; private workouts and all execution history belong
to their individual users. The mobile contract and endpoint table are in [mobile/README.md](mobile/README.md).

The Streamlit administrator panel is implemented in [admin/](admin/README.md). It uses the REST
API for all persistent operations, with Google OIDC and the backend email allowlist. It edits board regions,
manual hold depths, per-series hand/finger combinations and immutable workout versions with an
optional instructional MP4. It also deletes boards and shared workouts that nothing references.
Flutter is not implemented yet. Real Google/R2 credentials still need an environment smoke test.
The first version excludes the timer, live sessions, sharing, and video transcoding; the scope is in
[the architecture decisions](docs/architecture-decisions.md).

## Local setup

### Docker: panel, API and database

Requirements: a running Docker engine with Compose **2.24.0 or newer**. GNU Make provides
shortcuts; the equivalent Docker commands are shown below. Local boot does not need Python or uv
installed on the host.

From the repository root:

```bash
make boot       # build panel + API, start PostgreSQL, migrate, wait for health
make logs       # follow panel, API and database logs
make down       # stop the stack; keep the database volume
```

Without Make, use `docker compose up -d --build --wait admin`, `docker compose logs -f`, and
`docker compose down` respectively. Re-run `make boot` after changing code, dependencies or
environment variables; this uses the production image without source bind mounts or auto-reload.

The panel runs at <http://localhost:8501>. Its Google setup and editor workflow are in
[admin/README.md](admin/README.md). The API runs at <http://localhost:8000>, Swagger at
<http://localhost:8000/docs>, and the healthcheck at <http://localhost:8000/health>. PostgreSQL is
available on `localhost:5432`. All three ports bind only to the local machine. PostgreSQL data stays
in the named `pgdata` volume.

Basic boot works without a `.env` file. Copy `.env.example` to `.env` and fill in the Google, JWT,
and R2 values to enable those features. `API_PORT` and `POSTGRES_PORT` change the host ports.
Inside the API container Compose always uses `db:5432` and the local development database
credentials; the host-side `DATABASE_URL` does not replace that container connection.
Startup waits for PostgreSQL, applies `alembic upgrade head`, then starts the API. A migration
failure stops API startup. Google and R2 credentials are not required for `/health`.

### Python on the host: development with reload

Requirements: Docker, and [uv](https://docs.astral.sh/uv/) **0.13.5 or newer**. uv downloads
Python 3.14 if needed. Copy `.env.example` to `.env`; `DATABASE_URL` must use `localhost` and the
same port as `POSTGRES_PORT`.

```bash
make install    # install locked backend dependencies, including development tools
make dev        # start PostgreSQL, migrate, run the API with auto-reload
```

Stop the containerized API with `docker compose stop api` before switching to this workflow to
free its host port. Host-side uvicorn uses port 8000; `API_PORT` controls only the Compose mapping.

Install pre-commit hooks once with `make hooks`. Use `make lint`, `make test`, or `make check` for
the quality gates, and `make test-integration` against the migrated local database. Run `make`
to list every target. `make admin-install` and `make admin-run` run the panel on the host;
`make admin-lint` and `make admin-test` check its code and Streamlit AppTest flows. `make up` starts
just PostgreSQL, and `make migrate` applies migrations with host-side uv. On Windows, GNU Make
is available from Chocolatey or Scoop (`choco install make`).

## Tests and quality checks

Docstrings explain non-obvious public contracts; self-explanatory functions do not need them.
Module and class docstrings remain required. See [the coding conventions](AGENTS.md).

Run these from `backend/`:

```bash
uv run ruff check . && uv run ruff format --check .                # lint + format
uv run mypy                                                       # mypy --strict on app/
uv run pytest tests/unit --cov=app --cov-branch --cov-fail-under=90
uv run coverage report --include='app/domain/*' --fail-under=90    # domain: 90% branches
uv run pytest tests/integration                                   # needs Postgres + DATABASE_URL
```

Unit tests use no database and no network. Integration tests check `/health`, refresh-token
rotation, authentication constraints, workout ownership, immutable versions and restoration,
concurrent version/recording writes, and media compensation against a real PostgreSQL. They also
check that migrations match ORM metadata. Object storage is replaced in these tests; they never
contact Google or R2. Apply migrations first with
`uv run alembic upgrade head`. Integration tests skip when `DATABASE_URL` is not configured.

## Pipeline

**CI** (`.github/workflows/ci.yml`) runs on pull requests targeting `main` and on pushes to `main`.
For this POC, feature branches go directly through a PR into `main`; there is no separate `dev` branch.
Set the main branch in SonarQube Cloud to `main` to match the Free plan
([plan limits](https://docs.sonarsource.com/sonarqube-cloud/administering-sonarcloud/managing-subscription/subscription-plans)).

| Job | What it does | Blocks merge |
| --- | --- | --- |
| `backend-lint` | `ruff check`, `ruff format --check`, `mypy` | yes |
| `backend-unit` | pytest + coverage (90% overall and in domain); uploads `coverage.xml` | yes |
| `backend-integration` | pytest against a Postgres service container | no (`continue-on-error`) |
| `admin-check` | Panel Ruff, mypy, AppTest/unit tests and 90% branch coverage | yes, through build/Sonar dependencies |
| `sonar` | SonarQube Cloud scan with backend + panel coverage and the Quality Gate | yes |
| `build` | Build both backend and panel images, without pushing them | yes |
| `mobile` | Commented out; enabled once the Flutter project exists | – |

The Sonar scan waits for report processing and the Quality Gate result
(`sonar.qualitygate.wait=true`, default timeout: 300 seconds). A processing error, failed gate
or timeout fails CI and prevents deployment.

**CD** (`.github/workflows/deploy.yml`) deploys a push to `main` after its CI run succeeds.
The only deployment target is the Railway `development` environment. Pull requests do not deploy.
The deploy job is skipped until
the repository variable `DEPLOY_ENABLED` is set to `true` (Settings → Secrets and variables →
Actions → Variables):

1. `railway up backend --path-as-root --ci --service api --environment development` builds the image from `backend/Dockerfile`.
2. Railway runs the pre-deploy command `alembic upgrade head`. If it fails, the deploy stops and the
   previous version keeps serving.
3. Railway switches traffic once `/health` returns 200. That happens only after a successful
   `SELECT 1`; otherwise the endpoint returns 503.
4. A smoke test in Actions requires `GET $APP_URL/health` to return 200.

## Configuration and secrets

All configuration comes from environment variables. The full list is in [`.env.example`](.env.example).
The repository contains no secrets.

**GitHub environment** (Settings → Environments): create `development` and allow deployments
from `main`. Add these secrets to that environment:

| Environment secret | Purpose |
| --- | --- |
| `RAILWAY_TOKEN` | Project token scoped to this project and its Railway `development` environment |
| `APP_URL` | Public URL of the service, e.g. `https://api-development.up.railway.app` (smoke test) |

**Repository secret** (Settings → Secrets and variables → Actions):

| Secret | Purpose |
| --- | --- |
| `SONAR_TOKEN` | SonarQube Cloud analysis token |

**Railway variables** (service `api`, environment `development`):

| Variable | Value |
| --- | --- |
| `DATABASE_URL` | `${{Postgres.DATABASE_URL}}`. `postgresql://` is rewritten to asyncpg in code. |
| `ENVIRONMENT` | `development` |
| `JWT_SECRET` | Random signing secret of at least 32 bytes for mobile API access tokens. |
| `GOOGLE_CLIENT_ID` | Server OAuth client ID used by Android Google Sign-In. |
| `GOOGLE_ADMIN_CLIENT_ID` | Separate web OAuth client ID used by the Streamlit panel. |
| `ADMIN_EMAIL` | One or two comma-separated Google emails allowed into the panel; empty denies all. Restart the API after changing. |
| `ACCESS_TOKEN_TTL_SECONDS`, `REFRESH_TOKEN_TTL_SECONDS` | Defaults: 600 and 2592000; refresh rotation preserves the original session expiry. |
| `R2_ACCOUNT_ID`, `R2_BUCKET` | Cloudflare account ID and private bucket name. |
| `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` | S3 credentials scoped to the private bucket. |
| `R2_URL_TTL_SECONDS` | Signed read URL lifetime; default 300, range 1–3600 seconds. |
| `IMAGE_UPLOAD_MAX_BYTES`, `RECORDING_UPLOAD_MAX_BYTES` | Defaults: 10485760 and 104857600 bytes; the MP4 limit covers execution recordings and instructional videos. |
| `LOG_LEVEL` | Optional, defaults to `INFO`. Keep `DEBUG` off Railway: the S3 SDK then logs URL signatures. |
| `LOG_FORMAT` | `json`, so Railway and Grafana read levels and keep a traceback in one entry. Defaults to `text` for local work. |

Keep the R2 bucket private, with public access disabled. The adapter uses the account endpoint
`https://<ACCOUNT_ID>.r2.cloudflarestorage.com`, region `auto`, and S3 Signature V4.
See [Cloudflare’s boto3 setup](https://developers.cloudflare.com/r2/examples/aws/boto3/).
No media domain or Cloudflare Stream service is required.

Railway injects `PORT` and the container listens on it.

**Railway service settings** (configured in the dashboard): Dockerfile builder, Dockerfile path
`Dockerfile` (the upload uses `backend/` as its root), healthcheck path `/health`, pre-deploy
command `alembic upgrade head`, and GitHub autodeploy off. The container reads Railway's `PORT`
and starts only the backend. PostgreSQL is a separate Railway service referenced by `DATABASE_URL`;
the local Compose stack is not deployed to Railway. Keep migrations in pre-deploy so they finish
before traffic switches to the new app version.

Railway deprecated `railway.json` / `railway.toml` for new services; this project uses the dashboard
settings described above. See [Railway's config documentation](https://docs.railway.com/config-as-code)
and [Dockerfile deployment guide](https://docs.railway.com/builds/dockerfiles).

## Logs and Grafana

With `LOG_FORMAT=json` the API writes one JSON object per line to stdout. A Locomotive service on
Railway forwards these logs, and Railway's HTTP logs, to Grafana Cloud (free tier). Setup, queries and
privacy notes are in [docs/observability/logging.md](docs/observability/logging.md) (Polish); import
[the dashboard](docs/observability/grafana-dashboard.json) into Grafana.

## Diagrams

Diagram sources live in `docs/diagrams/`. GitHub renders Mermaid (`.mmd`) natively but not
Graphviz, so `scripts/render-diagrams.sh` converts every `.dot` file to SVG. The script needs `dot`
from Graphviz.
