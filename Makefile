# Developer shortcuts. Recipes use only uv/docker so they run under cmd.exe and sh alike.

BACKEND := backend
RUN := uv run --directory $(BACKEND)

.DEFAULT_GOAL := help
.PHONY: help install hooks boot up down logs migrate migration run dev \
        format lint test test-integration check docker-build admin-install admin-run admin-lint admin-test

define HELP
Usage: make <target>

Local environment
  install           Install backend dependencies from uv.lock (dev tools included)
  hooks             Install the pre-commit git hooks
  boot              Build and start admin + API + PostgreSQL, migrate, wait for health
  up                Start PostgreSQL (docker compose) and wait until it is healthy
  down              Stop the local stack (database volume is kept)
  logs              Follow the local service logs
  migrate           Apply migrations (alembic upgrade head)
  migration m=MSG   Autogenerate a new migration, e.g. make migration m="add users"
  run               Start the API with auto-reload on http://localhost:8000
  dev               Start PostgreSQL, migrate, run API on the host with reload

Quality (same gates as CI)
  format            Auto-fix lint issues and format the code
  lint              ruff check, ruff format --check, mypy
  test              Unit tests with coverage (90% overall and in domain)
  test-integration  Integration tests (needs: make up)
  check             Backend and admin lint + tests, run before opening a PR
  admin-install     Install locked panel dependencies
  admin-run         Run the panel on the host (API must already be running)
  admin-lint        Panel Ruff and mypy checks
  admin-test        Panel unit and Streamlit AppTest tests
  docker-build      Build the backend image
endef

help:
	$(info $(HELP))
	@exit 0

install:
	uv sync --directory $(BACKEND) --locked

hooks:
	$(RUN) pre-commit install

boot:
	docker compose up -d --build --wait admin

up:
	docker compose up -d --wait db

down:
	docker compose down

logs:
	docker compose logs -f

migrate:
	$(RUN) alembic upgrade head

migration:
	$(if $(m),,$(error Usage: make migration m="describe the change"))
	$(RUN) alembic revision --autogenerate -m "$(m)"

run:
	$(RUN) uvicorn app.main:create_app --factory --reload

# Keep boot steps sequential even when make is invoked with -j.
dev:
	docker compose up -d --wait db
	$(RUN) alembic upgrade head
	$(RUN) uvicorn app.main:create_app --factory --reload

format:
	$(RUN) ruff check --fix .
	$(RUN) ruff format .

lint:
	$(RUN) ruff check .
	$(RUN) ruff format --check .
	$(RUN) mypy

test:
	$(RUN) pytest tests/unit --cov=app --cov-branch --cov-report=term --cov-report=xml --cov-fail-under=90
	$(RUN) coverage report --include="app/domain/*" --fail-under=90

test-integration:
	$(RUN) pytest tests/integration

check: lint test admin-lint admin-test

docker-build:
	docker build -t hangboard-api:local $(BACKEND)

admin-install:
	uv sync --directory admin --locked

admin-run:
	uv run --directory admin python -m panel.launch

admin-lint:
	uv run --directory admin ruff check .
	uv run --directory admin ruff format --check .
	uv run --directory admin mypy

admin-test:
	uv run --directory admin pytest --cov=panel --cov-branch --cov-report=term --cov-report=xml --cov-fail-under=90
