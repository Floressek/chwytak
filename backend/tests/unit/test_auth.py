import logging
from datetime import UTC, datetime, timedelta
from hashlib import sha256
from types import SimpleNamespace
from typing import Annotated
from unittest.mock import AsyncMock, MagicMock
from uuid import UUID, uuid4

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi import Depends
from fastapi.testclient import TestClient
from jwt.exceptions import PyJWKClientConnectionError
from pydantic import SecretStr, ValidationError

from app.api import admin
from app.api.deps import get_clock, get_session, require_mobile
from app.core.config import Settings
from app.domain.auth import Role
from app.infra.http.access_tokens import MobileAccessTokens
from app.main import create_app
from app.services.errors import AuthUnavailable

MOBILE = "android-server-client"
ADMIN = "admin-web-client"
SUBJECT = "google-subject"
ADMIN_EMAIL = "admin@gmail.com"
BASE = "/api/v1"


@pytest.fixture(scope="module")
def key():
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


@pytest.fixture
def auth_setup(monkeypatch, key):
    now = datetime.now(UTC).replace(microsecond=0)
    clock = SimpleNamespace(now=now)
    settings = Settings(
        database_url="postgresql://invalid/db",
        jwt_secret=SecretStr("example-test-signing-key-" * 2),
        google_client_id=MOBILE,
        google_admin_client_id=ADMIN,
        admin_email=(ADMIN_EMAIL,),
        access_token_ttl_seconds=10,
        _env_file=None,
    )
    app = create_app(settings)
    row = SimpleNamespace(id=uuid4(), google_subject=SUBJECT, role=Role.USER.value)
    session = MagicMock()
    session.execute = AsyncMock()
    session.commit = AsyncMock()
    session.scalars = AsyncMock(return_value=MagicMock(one=lambda: row))
    session.scalar = AsyncMock(return_value=None)
    app.dependency_overrides[get_session] = lambda: session
    app.dependency_overrides[get_clock] = lambda: lambda: clock.now
    monkeypatch.setattr(
        app.state.google_verifier._keys,
        "get_signing_key_from_jwt",
        MagicMock(return_value=SimpleNamespace(key=key.public_key())),
    )

    @app.get("/mobile-test")
    async def protected(user_id: Annotated[UUID, Depends(require_mobile)]) -> dict[str, str]:
        return {"user": str(user_id)}

    def google(**claims):
        return jwt.encode(
            {
                "sub": SUBJECT,
                "email": ADMIN_EMAIL,
                "email_verified": True,
                "iss": "https://accounts.google.com",
                "aud": MOBILE,
                "iat": now - timedelta(minutes=1),
                "exp": now + timedelta(minutes=5),
            }
            | claims,
            key,
            algorithm="RS256",
            headers={"kid": "test"},
        )

    with TestClient(app) as client:
        yield SimpleNamespace(
            client=client, app=app, session=session, row=row, clock=clock, google=google
        )


def test_mobile_auth_issues_short_access_and_stores_only_refresh_digest(auth_setup, caplog):
    caplog.set_level(logging.INFO, logger="app.services.auth")
    a = auth_setup
    google_token = a.google()
    response = a.client.post(f"{BASE}/auth/google", json={"id_token": google_token})
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"
    pair = response.json()
    assert pair["expires_in"] == 10
    refresh_row = a.session.add.call_args.args[0]
    assert refresh_row.token_digest == sha256(pair["refresh_token"].encode()).hexdigest()
    assert refresh_row.user_id == a.row.id
    a.session.commit.assert_awaited_once()
    assert f"Mobile session created user_id={a.row.id}" in caplog.text
    for credential in (google_token, pair["access_token"], pair["refresh_token"]):
        assert credential not in caplog.text
    headers = {"Authorization": f"Bearer {pair['access_token']}"}
    assert a.client.get("/mobile-test", headers=headers).json() == {"user": str(a.row.id)}
    a.clock.now += timedelta(seconds=10)
    assert a.client.get("/mobile-test", headers=headers).status_code == 401


@pytest.mark.parametrize(
    "claims",
    [
        {"aud": ADMIN},
        {"iss": "wrong-issuer"},
        {"exp": 1},
        {"sub": ""},
    ],
)
def test_login_checks_google_audience_issuer_expiry_and_subject(auth_setup, claims):
    a = auth_setup
    assert (
        a.client.post(f"{BASE}/auth/google", json={"id_token": a.google(**claims)}).status_code
        == 401
    )
    a.session.commit.assert_not_awaited()


