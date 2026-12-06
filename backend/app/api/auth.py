"""Mobile token exchange and refresh-session endpoints."""

from typing import Annotated, Literal

from fastapi import APIRouter, Depends, Response
from pydantic import BaseModel, Field, SecretStr

from app.api.deps import get_auth_service
from app.services.auth import AuthService

router = APIRouter(prefix="/auth", tags=["auth"])


class GoogleSignIn(BaseModel):
    """Accept the ID token, not an OAuth access token or authorization code."""

    id_token: Annotated[SecretStr, Field(min_length=1, max_length=8192)]


class RefreshRequest(BaseModel):
    """Refresh or sign out using the current rotating credential."""

    refresh_token: Annotated[SecretStr, Field(min_length=1, max_length=128)]


class TokenResponse(BaseModel, from_attributes=True):
    """Return an API token pair with its access lifetime in seconds."""

    access_token: str
    refresh_token: str
    expires_in: int
    token_type: Literal["bearer"] = "bearer"  # noqa: S105


@router.post("/google")
async def sign_in(
    body: GoogleSignIn,
    response: Response,
    service: Annotated[AuthService, Depends(get_auth_service)],
) -> TokenResponse:
    """Exchange a Google credential for a mobile API session."""
    response.headers["Cache-Control"] = "no-store"
    return TokenResponse.model_validate(await service.sign_in(body.id_token.get_secret_value()))


@router.post("/refresh")
async def refresh(
    body: RefreshRequest,
    response: Response,
    service: Annotated[AuthService, Depends(get_auth_service)],
) -> TokenResponse:
    """Consume the supplied refresh token and return its replacement."""
    response.headers["Cache-Control"] = "no-store"
    return TokenResponse.model_validate(
        await service.refresh(body.refresh_token.get_secret_value())
    )


@router.post("/logout", status_code=204)
async def logout(
    body: RefreshRequest, service: Annotated[AuthService, Depends(get_auth_service)]
) -> None:
    """Revoke refresh without invalidating an already issued short-lived token."""
    await service.logout(body.refresh_token.get_secret_value())
