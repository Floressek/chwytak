"""Runs against a real PostgreSQL from DATABASE_URL (docker compose locally, service in CI)."""

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError

from app.core.config import Settings
from app.main import create_app

try:
    _settings = Settings()
except ValidationError:
    pytest.skip("DATABASE_URL is not configured", allow_module_level=True)


def test_health_returns_200_against_real_postgres() -> None:
    with TestClient(create_app(_settings)) as client:
        response = client.get("/health")

    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
