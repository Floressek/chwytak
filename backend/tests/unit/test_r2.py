import threading
from datetime import UTC, datetime
from io import BytesIO
from types import SimpleNamespace
from unittest.mock import MagicMock
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

import pytest
from botocore.exceptions import ClientError, EndpointConnectionError
from pydantic import SecretStr, ValidationError

from app.core.config import Settings
from app.domain.media import MediaAsset, MediaType
from app.infra.cloudflare.r2 import R2Store
from app.services.errors import StorageUnavailable


@pytest.fixture
def r2_settings():
    return Settings(
        database_url="postgresql://invalid/db",
        r2_account_id="0" * 32,
        r2_bucket="private-media",
        r2_access_key_id=SecretStr("example-access-key"),
        r2_secret_access_key=SecretStr("example-secret-key"),
        _env_file=None,
    )


@pytest.fixture
def asset():
    asset_id = uuid4()
    return MediaAsset(
        asset_id, f"image/{asset_id.hex}", MediaType.JPEG, 3, datetime(2026, 12, 5, tzinfo=UTC)
    )


@pytest.fixture
def client():
    return SimpleNamespace(
        put_object=MagicMock(),
        delete_object=MagicMock(),
        generate_presigned_url=MagicMock(return_value="https://example.invalid/signed"),
    )


async def test_r2_upload_uses_validated_metadata_and_runs_off_the_event_loop(
    r2_settings, asset, client
):
    event_loop_thread = threading.get_ident()
    source = BytesIO(b"\xff\xd8\xff")

    def put(**kwargs):
        assert threading.get_ident() != event_loop_thread
        assert kwargs == {
            "Bucket": "private-media",
            "Key": asset.object_key,
            "Body": source,
            "ContentLength": 3,
            "ContentType": "image/jpeg",
        }

    client.put_object.side_effect = put
    await R2Store(r2_settings, client).put(asset, source)
    client.put_object.assert_called_once()


async def test_r2_delete_and_sign_use_only_the_private_bucket(r2_settings, asset, client):
    store = R2Store(r2_settings, client)
    event_loop_thread = threading.get_ident()

    def sign(*args, **kwargs):
        assert threading.get_ident() != event_loop_thread
        return "https://example.invalid/signed"

    client.generate_presigned_url.side_effect = sign
    await store.delete(asset.object_key)
    client.delete_object.assert_called_once_with(Bucket="private-media", Key=asset.object_key)
    assert await store.sign(asset.object_key, 120) == "https://example.invalid/signed"
    client.generate_presigned_url.assert_called_once_with(
        "get_object",
        Params={"Bucket": "private-media", "Key": asset.object_key},
        ExpiresIn=120,
    )


async def test_r2_client_uses_explicit_credentials_and_compatible_sdk_options(
    r2_settings, asset, client, monkeypatch
):
    factory = MagicMock(return_value=client)
    monkeypatch.setattr("app.infra.cloudflare.r2.boto3.client", factory)
    store = R2Store(r2_settings)
    await store.sign(asset.object_key, 300)
    await store.sign(asset.object_key, 300)
    factory.assert_called_once()
    args, kwargs = factory.call_args
    assert args == ("s3",)
    assert kwargs["endpoint_url"] == f"https://{'0' * 32}.r2.cloudflarestorage.com"
    assert kwargs["region_name"] == "auto"
    assert kwargs["aws_access_key_id"] == "example-access-key"
    assert kwargs["aws_secret_access_key"] == r2_settings.r2_secret_access_key.get_secret_value()
    config = kwargs["config"]
    assert config.signature_version == "s3v4"
    assert config.connect_timeout == 5
    assert config.read_timeout == 30
    assert config.retries["total_max_attempts"] == 2
    assert config.request_checksum_calculation == "when_required"
    assert config.response_checksum_validation == "when_required"


async def test_real_sdk_signs_a_time_limited_get_locally_without_network(
    r2_settings, asset, monkeypatch
):
    send = MagicMock(side_effect=AssertionError("Unit tests must not use the network"))
    monkeypatch.setattr("botocore.httpsession.URLLib3Session.send", send)
    store = R2Store(r2_settings)
    url = urlsplit(await store.sign(asset.object_key, 300))
    query = parse_qs(url.query)
    assert url.scheme == "https"
    assert url.hostname == f"{'0' * 32}.r2.cloudflarestorage.com"
    assert url.path == f"/private-media/{asset.object_key}"
    assert query["X-Amz-Expires"] == ["300"]
    assert query["X-Amz-Algorithm"] == ["AWS4-HMAC-SHA256"]
    assert query["X-Amz-Signature"]
    assert "example-secret-key" not in url.query
    send.assert_not_called()


@pytest.mark.parametrize("operation", ["put", "delete", "sign"])
@pytest.mark.parametrize("failure", ["provider", "connection"])
async def test_r2_errors_do_not_expose_provider_details(
    r2_settings, asset, client, operation, failure, caplog
):
    if failure == "provider":
        error = ClientError(
            {"Error": {"Code": "AccessDenied", "Message": "private-provider-diagnostics"}},
            "S3Operation",
        )
    else:
        error = EndpointConnectionError(endpoint_url="https://private-provider-diagnostics")
    method = {"put": "put_object", "delete": "delete_object", "sign": "generate_presigned_url"}
    getattr(client, method[operation]).side_effect = error
    store = R2Store(r2_settings, client)
    with pytest.raises(StorageUnavailable) as caught:
        if operation == "put":
            await store.put(asset, BytesIO(b"\xff\xd8\xff"))
        elif operation == "delete":
            await store.delete(asset.object_key)
        else:
            await store.sign(asset.object_key, 300)
    assert str(caught.value) == ""
    assert "private-provider-diagnostics" not in caplog.text


@pytest.mark.parametrize(
    "field", ["r2_account_id", "r2_access_key_id", "r2_secret_access_key", "r2_bucket"]
)
async def test_incomplete_r2_configuration_fails_before_sdk_construction(
    r2_settings, asset, field, monkeypatch
):
    setattr(r2_settings, field, None)
    factory = MagicMock()
    monkeypatch.setattr("app.infra.cloudflare.r2.boto3.client", factory)
    with pytest.raises(StorageUnavailable):
        await R2Store(r2_settings).sign(asset.object_key, 300)
    factory.assert_not_called()


@pytest.mark.parametrize(
    ("field", "value"),
    [
        ("r2_account_id", "invalid"),
        ("r2_url_ttl_seconds", 0),
        ("r2_url_ttl_seconds", 3601),
        ("image_upload_max_bytes", 0),
        ("recording_upload_max_bytes", 5_000_000_001),
    ],
)
def test_invalid_media_configuration_is_rejected(field, value):
    with pytest.raises(ValidationError):
        Settings(database_url="postgresql://invalid/db", _env_file=None, **{field: value})
