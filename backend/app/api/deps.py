"""FastAPI dependencies shared by routers."""

from collections.abc import AsyncIterator, Callable
from datetime import datetime
from typing import Annotated
from uuid import UUID

from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.core.config import Settings
from app.domain.auth import User
from app.infra.http.access_tokens import MobileAccessTokens
from app.infra.repositories.auth import SqlAuthRepository
from app.services.auth import AccessTokens, AuthService, GoogleVerifier, InvalidCredentials, utc_now

_bearer = HTTPBearer(auto_error=False)


async def get_session(request: Request) -> AsyncIterator[AsyncSession]:
    """One session per request; commits are left to services."""
    sessionmaker: async_sessionmaker[AsyncSession] = request.app.state.sessionmaker
    async with sessionmaker() as session:
        yield session


async def get_app_settings(request: Request) -> Settings:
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
    return MobileAccessTokens(settings.jwt_secret)


async def get_auth_service(
    session: Annotated[AsyncSession, Depends(get_session)],
    settings: Annotated[Settings, Depends(get_app_settings)],
    verifier: Annotated[GoogleVerifier, Depends(get_google_verifier)],
    access: Annotated[AccessTokens, Depends(get_access_tokens)],
    clock: Annotated[Callable[[], datetime], Depends(get_clock)],
) -> AuthService:
    return AuthService(
        SqlAuthRepository(session),
        verifier,
        access,
        settings.google_client_id,
        settings.google_admin_client_id,
        settings.access_token_ttl_seconds,
        settings.refresh_token_ttl_seconds,
        clock,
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
    """Independently verify the panel audience and the persisted role."""
    return await auth.administrator(token)
