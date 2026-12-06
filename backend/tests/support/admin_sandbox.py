"""Loopback-only browser sandbox: real API/Postgres, local OIDC and in-memory object storage.

Run against a separately created test database. This module is never included in runtime images.
The panel uses its regular OIDC login and REST client.
Only external Google/R2 adapters are replaced.
"""

import asyncio
import base64
import hashlib
import hmac
import html
import secrets
import time
from datetime import UTC, datetime
from typing import BinaryIO
from urllib.parse import urlencode

import jwt
import uvicorn
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi import HTTPException, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response
from pydantic import SecretStr
from sqlalchemy.engine import make_url

from app.api.deps import get_google_verifier, get_object_store
from app.core.config import Settings
from app.domain.auth import GoogleIdentity
from app.domain.media import MediaAsset
from app.main import create_app
from app.services.errors import InvalidCredentials

ISSUER = "http://localhost:8011"
CALLBACK = "http://localhost:8502/oauth2callback"
CLIENT_ID = "chwytak-browser-sandbox"
CLIENT_VALUE = "local-browser-fixture"
_PRIVATE_KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
_MEDIA_SIGNING_KEY = secrets.token_bytes(32)
_codes: dict[str, dict[str, str]] = {}
_objects: dict[str, tuple[bytes, str]] = {}


class SandboxVerifier:
    """Verify fixture signatures, issuer, expiry and audience instead of contacting Google."""

    async def verify(self, token: str, audience: str) -> GoogleIdentity:
        try:
            claims = jwt.decode(
                token,
                _PRIVATE_KEY.public_key(),
                algorithms=["RS256"],
                audience=audience,
                issuer=ISSUER,
                options={"require": ["sub", "exp", "iat"]},
            )
            email = claims.get("email") if claims.get("email_verified") is True else None
            return GoogleIdentity(str(claims["sub"]), email)
        except jwt.PyJWTError:
            raise InvalidCredentials from None


class SandboxStore:
    """Keep test files in process memory; sign loopback URLs rather than writing to real R2."""

    async def put(self, asset: MediaAsset, source: BinaryIO) -> None:
        _objects[asset.object_key] = (
            await asyncio.to_thread(source.read),
            asset.content_type.value,
        )

    async def delete(self, key: str) -> None:
        _objects.pop(key, None)

    async def sign(self, key: str, ttl: int) -> str:
        expires = int(time.time()) + ttl
        signature = hmac.new(
            _MEDIA_SIGNING_KEY, f"{key}:{expires}".encode(), hashlib.sha256
        ).hexdigest()
        return f"{ISSUER}/sandbox/media/{key}?" + urlencode(
            {"expires": expires, "signature": signature}
        )


settings = Settings(
    _env_file=None,
    environment="test",
    google_admin_client_id=CLIENT_ID,
    admin_email=("sandbox-admin@example.test",),
    google_client_id="sandbox-mobile",
    jwt_secret=SecretStr("sandbox-access-signing-value-" * 2),
)
if not (make_url(settings.database_url).database or "").startswith("chwytak_sprint3_tests_"):
    raise RuntimeError(
        "ADMIN SANDBOX requires a separate database whose name starts with chwytak_sprint3_tests_"
    )
app = create_app(settings)
app.dependency_overrides[get_google_verifier] = SandboxVerifier
app.dependency_overrides[get_object_store] = SandboxStore


@app.get("/.well-known/openid-configuration")
async def configuration() -> dict[str, object]:
    return {
        "issuer": ISSUER,
        "authorization_endpoint": ISSUER + "/sandbox/authorize",
        "token_endpoint": ISSUER + "/sandbox/token",
        "jwks_uri": ISSUER + "/sandbox/jwks",
        "response_types_supported": ["code"],
        "subject_types_supported": ["public"],
        "id_token_signing_alg_values_supported": ["RS256"],
        "token_endpoint_auth_methods_supported": ["client_secret_basic", "client_secret_post"],
    }


@app.get("/sandbox/jwks")
async def jwks() -> dict[str, object]:
    key = jwt.algorithms.RSAAlgorithm.to_jwk(_PRIVATE_KEY.public_key(), as_dict=True)
    key.update(kid="sandbox", use="sig", alg="RS256")
    return {"keys": [key]}


@app.get("/sandbox/authorize")
async def authorize(request: Request) -> HTMLResponse:
    params = request.query_params
    if params.get("redirect_uri") != CALLBACK or params.get("client_id") != CLIENT_ID:
        raise HTTPException(400)
    fields = "".join(
        f'<input type="hidden" name="{key}" value="{html.escape(params.get(key, ""), quote=True)}">'
        for key in ("state", "nonce", "redirect_uri")
    )
    return HTMLResponse(
        '<html lang="pl"><meta charset="utf-8"><title>Lokalny dostawca testowy</title>'
        "<body><h1>Lokalne logowanie testowe</h1><p>Osobna baza testowa; bez Google i R2.</p>"
        '<form method="post">'
        + fields
        + '<button name="account" value="sandbox-admin">Administrator testowy</button> '
        '<button name="account" value="sandbox-user">Konto bez uprawnień</button>'
        "</form></body></html>"
    )


@app.post("/sandbox/authorize")
async def consent(request: Request) -> RedirectResponse:
    form = await request.form()
    if form.get("redirect_uri") != CALLBACK or form.get("account") not in {
        "sandbox-admin",
        "sandbox-user",
    }:
        raise HTTPException(400)
    code = secrets.token_urlsafe(24)
    _codes[code] = {"sub": str(form["account"]), "nonce": str(form["nonce"])}
    return RedirectResponse(
        CALLBACK + "?" + urlencode({"code": code, "state": form["state"]}), status_code=302
    )


@app.post("/sandbox/token")
async def token(request: Request) -> dict[str, object]:
    form = await request.form()
    expected = "Basic " + base64.b64encode(f"{CLIENT_ID}:{CLIENT_VALUE}".encode()).decode()
    authenticated = hmac.compare_digest(request.headers.get("authorization", ""), expected) or (
        form.get("client_id") == CLIENT_ID and form.get("client_secret") == CLIENT_VALUE
    )
    claims = _codes.pop(str(form.get("code", "")), None)
    if not authenticated or claims is None:
        raise HTTPException(401)
    now = int(datetime.now(UTC).timestamp())
    value = jwt.encode(
        {
            "iss": ISSUER,
            "aud": CLIENT_ID,
            "iat": now,
            "exp": now + 3600,
            "email": claims["sub"] + "@example.test",
            "email_verified": True,
            "hd": "example.test",
            "name": claims["sub"],
            **claims,
        },
        _PRIVATE_KEY,
        algorithm="RS256",
        headers={"kid": "sandbox"},
    )
    return {
        "access_token": "fixture-access-value",
        "id_token": value,
        "token_type": "Bearer",
        "expires_in": 3600,
    }


@app.get("/sandbox/media/{key:path}")
async def media(key: str, expires: int, signature: str) -> Response:
    expected = hmac.new(_MEDIA_SIGNING_KEY, f"{key}:{expires}".encode(), hashlib.sha256).hexdigest()
    if expires < time.time() or not hmac.compare_digest(signature, expected) or key not in _objects:
        raise HTTPException(403)
    value, content_type = _objects[key]
    return Response(value, media_type=content_type, headers={"Cache-Control": "no-store"})


if __name__ == "__main__":
    uvicorn.run(app, host="127.0.0.1", port=8011, access_log=False)
