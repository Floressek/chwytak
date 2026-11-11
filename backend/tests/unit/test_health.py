import asyncio
from collections.abc import Callable

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.exc import OperationalError

from app.api import health
from tests.unit.conftest import FakeSession

ClientFactory = Callable[[FakeSession], TestClient]


def test_health_returns_200_when_select_1_succeeds(client_with_session: ClientFactory) -> None:
    session = FakeSession()

    response = client_with_session(session).get("/health")

    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
    assert session.statements == ["SELECT 1"]


@pytest.mark.parametrize(
    "error",
    [
        OperationalError("SELECT 1", {}, Exception("connection refused")),
        ConnectionRefusedError(),
        RuntimeError("unexpected driver failure"),
    ],
    ids=["sqlalchemy-error", "network-error", "unexpected-error"],
)
def test_health_returns_503_when_database_fails(
    client_with_session: ClientFactory, error: BaseException
) -> None:
    response = client_with_session(FakeSession(error)).get("/health")

    assert response.status_code == 503
    assert response.json() == {"status": "unavailable"}


def test_health_returns_503_when_database_hangs(
    client_with_session: ClientFactory, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(health, "DB_CHECK_TIMEOUT_S", 0.01)

    class HangingSession(FakeSession):
        async def execute(self, statement: object) -> None:
            await asyncio.sleep(1)

    response = client_with_session(HangingSession()).get("/health")

    assert response.status_code == 503
