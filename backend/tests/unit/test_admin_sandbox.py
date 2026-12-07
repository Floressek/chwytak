import importlib
from datetime import UTC, datetime, timedelta
from io import BytesIO
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

import jwt
import pytest
from fastapi.testclient import TestClient

from app.domain.auth import GoogleIdentity
from app.domain.media import MediaAsset, MediaType
from app.services.errors import InvalidCredentials


@pytest.fixture
def sandbox(monkeypatch):
    monkeypatch.setenv(
        "DATABASE_URL", "postgresql+asyncpg://unit:unit@127.0.0.1:1/chwytak_sprint3_tests_unit"
    )
    module = importlib.import_module("tests.support.admin_sandbox")
    module._objects.clear()
    module._codes.clear()
    return module


async def test_browser_sandbox_verifier_implements_the_google_identity_contract(sandbox):
    now = datetime.now(UTC)
    token = jwt.encode(
        {
            "sub": "sandbox-admin",
            "iss": sandbox.ISSUER,
            "aud": sandbox.CLIENT_ID,
            "iat": now,
            "exp": now + timedelta(minutes=5),
        },
        sandbox._PRIVATE_KEY,
        algorithm="RS256",
    )
    assert await sandbox.SandboxVerifier().verify(token, sandbox.CLIENT_ID) == GoogleIdentity(
        "sandbox-admin", None
    )
    with pytest.raises(InvalidCredentials):
        await sandbox.SandboxVerifier().verify(token, "other-client")


async def test_browser_sandbox_store_uses_expiring_loopback_urls_and_never_r2(sandbox):
    store = sandbox.SandboxStore()
    asset = MediaAsset(uuid4(), "image/example", MediaType.PNG, 5, datetime.now(UTC))
    await store.put(asset, BytesIO(b"image"))
    url = await store.sign(asset.object_key, 300)
    assert url.startswith(sandbox.ISSUER + "/sandbox/media/")
    # Leave lifespan closed: unit tests must never start the real PostgreSQL harness.
    client = TestClient(sandbox.app)
    assert client.get(url).content == b"image"
    assert client.get(url + "invalid").status_code == 403
    await store.delete(asset.object_key)
    assert client.get(url).status_code == 403
    client.close()


def test_browser_sandbox_oidc_returns_nonce_bound_signed_tokens(sandbox):
    client = TestClient(sandbox.app)
    assert client.get("/.well-known/openid-configuration").json()["issuer"] == sandbox.ISSUER
    assert client.get("/sandbox/jwks").json()["keys"][0]["kid"] == "sandbox"
    assert (
        client.get(
            "/sandbox/authorize",
            params={"redirect_uri": "https://untrusted.example", "client_id": sandbox.CLIENT_ID},
        ).status_code
        == 400
    )
    result = client.post(
        "/sandbox/authorize",
        data={
            "redirect_uri": sandbox.CALLBACK,
            "state": "fixture-state",
            "nonce": "fixture-nonce",
            "account": "sandbox-admin",
        },
        follow_redirects=False,
    )
    code = parse_qs(urlsplit(result.headers["location"]).query)["code"][0]
    result = client.post(
        "/sandbox/token", data={"code": code}, auth=(sandbox.CLIENT_ID, sandbox.CLIENT_VALUE)
    )
    assert result.status_code == 200
    claims = jwt.decode(
        result.json()["id_token"],
        sandbox._PRIVATE_KEY.public_key(),
        algorithms=["RS256"],
        audience=sandbox.CLIENT_ID,
        issuer=sandbox.ISSUER,
    )
    assert claims["nonce"] == "fixture-nonce"
    assert claims["sub"] == "sandbox-admin"
    assert (
        client.post(
            "/sandbox/token", data={"code": code}, auth=(sandbox.CLIENT_ID, sandbox.CLIENT_VALUE)
        ).status_code
        == 401
    )
    client.close()
