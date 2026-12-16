"""Signed access credentials for the mobile API."""

from datetime import datetime
from uuid import UUID

import jwt
from pydantic import BaseModel, Field, SecretStr, ValidationError

from app.services.errors import AuthUnavailable, InvalidCredentials

_ISSUER = "hangboard-trainer"
_AUDIENCE = "hangboard-mobile-api"


class _Claims(BaseModel):
    sub: UUID
    exp: int = Field(strict=True)


class MobileAccessTokens:
    """Reject credentials from any provider or other application channel."""

    def __init__(self, secret: SecretStr | None) -> None:
        self._secret = secret

    def _key(self) -> str:
        if self._secret is None or len(self._secret.get_secret_value().encode()) < 32:
            raise AuthUnavailable
        return self._secret.get_secret_value()

    def issue(self, user_id: UUID, expires_at: datetime) -> str:
        """Sign a short-lived token scoped to the mobile API."""
        return jwt.encode(
            {"sub": str(user_id), "iss": _ISSUER, "aud": _AUDIENCE, "exp": expires_at},
            self._key(),
            algorithm="HS256",
        )

    def verify(self, token: str, now: datetime) -> UUID:
        """Check signature and purpose before evaluating expiry against the clock."""
        try:
            payload = jwt.decode(
                token,
                self._key(),
                algorithms=["HS256"],
                audience=_AUDIENCE,
                issuer=_ISSUER,
                options={"require": ["sub", "exp", "iss", "aud"], "verify_exp": False},
            )
            claims = _Claims.model_validate(payload)
        except (jwt.PyJWTError, ValidationError):
            raise InvalidCredentials from None
        if now.timestamp() >= claims.exp:
            raise InvalidCredentials
        return claims.sub
