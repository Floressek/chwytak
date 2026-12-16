"""Google OIDC verification using the provider's public key set."""

import asyncio

import jwt
from jwt.exceptions import PyJWKClientConnectionError, PyJWTError
from pydantic import BaseModel, Field, ValidationError

from app.domain.auth import GoogleIdentity
from app.services.errors import AuthUnavailable, InvalidCredentials

_KEYS_URL = "https://www.googleapis.com/oauth2/v3/certs"
_ISSUERS = ("https://accounts.google.com", "accounts.google.com")


class _Claims(BaseModel):
    sub: str = Field(min_length=1, max_length=255)
    exp: int = Field(strict=True)
    iat: int = Field(strict=True)
    email: str | None = None
    email_verified: bool = Field(default=False, strict=True)
    hd: str | None = None


class GoogleOIDCVerifier:
    """Cache rotating Google keys; never follow a key URL supplied in a token."""

    def __init__(self) -> None:
        self._keys = jwt.PyJWKClient(_KEYS_URL, timeout=4)

    async def verify(self, token: str, audience: str) -> GoogleIdentity:
        """Require a signed, current ID token for this exact OAuth client."""
        return await asyncio.to_thread(self._verify, token, audience)

    def _verify(self, token: str, audience: str) -> GoogleIdentity:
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
            identity = _Claims.model_validate(claims)
            email = identity.email
            # Google confirms current email ownership only for Gmail and Workspace accounts.
            if not (
                identity.email_verified
                and email
                and (email.casefold().endswith("@gmail.com") or identity.hd)
            ):
                email = None
            return GoogleIdentity(identity.sub, email)
        except PyJWKClientConnectionError:
            raise AuthUnavailable from None
        except (PyJWTError, ValidationError, TypeError, ValueError):
            raise InvalidCredentials from None