def test_google_signature_is_required(auth_setup):
    a = auth_setup
    head, payload, signature = a.google().split(".")
    signature = ("A" if signature[0] != "A" else "B") + signature[1:]
    response = a.client.post(
        f"{BASE}/auth/google", json={"id_token": f"{head}.{payload}.{signature}"}
    )
    assert response.status_code == 401


def test_google_key_service_error_is_not_exposed(auth_setup, caplog):
    a = auth_setup
    a.app.state.google_verifier._keys.get_signing_key_from_jwt.side_effect = (
        PyJWKClientConnectionError("provider diagnostics")
    )
    response = a.client.post(f"{BASE}/auth/google", json={"id_token": a.google()})
    assert response.status_code == 503
    assert "provider diagnostics" not in response.text
    assert "provider diagnostics" not in caplog.text
    assert any(
        record.name == "app.services.auth" and record.levelno == logging.WARNING
        for record in caplog.records
    )
    a.session.commit.assert_not_awaited()


def test_failed_sign_in_commit_does_not_log_a_created_session(auth_setup, caplog):
    caplog.set_level(logging.INFO, logger="app.services.auth")
    a = auth_setup
    a.session.commit.side_effect = RuntimeError("database diagnostics")
    with pytest.raises(RuntimeError, match="database diagnostics"):
        a.client.post(f"{BASE}/auth/google", json={"id_token": a.google()})
    assert "Mobile session created" not in caplog.text


def test_admin_requires_panel_audience_and_configured_verified_email(auth_setup):
    a = auth_setup
    path = f"{BASE}/admin/me"
    with_panel = {"Authorization": "Bearer " + a.google(aud=ADMIN)}
    assert a.client.get(path).status_code == 401
    assert a.client.get(path, headers={"Authorization": "Bearer " + "a" * 8193}).status_code == 401
    a.session.scalar.return_value = a.row
    outside = {"Authorization": "Bearer " + a.google(aud=ADMIN, email="other@gmail.com")}
    a.row.role = Role.ADMIN.value
    assert a.client.get(path, headers=outside).status_code == 403
    a.row.role = Role.USER.value
    assert a.client.get(path, headers=with_panel).json() == {"id": str(a.row.id), "role": "admin"}
    assert a.client.get(path, headers={"Authorization": "Bearer " + a.google()}).status_code == 401
    assert a.client.get("/mobile-test", headers=with_panel).status_code == 401
    pair = a.client.post(f"{BASE}/auth/google", json={"id_token": a.google()}).json()
    assert (
        a.client.get(path, headers={"Authorization": f"Bearer {pair['access_token']}"}).status_code
        == 401
    )


def test_admin_router_protects_routes_without_endpoint_dependencies(auth_setup, monkeypatch):
    a = auth_setup
    monkeypatch.setattr(admin.router, "routes", [])

    @admin.router.get("/router-test")
    async def added_route():
        return {"ok": True}

    a.app.include_router(admin.router, prefix=BASE)
    path = f"{BASE}/admin/router-test"
    assert a.client.get(path).status_code == 401
    panel_headers = {"Authorization": "Bearer " + a.google(aud=ADMIN)}
    a.session.scalar.return_value = a.row
    outside = {"Authorization": "Bearer " + a.google(aud=ADMIN, email="other@gmail.com")}
    assert a.client.get(path, headers=outside).status_code == 403
    assert a.client.get(path, headers=panel_headers).json() == {"ok": True}
    mobile_headers = {"Authorization": "Bearer " + a.google()}
    assert a.client.get(path, headers=mobile_headers).status_code == 401


def test_admin_identity_is_checked_once_when_requested_by_the_endpoint(auth_setup):
    a = auth_setup
    a.row.role = Role.ADMIN.value
    a.session.scalar.return_value = a.row
    headers = {"Authorization": "Bearer " + a.google(aud=ADMIN)}
    assert a.client.get(f"{BASE}/admin/me", headers=headers).status_code == 200
    a.session.scalar.assert_awaited_once()
    a.app.state.google_verifier._keys.get_signing_key_from_jwt.assert_called_once()


def test_refresh_returns_replacement_and_logout_is_idempotent(auth_setup):
    a = auth_setup
    a.session.scalar.side_effect = [a.row.id, None]
    request = {"refresh_token": "previous-example"}
    first = a.client.post(f"{BASE}/auth/refresh", json=request)
    assert first.status_code == 200
    pair = first.json()
    assert pair["refresh_token"] != request["refresh_token"]
    assert a.client.post(f"{BASE}/auth/refresh", json=request).status_code == 401
    assert (
        a.client.post(
            f"{BASE}/auth/logout", json={"refresh_token": pair["refresh_token"]}
        ).status_code
        == 204
    )
    assert a.client.post(f"{BASE}/auth/logout", json=request).status_code == 204


