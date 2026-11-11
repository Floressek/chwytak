# Hangboard Trainer

Aplikacja do treningu na chwytotablicy (hangboard): wybór deski, podświetlone chwyty dla każdej ręki,
timer wis/odpoczynek, nagrania ćwiczeń i wspólna sesja na żywo. Monorepo zawiera backend w Pythonie
(FastAPI + PostgreSQL) i miejsce na aplikację Android we Flutterze.

Architektura i decyzje: [docs/architecture-decisions.md](docs/architecture-decisions.md).

| Katalog | Zawartość |
| --- | --- |
| `backend/` | API FastAPI, SQLAlchemy 2 (async), migracje Alembic, testy |
| `mobile/` | Miejsce na projekt Flutter |
| `docs/` | Dokumentacja, `docs/diagrams/` na źródła `.dot` i `.mmd` |
| `scripts/` | Skrypty pomocnicze |
| `.github/workflows/` | `ci.yml` (lint, testy, Sonar, build), `deploy.yml` (Railway) |

## Uruchomienie lokalne

Wymagania: [uv](https://docs.astral.sh/uv/) w wersji **0.13.5 lub nowszej** (`uv self update`
albo `pip install -U uv`), Docker z Compose. uv sam pobierze Pythona 3.12, jeśli go brakuje.

1. `cp .env.example .env`: domyślny `DATABASE_URL` wskazuje na Postgresa z `docker-compose.yml`.
2. `docker compose up -d db`: uruchamia PostgreSQL 18 na `localhost:5432`.
3. `cd backend && uv sync`: instaluje zależności z `uv.lock` (razem z grupą `dev`).
4. `uv run alembic upgrade head`: stosuje migracje.
5. `uv run uvicorn app.main:create_app --factory --reload`: API na <http://localhost:8000>,
   Swagger na <http://localhost:8000/docs>, healthcheck na <http://localhost:8000/health>.

Hooki pre-commit (ruff, mypy i podstawowe sprawdzenia plików) instaluje się raz, z katalogu głównego repo:
`uv run --directory backend pre-commit install`.

## Testy i jakość

Polecenia uruchamia się w katalogu `backend/`:

```bash
uv run ruff check . && uv run ruff format --check .   # lint + format
uv run mypy                                          # mypy --strict dla app/
uv run pytest tests/unit --cov=app --cov-branch --cov-fail-under=90
uv run coverage report --include='app/domain/*' --fail-under=100   # domena: 100% gałęzi
uv run pytest tests/integration                     # wymaga Postgresa (krok 2) i DATABASE_URL
```

Testy jednostkowe nie używają bazy ani sieci. Test integracyjny sprawdza `/health` na prawdziwym
Postgresie i pomija się sam, gdy `DATABASE_URL` nie jest ustawiony.

## Pipeline

**CI** (`.github/workflows/ci.yml`) uruchamia się na każdy pull request i push do `main`:

| Job | Co robi | Blokuje merge |
| --- | --- | --- |
| `backend-lint` | `ruff check`, `ruff format --check`, `mypy` | tak |
| `backend-unit` | pytest + coverage (próg 90%, domena 100% gałęzi), artefakt `coverage.xml` | tak |
| `backend-integration` | pytest na Postgresie jako service container | nie (`continue-on-error`) |
| `sonar` | skan SonarQube Cloud z `coverage.xml`, Quality Gate | tak |
| `build` | `docker build` obrazu backendu bez pusha | tak |
| `mobile` | zakomentowany, włączamy po dodaniu projektu Flutter | – |

**CD** (`.github/workflows/deploy.yml`) startuje po zielonym CI dla pusha do `main`:

1. `railway up backend --path-as-root --ci --service api` buduje obraz z `backend/Dockerfile`.
2. Railway uruchamia pre-deploy command `alembic upgrade head`. Błąd zatrzymuje deploy, a stara wersja zostaje.
3. Railway przełącza ruch po odpowiedzi 200 z `/health`. Endpoint zwraca 200 dopiero po udanym `SELECT 1`, w innym razie 503.
4. Smoke test z Actions: `GET $APP_URL/health` musi zwrócić 200.

## Sekrety i konfiguracja

Cała konfiguracja pochodzi ze zmiennych środowiskowych. Lista jest w [`.env.example`](.env.example).
W repo nie ma żadnych sekretów.

**GitHub** (Settings → Secrets and variables → Actions):

| Sekret | Do czego |
| --- | --- |
| `RAILWAY_TOKEN` | Project token Railway dla środowiska produkcyjnego (`railway up`) |
| `APP_URL` | Publiczny adres usługi, np. `https://api-production.up.railway.app` (smoke test) |
| `SONAR_TOKEN` | Token analizy SonarQube Cloud |

**Railway** (zmienne usługi `api`):

| Zmienna | Wartość |
| --- | --- |
| `DATABASE_URL` | Referencja do bazy: `${{Postgres.DATABASE_URL}}` (schemat `postgresql://` jest zamieniany na asyncpg w kodzie) |
| `JWT_SECRET`, `GOOGLE_CLIENT_ID` | Logowanie (jeszcze nieużywane) |
| `CF_ACCOUNT_ID`, `CF_STREAM_TOKEN`, `CF_WEBHOOK_SECRET` | Cloudflare Stream (jeszcze nieużywane) |
| `LOG_LEVEL`, `ENVIRONMENT` | Opcjonalne, domyślnie `INFO` / `local` |

`PORT` wstrzykuje Railway, a kontener nasłuchuje na nim.

**Ustawienia usługi `api` w Railway:** builder Dockerfile, ścieżka `Dockerfile` (archiwum ma
`backend/` jako root), healthcheck path `/health`, pre-deploy command `alembic upgrade head`,
autodeploy z GitHub wyłączony. Railway wycofał config as code (`railway.toml`) dla nowych usług,
więc te ustawienia nie są na razie zapisane w repo.

## Diagramy

Źródła trzymamy w `docs/diagrams/`. GitHub renderuje Mermaid (`.mmd`) sam, ale nie renderuje Graphviza,
dlatego pliki `.dot` zamienia na SVG skrypt `scripts/render-diagrams.sh` (wymaga `dot` z Graphviza).
