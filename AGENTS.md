# AGENTS.md

Rules for AI coding agents (and humans) working in this repository. Keep changes small, simple
(KISS) and consistent with what already exists. Project overview and setup: [README.md](README.md).

## Sources of truth

- `docs/architecture-decisions.md` is the decision record (in Polish). Read the relevant section before
  changing behaviour. Items marked open or "do potwierdzenia" are **not** decided: ask, don't guess.
- If a task conflicts with that document, stop and ask. When a decision changes, update the document
  in the same change.
- The code is the truth for what is implemented; the document is the truth for what is intended.

## Working agreement

- **Never commit, push, open PRs or write to GitHub.** The maintainer reviews and commits everything.
  Leave changes in the working tree and finish with a short summary: what changed, why, how it was
  verified, and anything that needs attention.
- Ask before destructive or hard-to-reverse actions (deleting files, `rm -rf`, `git reset --hard`,
  dropping tables, overwriting user changes).
- Ask before adding a dependency, changing the architecture, the public API or the database schema.
  Propose options with a recommendation.
- Stay in scope. Report unrelated problems instead of fixing them.
- If a requirement is ambiguous, ask. List any assumptions in the final summary.
- Take library, action and image versions from current official sources, not from memory. Prefer
  releases that are at least two weeks old.

## Repository map

```
backend/app/api/        routers + dependencies (HTTP only, no business rules)
backend/app/services/   use cases; own transaction boundaries (commit/rollback)
backend/app/domain/     pure logic: no I/O, no FastAPI/SQLAlchemy/httpx, no clock/env reads
backend/app/infra/      db.py (engine, sessions, Base), repositories/, http/ (external clients)
backend/app/core/       config (pydantic-settings) and logging; imports nothing else from app
backend/migrations/     Alembic (async); URL always from DATABASE_URL
backend/tests/unit/     no database, no network
backend/tests/integration/  real PostgreSQL via DATABASE_URL
admin/panel/            Streamlit panel; no DB/R2 access
admin/panel/views/      one module per section, each exposing page(api, settings)
admin/panel/drafts/     pure draft validation; imports no Streamlit or httpx
admin/panel/components/ custom Streamlit components next to their JS
admin/tests/            no network: unit tests and Streamlit AppTest (shared data in ui.py)
mobile/                 Flutter app and tests, native Android and iOS projects, pubspec.lock
mobile/lib/core/        infrastructure (database tables, HTTP client, sync queue, error messages);
                        imports no feature
mobile/lib/features/    one folder per feature: domain/ (pure), data/ (Drift, API), application/
                        (Riverpod providers), presentation/ (widgets)
mobile/lib/app/         composition root: binds feature interfaces to implementations, router
```

Dependencies point inward: `api -> services -> domain`. `infra` implements what the services need.
`domain` imports nothing from the other layers.
In the app, `presentation -> application -> domain`, `data` implements domain interfaces, and
`mobile/test/architecture_test.dart` enforces the direction. Screens with more than view state
keep it in an `application` controller, as the workout runner and editor do; widgets keep only
timers, lifecycle events, dialogs and text fields. The UI shows errors only through `userMessage`
from `core/errors`, never an exception's text or a server response; the architecture test checks
this too.

## Commands

Run from `backend/` with uv **>= 0.13.5**. Everything must pass before you hand work back:

```bash
uv sync
uv run ruff check . && uv run ruff format --check .
uv run mypy
uv run pytest tests/unit --cov=app --cov-branch --cov-fail-under=90
uv run coverage report --include='app/domain/*' --fail-under=90
uv run pytest tests/integration   # needs a running Postgres (docker compose up -d db)
```

From the repository root, `make check` runs lint and unit-test gates for the backend and panel (`make` lists every
target). `make boot` builds and starts the local panel, API and PostgreSQL through Compose, applies
migrations, and waits for health. It needs Docker Compose >= 2.24.0, but no host Python or uv.
`make dev` runs the API on the host with reload and uses only PostgreSQL from Compose.
`make down` stops containers and keeps the database volume. Keep `Makefile` recipes limited
to `uv`/`docker` commands so they work under both `cmd.exe` and sh.

From `mobile/`, run `flutter pub get` and `dart run build_runner build` to generate the ignored
Drift, `freezed` and `json_serializable` files after checkout or a model change. Run
`flutter analyze` and `flutter test` to check the app.

Report the results honestly, failures included. If a check cannot run (no Docker, no database),
say so.

## Code conventions

- Python 3.14, line length 100. `mypy --strict` must stay clean for `app/`. No bare `# type: ignore`;
  if one is unavoidable, use a specific error code.
- **All code and config comments are in English.** Markdown docs other than README and AGENTS
  may be in Polish.
- **Docstrings are short and add something.** Every public function and method gets a docstring
  that says more than its name and types: contract, side effects, errors, ordering, locking, or
  staging without I/O. On a repository `Protocol`, describe the contract the service relies on; on
  the implementation, describe how it is met. Usually one line is enough; never restate the code.
  Exceptions: one-line exception handlers, Pydantic validators whose error message says it all, and
  typing shims for third-party APIs. Private helpers get a docstring when their logic is not
  obvious. Add `Args:`/`Returns:` only for genuinely non-obvious parameters. Ruff `D` rules use
  Google convention and require module and class docstrings in `app/` and `migrations/`. Tests are
  exempt from docstring rules.
- Put tricky details in a one-line comment next to the line they concern, not in a long docstring.
- All configuration comes from the environment through `app.core.config.Settings`. Never read
  `os.environ` elsewhere. Secrets are `SecretStr`.
