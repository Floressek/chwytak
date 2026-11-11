from collections.abc import AsyncIterator, Callable, Iterator

import pytest
from fastapi.testclient import TestClient

from app.api.deps import get_session
from app.core.config import Settings
from app.main import create_app

# The asyncpg URL is only parsed when the engine is built; unit tests never connect.
UNIT_DATABASE_URL = "postgresql+asyncpg://unit:unit@127.0.0.1:1/unit"


class FakeSession:
    """Stands in for AsyncSession; raises `error` on execute when given."""

    def __init__(self, error: BaseException | None = None) -> None:
        self._error = error
        self.statements: list[str] = []

    async def execute(self, statement: object) -> None:
        self.statements.append(str(statement))
        if self._error is not None:
            raise self._error


@pytest.fixture
def settings() -> Settings:
    return Settings(database_url=UNIT_DATABASE_URL, environment="test", _env_file=None)


@pytest.fixture
def client_with_session(settings: Settings) -> Iterator[Callable[[FakeSession], TestClient]]:
    clients: list[TestClient] = []

    def factory(session: FakeSession) -> TestClient:
        app = create_app(settings)

        async def _override() -> AsyncIterator[FakeSession]:
            yield session

        app.dependency_overrides[get_session] = _override
        client = TestClient(app)
        client.__enter__()  # run lifespan (engine created, never connected)
        clients.append(client)
        return client

    yield factory
    for client in clients:
        client.__exit__(None, None, None)
