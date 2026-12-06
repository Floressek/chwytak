import pytest
from pydantic import ValidationError

from app.core.config import Settings
from app.infra.db import create_engine, create_sessionmaker


@pytest.fixture
async def sessions():
    try:
        settings = Settings()
    except ValidationError:
        pytest.skip("DATABASE_URL is not configured")
    engine = create_engine(settings.database_url)
    try:
        yield create_sessionmaker(engine)
    finally:
        await engine.dispose()