def test_missing_google_configuration_and_unsafe_payload_fail_closed(auth_setup):
    a = auth_setup
    a.app.state.settings.google_client_id = None
    assert a.client.post(f"{BASE}/auth/google", json={"id_token": a.google()}).status_code == 503
    malformed = a.client.post(f"{BASE}/auth/google", json={"id_token": "sensitive" * 1024})
    assert malformed.status_code == 422
    assert "sensitive" not in malformed.text


@pytest.mark.parametrize("secret", [None, SecretStr("too-short")])
def test_access_tokens_require_a_signing_secret(secret):
    with pytest.raises(AuthUnavailable):
        MobileAccessTokens(secret).issue(uuid4(), datetime.now(UTC))


def test_google_client_ids_must_differ():
    with pytest.raises(ValidationError, match="audiences must differ"):
        Settings(
            database_url="postgresql://invalid/db",
            google_client_id=ADMIN,
            google_admin_client_id=ADMIN,
            _env_file=None,
        )


def test_first_allowed_panel_login_registers_identity_once_without_mobile_login(auth_setup):
    a = auth_setup
    headers = {"Authorization": "Bearer " + a.google(aud=ADMIN)}
    result = a.client.get(f"{BASE}/admin/me", headers=headers)
    assert result.json() == {"id": str(a.row.id), "role": "admin"}
    a.session.commit.assert_awaited_once()
    assert a.row.role == "user"
    a.session.scalar.return_value = a.row
    a.session.commit.reset_mock()
    assert a.client.get(f"{BASE}/admin/me", headers=headers).status_code == 200
    a.session.commit.assert_not_awaited()


@pytest.mark.parametrize(
    "claims",
    [
        {"email": None},
        {"email": ""},
        {"email_verified": False},
        {"email": "other@gmail.com"},
        {"email": "admin@gmail.com.attacker.test"},
        {"email": "admin+alias@gmail.com"},
        {"email": "admin@external.test"},
    ],
)
def test_unlisted_or_unverified_email_never_registers_even_with_an_admin_db_role(
    auth_setup, claims
):
    a = auth_setup
    a.row.role = Role.ADMIN.value
    a.session.scalar.return_value = a.row
    # Include a third-party address to verify email_verified alone cannot grant access.
    a.app.state.settings.admin_email = (ADMIN_EMAIL, "admin@external.test")
    headers = {"Authorization": "Bearer " + a.google(aud=ADMIN, **claims)}
    assert a.client.get(f"{BASE}/admin/me", headers=headers).status_code == 403
    a.session.execute.assert_not_awaited()
    a.session.scalar.assert_not_awaited()
    a.session.commit.assert_not_awaited()


@pytest.mark.parametrize("claims", [{"email_verified": "true"}, {"iss": "wrong"}, {"exp": 1}])
def test_invalid_panel_claims_never_reach_the_database(auth_setup, claims):
    a = auth_setup
    headers = {"Authorization": "Bearer " + a.google(aud=ADMIN, **claims)}
    assert a.client.get(f"{BASE}/admin/me", headers=headers).status_code == 401
    a.session.scalar.assert_not_awaited()
    a.session.commit.assert_not_awaited()


def test_both_configured_accounts_work_and_removal_revokes_access_on_next_request(auth_setup):
    a = auth_setup
    a.session.scalar.return_value = a.row
    a.app.state.settings.admin_email = (ADMIN_EMAIL, "second@workspace.test")
    first = {"Authorization": "Bearer " + a.google(aud=ADMIN, email="ADMIN@GMAIL.COM")}
    second = {
        "Authorization": "Bearer "
        + a.google(aud=ADMIN, email="second@workspace.test", hd="workspace.test", sub="second")
    }
    path = f"{BASE}/admin/me"
    assert a.client.get(path, headers=first).status_code == 200
    assert a.client.get(path, headers=second).status_code == 200
    a.app.state.settings.admin_email = ("second@workspace.test",)
    assert a.client.get(path, headers=first).status_code == 403
    assert a.client.get(path, headers=second).status_code == 200
    a.row.role = Role.ADMIN.value
    a.app.state.settings.admin_email = ()
    assert a.client.get(path, headers=second).status_code == 403
    a.session.commit.assert_not_awaited()


def test_unknown_panel_user_is_not_authorized_if_registration_commit_fails(auth_setup, caplog):
    a = auth_setup
    a.session.commit.side_effect = RuntimeError("database diagnostics")
    headers = {"Authorization": "Bearer " + a.google(aud=ADMIN)}
    with pytest.raises(RuntimeError, match="database diagnostics"):
        a.client.get(f"{BASE}/admin/me", headers=headers)
    assert "Panel identity registered" not in caplog.text
