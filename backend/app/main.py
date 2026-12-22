"""Application factory: ``uvicorn app.main:create_app --factory``."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI

from app.api import exception_handlers, health, v1
from app.api.upload_limits import UploadLimitMiddleware
from app.core.config import Settings, get_settings
from app.core.logging import configure_logging
from app.infra.cloudflare.r2 import R2Store
from app.infra.db import create_engine, create_sessionmaker
from app.infra.http.google_oidc import GoogleOIDCVerifier


def create_app(settings: Settings | None = None) -> FastAPI:
    """Build the app; ``settings`` is injectable for tests."""
    settings = settings or get_settings()
    configure_logging(settings.log_level, settings.log_format)

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        """Create the engine at startup and dispose its pooled connections at shutdown."""
        engine = create_engine(settings.database_url)
        app.state.sessionmaker = create_sessionmaker(engine)
        try:
            yield
        finally:
            await engine.dispose()

    app = FastAPI(
        title="Hangboard Trainer API",
        version="0.1.0",
        docs_url="/docs",
        lifespan=lifespan,
    )
    # Middleware
    app.add_middleware(UploadLimitMiddleware, settings=settings)

    # Shared services, reused across requests
    app.state.object_store = R2Store(settings)
    app.state.settings = settings
    app.state.google_verifier = GoogleOIDCVerifier()

    # Error handlers and routes
    exception_handlers.install_error_handlers(app)
    app.include_router(health.router)
    app.include_router(v1.router)
    return app
