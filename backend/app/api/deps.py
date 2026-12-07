"""FastAPI dependencies shared by routers."""

from collections.abc import AsyncIterator, Callable
from datetime import datetime
from typing import Annotated
from uuid import UUID

from fastapi import Depends, Form, Query, Request
from fastapi.exceptions import RequestValidationError
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, ValidationError
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.core.config import Settings
from app.domain.auth import User
from app.infra.http.access_tokens import MobileAccessTokens
from app.infra.repositories.auth import SqlAuthRepository
from app.infra.repositories.catalog import SqlCatalogRepository
from app.infra.repositories.media import SqlMediaRepository
from app.infra.repositories.workouts import SqlWorkoutRepository
from app.services.auth import AccessTokens, AuthService, GoogleVerifier, utc_now
from app.services.catalog import CatalogService
from app.services.errors import InvalidCredentials
from app.services.media import MediaService, ObjectStore
from app.services.workouts import WorkoutService

_bearer = HTTPBearer(auto_error=False)

# Shared pagination; the offset cap keeps oversized values a 422 instead of a database error.
Limit = Annotated[int, Query(ge=1, le=100)]
Offset = Annotated[int, Query(ge=0, le=2_147_483_647)]
# A JSON definition sent as a multipart field next to an uploaded file.
DefinitionForm = Annotated[str, Form(max_length=100_000)]


def parse_form[M: BaseModel](model: type[M], value: str) -> M:
    """Validate a JSON form field like a JSON body, so errors stay sanitized 422 responses."""
    try:
        return model.model_validate_json(value)
    except ValidationError as exc:
        raise RequestValidationError(exc.errors()) from None


async def get_session(request: Request) -> AsyncIterator[AsyncSession]:
    """One session per request; commits are left to services."""
    sessionmaker: async_sessionmaker[AsyncSession] = request.app.state.sessionmaker
    async with sessionmaker() as session:
        yield session


async def get_app_settings(request: Request) -> Settings:
    """Return the settings loaded once by create_app; tests inject their own."""
    settings: Settings = request.app.state.settings
    return settings


async def get_google_verifier(request: Request) -> GoogleVerifier:
    """Share the cached provider keys across requests."""
    verifier: GoogleVerifier = request.app.state.google_verifier
    return verifier


async def get_clock() -> Callable[[], datetime]:
    """Provide the same clock to mobile token issuance and verification."""
    return utc_now


async def get_access_tokens(
    settings: Annotated[Settings, Depends(get_app_settings)],
) -> AccessTokens:
    """Mobile JWTs signed with JWT_SECRET; panel tokens are verified by Google."""
    return MobileAccessTokens(settings.jwt_secret)


async def get_auth_service(
    session: Annotated[AsyncSession, Depends(get_session)],
    settings: Annotated[Settings, Depends(get_app_settings)],
    verifier: Annotated[GoogleVerifier, Depends(get_google_verifier)],
    access: Annotated[AccessTokens, Depends(get_access_tokens)],
    clock: Annotated[Callable[[], datetime], Depends(get_clock)],
) -> AuthService:
    """Bind auth use cases to the request session and both Google client IDs."""
    return AuthService(
        SqlAuthRepository(session),
        verifier,
        access,
        settings.google_client_id,
        settings.google_admin_client_id,
        settings.access_token_ttl_seconds,
        settings.refresh_token_ttl_seconds,
        clock,
        settings.admin_email,
    )


async def get_bearer_token(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
) -> str:
    """Give both channels the same unauthenticated response."""
    if credentials is None or len(credentials.credentials) > 8192:
        raise InvalidCredentials
    return credentials.credentials


async def require_mobile(
    token: Annotated[str, Depends(get_bearer_token)],
    access: Annotated[AccessTokens, Depends(get_access_tokens)],
    clock: Annotated[Callable[[], datetime], Depends(get_clock)],
) -> UUID:
    """Only credentials minted by the mobile token issuer are accepted."""
    return access.verify(token, clock())


async def require_admin(
    token: Annotated[str, Depends(get_bearer_token)],
    auth: Annotated[AuthService, Depends(get_auth_service)],
) -> User:
    """Verify the panel audience and the current configured email allowlist."""
    return await auth.administrator(token)


async def get_object_store(request: Request) -> ObjectStore:
    """Return the process-wide R2 client created once by create_app."""
    store: ObjectStore = request.app.state.object_store
    return store


async def get_media_service(
    session: Annotated[AsyncSession, Depends(get_session)],
    settings: Annotated[Settings, Depends(get_app_settings)],
    store: Annotated[ObjectStore, Depends(get_object_store)],
    clock: Annotated[Callable[[], datetime], Depends(get_clock)],
) -> MediaService:
    """Media writes share the request session, so metadata commits with its owner."""
    return MediaService(
        store,
        SqlMediaRepository(session),
        settings.image_upload_max_bytes,
        settings.recording_upload_max_bytes,
        settings.r2_url_ttl_seconds,
        clock,
    )


async def get_catalog_service(
    session: Annotated[AsyncSession, Depends(get_session)],
    media: Annotated[MediaService, Depends(get_media_service)],
    clock: Annotated[Callable[[], datetime], Depends(get_clock)],
) -> CatalogService:
    """Catalog and media repositories share the request session and transaction."""
    return CatalogService(SqlCatalogRepository(session), media, clock)


async def get_workout_service(
    session: Annotated[AsyncSession, Depends(get_session)],
    media: Annotated[MediaService, Depends(get_media_service)],
    clock: Annotated[Callable[[], datetime], Depends(get_clock)],
) -> WorkoutService:
    """Workout, catalog and media repositories share one session and one commit."""
    return WorkoutService(
        SqlWorkoutRepository(session), SqlCatalogRepository(session), media, clock
    )
