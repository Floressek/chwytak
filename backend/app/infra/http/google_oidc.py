"""Google OIDC verification using the provider's public key set."""

import asyncio

import jwt
from jwt.exceptions import PyJWKClientConnectionError, PyJWTError
from pydantic import BaseModel, Field, ValidationError

from app.services.errors import AuthUnavailable, InvalidCredentials

_KEYS_URL = "https://www.googleapis.com/oauth2/v3/certs"
_ISSUERS = ("https://accounts.google.com", "accounts.google.com")


class _Claims(BaseModel):
    sub: str = Field(min_length=1, max_length=255)
    exp: int = Field(strict=True)
    iat: int = Field(strict=True)


class GoogleOIDCVerifier:
    """Cache rotating Google keys; never follow a key URL supplied in a token."""

    def __init__(self) -> None:
        self._keys = jwt.PyJWKClient(_KEYS_URL, timeout=4)

    async def subject(self, token: str, audience: str) -> str:
        """Require a signed, current ID token for this exact OAuth client."""
        return await asyncio.to_thread(self._verify, token, audience)

    def _verify(self, token: str, audience: str) -> str:
        """Verify synchronously; may fetch Google's keys, so it runs in a worker thread.

        Key-fetch failures raise AuthUnavailable; any invalid token raises InvalidCredentials.
        """
        try:
            key = self._keys.get_signing_key_from_jwt(token)
            claims = jwt.decode(
                token,
                key.key,
                algorithms=["RS256"],
                audience=audience,
                issuer=_ISSUERS,
                options={"require": ["sub", "aud", "iss", "exp", "iat"], "strict_aud": True},
            )
            return _Claims.model_validate(claims).sub
        except PyJWKClientConnectionError:
            raise AuthUnavailable from None
        except PyJWTError, ValidationError, TypeError, ValueError:
            raise InvalidCredentials from None