- New feature routers go under `app/api/` and are included in `app/api/v1.py` (prefix `/api/v1`).
  `/health` stays at the root because Railway probes it.
- Routers call only service methods, never `service.repository` or `service.media`, and have no
  `try/except` for use-case errors. All use-case errors are defined in `app/services/errors.py`
  (not in the service modules), and `app/api/exception_handlers.py` maps them to HTTP responses
  with fixed messages that never echo request content. Service modules start with their
  repository `Protocol`s, then the service. Helpers shared by routers (dependencies,
  `Limit`/`Offset`) live in `app/api/deps.py`.
- Never use `None` to mean "administrator". Workout operations take an explicit `Scope`: the
  owner's ID or `Shared.SCOPE`.
- `async def` functions, dependencies included, must not block. Run synchronous SDK calls (boto3,
  PyJWKClient) in a worker thread.
- Prefer the standard library and the packages already in `pyproject.toml`. Don't duplicate helpers.

## Testing

- New logic needs tests. Every bug fix needs a regression test.
- Name tests after the behaviour they cover, e.g. `test_health_returns_503_when_database_hangs`.
- Domain code is pure, so test it without fixtures that touch I/O. CI requires 90% branch coverage
  for it.
- Unit tests replace the database through `app.dependency_overrides` and never open sockets.
  Integration tests use a real Postgres.
- Overall coverage must stay at or above 90%. Don't add code to the coverage `omit` list to reach it.

## Database and migrations

- Models subclass `app.infra.db.Base`, which applies the shared constraint naming convention.
- Create migrations with `uv run alembic revision --autogenerate -m "<what changed>"`, then review
  the generated file by hand.
- Never edit a migration that has already been applied anywhere; add a new one instead.
- Railway runs `alembic upgrade head` before switching traffic, so the previous app version keeps
  running against the new schema for a moment. Keep migrations backward compatible (expand first,
  contract later).
- Enforce invariants in the database too (checks, foreign keys, unique constraints), not only in code.
  The documented exception is the JSONB `workout_versions.sets` document, validated by the domain
  model (see `docs/architecture-decisions.md`).
- Never hold a transaction, row lock or advisory lock across slow external I/O such as R2 uploads.
  End earlier reads with `rollback()`, do the I/O, then lock and write in a short transaction.
- Uploads write the object to R2 first and the database row after it. On a confirmed database
  rejection, delete the object. Never leave a database reference to a missing object.
- Deletes go the other way: commit the row deletion first, then remove the R2 objects. A failed
  removal is logged and leaves an unreferenced object. Never cascade a delete into another user's
  data; referenced resources return `409` (`ResourceInUse`). Only an owner deleting a private
  workout also deletes their own executions and recordings of it.

## Security

- No secrets in code, tests, fixtures, logs or commits. Use `.env` locally (git-ignored) and
  Railway/GitHub secrets in deployed environments.
- Never log tokens, passwords or connection strings. Log error types and IDs instead. Logs leave
  Railway for Grafana Cloud.
- Write log messages as a fixed phrase followed by `key=value` pairs. The Grafana dashboard in
  `docs/observability/` counts some of these phrases, so change both together.
- Validate all external input at the edge with pydantic models.
- Follow the auth, WebSocket and webhook rules in the architecture document. For example, the
  WebSocket token goes in the first message, not the query string, and webhook signatures are
  compared with `hmac.compare_digest`.

## CI/CD

- Job names in `ci.yml` (`backend-lint`, `backend-unit`, `sonar`, `build`) are required checks in
  branch protection. Don't rename them without telling the maintainer.
- Pin GitHub Actions to exact release tags and Docker images to exact versions.
- Branch flow for this POC: feature branch -> PR into `main`. After green CI, `main` deploys to
  the single `development` environment on Railway. There is no separate `dev` branch or
  staging/production deployment.
- Commit messages, when the maintainer writes them, follow Conventional Commits (`feat:`, `fix:`,
  `chore:`, `ci:`, `docs:`, `test:`, `build:`, `refactor:`).

## Docs

- Keep `README.md` (English) and this file up to date whenever setup, commands or conventions change.
- Keep diagram sources in `docs/diagrams/`. Render `.dot` files with `scripts/render-diagrams.sh`
  and commit the generated SVGs next to their sources.

## Administrator panel

- The panel is an independent uv project in `admin/`, using only `/api/v1/admin` over HTTP.
  Never import backend repositories, open a database connection, or provide R2 keys to the panel.
- Views touch session state only through the keys in `panel.state` and end a successful write
  with `state.finish()`. HTTP stays in `panel.client`; `panel.drafts` stays free of I/O.
- Configuration comes from `panel.config.Settings`. Start with `python -m panel.launch`; it
  creates Streamlit's OIDC secrets file in a private temporary directory and removes it on exit.
- Google OIDC uses the separate panel Web client. Keep tokens out of widgets, logs, URLs and
  downloads. Never add a development-login bypass; authorization is checked by the API on each rerun.
- Panel access comes only from the backend `ADMIN_EMAIL` allowlist (at most two verified Google
  emails), loaded at startup. Database roles never bypass it; list changes require an API restart.
- Drafts are session-local. Published board/workout edits always create versions; restoring a
  workout changes the active selection. Whole boards and shared workouts can be hard-deleted only
  while unreferenced. Private-user data remains outside the panel's scope.
- Run `uv sync --locked`, `uv run ruff check .`, `uv run ruff format --check .`, `uv run mypy`, and
  `uv run pytest --cov=panel --cov-branch --cov-fail-under=90` from `admin/` before handoff.
- Tests replace HTTP and do not open sockets. Run browser checks against the separate loopback
  sandbox documented in `admin/README.md`; its test adapters are never shipped in runtime images.
