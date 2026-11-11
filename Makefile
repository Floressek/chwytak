# Developer shortcuts. Recipes use only uv/docker so they run under cmd.exe and sh alike.

BACKEND := backend
RUN := uv run --directory $(BACKEND)

.DEFAULT_GOAL := help
.PHONY: help install hooks up down logs migrate migration run dev \
        format lint test test-integration check docker-build

define HELP
Usage: make <target>

Local environment
  install           Install backend dependencies from uv.lock (dev tools included)
  hooks             Install the pre-commit git hooks
  up                Start PostgreSQL (docker compose) and wait until it is healthy
  down              Stop PostgreSQL (data volume is kept)
  logs              Follow the PostgreSQL logs
  migrate           Apply migrations (alembic upgrade head)
  migration m=MSG   Autogenerate a new migration, e.g. make migration m="add users"
  run               Start the API with auto-reload on http://localhost:8000
  dev               up + migrate + run

Quality (same gates as CI)
  format            Auto-fix lint issues and format the code
  lint              ruff check, ruff format --check, mypy
  test              Unit tests with coverage (90% overall, 100% branches in domain)
  test-integration  Integration tests (needs: make up)
  check             lint + test, run before opening a PR
  docker-build      Build the backend image
endef

help:
	$(info $(HELP))
	@exit 0

install:
	uv sync --directory $(BACKEND) --locked

hooks:
	$(RUN) pre-commit install

up:
	docker compose up -d --wait db

down:
	docker compose down

logs:
	docker compose logs -f db

migrate:
	$(RUN) alembic upgrade head

migration:
	$(if $(m),,$(error Usage: make migration m="describe the change"))
	$(RUN) alembic revision --autogenerate -m "$(m)"

run:
	$(RUN) uvicorn app.main:create_app --factory --reload

dev: up migrate run

format:
	$(RUN) ruff check --fix .
	$(RUN) ruff format .

lint:
	$(RUN) ruff check .
	$(RUN) ruff format --check .
	$(RUN) mypy

test:
	$(RUN) pytest tests/unit --cov=app --cov-branch --cov-report=term --cov-report=xml --cov-fail-under=90
	$(RUN) coverage report --include="app/domain/*" --fail-under=100

test-integration:
	$(RUN) pytest tests/integration

check: lint test

docker-build:
	docker build -t hangboard-api:local $(BACKEND)
