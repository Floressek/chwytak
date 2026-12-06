import asyncio
import logging
from datetime import UTC, datetime, timedelta
from io import BytesIO
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock
from uuid import uuid4

import pytest
from sqlalchemy.exc import DataError, DBAPIError, IntegrityError, OperationalError

from app.domain.media import MediaAsset, MediaKind, MediaType, detect_media_type
from app.infra.repositories.media import MediaRow, SqlMediaRepository
from app.services.errors import (
    MediaWriteRejected,
    StorageUnavailable,
    UnsupportedMedia,
    UploadTooLarge,
)
from app.services.media import MediaService

JPEG = b"\xff\xd8\xff" + b"image bytes"
PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + b"image bytes"
MP4 = b"\x00\x00\x00\x14ftypisom\x00\x00\x00\x00mp42"
NOW = datetime(2026, 12, 5, tzinfo=UTC)


@pytest.mark.parametrize(
    ("kind", "body", "expected"),
    [
        (MediaKind.IMAGE, JPEG, MediaType.JPEG),
        (MediaKind.IMAGE, PNG, MediaType.PNG),
        (MediaKind.RECORDING, MP4, MediaType.MP4),
        (MediaKind.RECORDING, MP4[:8] + b"none" + MP4[12:], MediaType.MP4),
        (MediaKind.IMAGE, MP4, None),
        (MediaKind.RECORDING, JPEG, None),
        (MediaKind.IMAGE, b"", None),
        (MediaKind.IMAGE, b"<svg></svg>", None),
        (MediaKind.IMAGE, PNG[:8], None),
        (MediaKind.RECORDING, b"", None),
        (MediaKind.RECORDING, MP4[:8] + b"none" + MP4[12:16] + b"none", None),
        (MediaKind.RECORDING, b"\x00\x00\x00\x0c" + MP4[4:], None),
        (MediaKind.RECORDING, b"\x00\x00\x00\x18" + MP4[4:], None),
        (MediaKind.RECORDING, b"\x00\x00\x00\x13" + MP4[4:], None),
        (MediaKind.RECORDING, MP4[:10], None),
    ],
)
def test_format_detection_uses_container_signatures(kind, body, expected):
    assert detect_media_type(kind, body, len(body)) is expected


def test_mp4_box_cannot_extend_past_the_actual_file_size():
    assert detect_media_type(MediaKind.RECORDING, MP4, len(MP4) - 1) is None


@pytest.fixture
def media():
    store = SimpleNamespace(put=AsyncMock(), delete=AsyncMock(), sign=AsyncMock())
    repository = SimpleNamespace(add=AsyncMock(), commit=AsyncMock(), rollback=AsyncMock())
    service = MediaService(store, repository, 8192, 16384, 300, lambda: NOW)
    return SimpleNamespace(service=service, store=store, repository=repository)


@pytest.mark.parametrize(
    ("kind", "body", "content_type", "limit"),
    [
        (MediaKind.IMAGE, JPEG, MediaType.JPEG, 8192),
        (MediaKind.IMAGE, PNG, MediaType.PNG, 8192),
        (MediaKind.RECORDING, MP4, MediaType.MP4, 16384),
    ],
)
async def test_upload_returns_saved_asset_after_attachment_and_commit(
    media, kind, body, content_type, limit, caplog
):
    caplog.set_level(logging.INFO, logger="app.services.media")
    source = BytesIO(body + b"\x00" * (limit - len(body)))
    source.seek(5)
    events = []

    async def put(asset, stream):
        assert stream.read() == source.getvalue()
        assert asset.content_type is content_type
        assert asset.size_bytes == limit
        assert asset.created_at == NOW
        assert asset.object_key == f"{kind}/{asset.id.hex}"
        events.append("put")

    async def attach(asset: MediaAsset) -> None:
        media.repository.add.assert_awaited_once_with(asset)
        media.repository.commit.assert_not_awaited()
        assert "Media saved" not in caplog.text
        events.append("attach")

    media.store.put.side_effect = put
    media.repository.commit.side_effect = lambda: events.append("commit")
    result = await media.service.save(kind, source, attach)
    assert result is media.repository.add.call_args.args[0]
    assert events == ["put", "attach", "commit"]
    assert f"Media saved id={result.id}" in caplog.text
    media.store.delete.assert_not_awaited()


@pytest.mark.parametrize("kind", [MediaKind.IMAGE, MediaKind.RECORDING])
async def test_oversized_upload_is_rejected_before_storage_or_attachment(media, kind):
    body = JPEG if kind is MediaKind.IMAGE else MP4
    limit = media.service.image_limit if kind is MediaKind.IMAGE else media.service.recording_limit
    attach = AsyncMock()
    with pytest.raises(UploadTooLarge):
        await media.service.save(kind, BytesIO(body + b"\x00" * (limit + 1)), attach)
    media.store.put.assert_not_awaited()
    media.repository.add.assert_not_awaited()
    attach.assert_not_awaited()


async def test_unsupported_upload_never_reaches_storage(media):
    with pytest.raises(UnsupportedMedia):
        await media.service.save(MediaKind.IMAGE, BytesIO(b"not an image"), AsyncMock())
    media.store.put.assert_not_awaited()


async def test_storage_failure_does_not_create_metadata(media, caplog):
    error = StorageUnavailable("private-provider-diagnostics")
    media.store.put.side_effect = error
    with pytest.raises(StorageUnavailable) as caught:
        await media.service.save(MediaKind.IMAGE, BytesIO(JPEG), AsyncMock())
    assert caught.value is error
    media.repository.add.assert_not_awaited()
    media.repository.commit.assert_not_awaited()
    asset = media.store.put.call_args.args[0]
    assert str(asset.id) in caplog.text
    assert "private-provider-diagnostics" not in caplog.text
    assert "Media saved" not in caplog.text


@pytest.mark.parametrize("stage", ["add", "attach"])
@pytest.mark.parametrize("error_type", [RuntimeError, asyncio.CancelledError])
async def test_failed_attachment_rolls_back_before_deleting_object(media, stage, error_type):
    events = []
    attach = AsyncMock()
    operation = attach if stage == "attach" else getattr(media.repository, stage)
    operation.side_effect = error_type
    media.repository.rollback.side_effect = lambda: events.append("rollback")
    media.store.delete.side_effect = lambda key: events.append("delete")
    with pytest.raises(error_type):
        await media.service.save(MediaKind.IMAGE, BytesIO(JPEG), attach)
    assert events == ["rollback", "delete"]
    asset = media.store.put.call_args.args[0]
    media.store.delete.assert_awaited_once_with(asset.object_key)
    media.repository.commit.assert_not_awaited()


@pytest.mark.parametrize("stage", ["rollback", "delete"])
async def test_compensation_failure_preserves_original_error(media, stage, caplog):
    attach = AsyncMock(side_effect=ValueError("attachment failed"))
    operation = media.repository.rollback if stage == "rollback" else media.store.delete
    operation.side_effect = RuntimeError("provider diagnostics")
    with pytest.raises(ValueError, match="attachment failed"):
        await media.service.save(MediaKind.IMAGE, BytesIO(JPEG), attach)
    if stage == "rollback":
        media.store.delete.assert_not_awaited()
    assert "Media compensation failed" in caplog.text
    assert "provider diagnostics" not in caplog.text


async def test_rejected_commit_rolls_back_before_deleting_the_uploaded_object(media, caplog):
    events = []
    error = MediaWriteRejected("private database diagnostics")
    media.repository.commit.side_effect = error
    media.repository.rollback.side_effect = lambda: events.append("rollback")
    media.store.delete.side_effect = lambda key: events.append("delete")
    with pytest.raises(MediaWriteRejected) as caught:
        await media.service.save(MediaKind.IMAGE, BytesIO(JPEG), AsyncMock(return_value=None))
    assert caught.value is error
    assert events == ["rollback", "delete"]
    asset = media.store.put.call_args.args[0]
    media.store.delete.assert_awaited_once_with(asset.object_key)
    assert "private database diagnostics" not in caplog.text
    assert "Media saved" not in caplog.text


@pytest.mark.parametrize("error_type", [RuntimeError, asyncio.CancelledError])
async def test_unknown_commit_outcome_never_deletes_a_potentially_referenced_object(
    media, error_type, caplog
):
    caplog.set_level(logging.INFO, logger="app.services.media")
    media.repository.commit.side_effect = error_type
    with pytest.raises(error_type):
        await media.service.save(MediaKind.IMAGE, BytesIO(JPEG), AsyncMock())
    media.store.delete.assert_not_awaited()
    assert "Unknown commit outcome" in caplog.text
    assert "Media saved" not in caplog.text


async def test_read_link_is_temporary_and_never_saved_to_metadata(media, caplog):
    caplog.set_level(logging.DEBUG, logger="app.services.media")
    asset = MediaAsset(uuid4(), "image/example", MediaType.JPEG, len(JPEG), NOW)
    media.store.sign.return_value = (
        "https://example.invalid/signed?signature=example-private-signature"
    )
    link = await media.service.read_link(asset)
    assert link.url == media.store.sign.return_value
    assert link.expires_at == NOW + timedelta(seconds=300)
    media.store.sign.assert_awaited_once_with(asset.object_key, 300)
    media.repository.add.assert_not_awaited()
    media.repository.commit.assert_not_awaited()
    assert str(asset.id) in caplog.text
    assert link.url not in caplog.text
    assert "example-private-signature" not in caplog.text


async def test_signing_failure_is_reported_without_exposing_provider_details(media, caplog):
    asset = MediaAsset(uuid4(), "image/example", MediaType.JPEG, len(JPEG), NOW)
    error = StorageUnavailable("private-provider-diagnostics")
    media.store.sign.side_effect = error
    with pytest.raises(StorageUnavailable) as caught:
        await media.service.read_link(asset)
    assert caught.value is error
    assert str(asset.id) in caplog.text
    assert "private-provider-diagnostics" not in caplog.text
    media.repository.commit.assert_not_awaited()


async def test_media_repository_stages_metadata_in_the_callers_transaction():
    session = MagicMock(commit=AsyncMock(), rollback=AsyncMock())
    repository = SqlMediaRepository(session)
    asset = MediaAsset(uuid4(), "image/example", MediaType.JPEG, len(JPEG), NOW)
    await repository.add(asset)
    row = session.add.call_args.args[0]
    assert isinstance(row, MediaRow)
    assert row.to_asset() == asset
    session.commit.assert_not_awaited()
    session.flush.assert_not_called()
    await repository.commit()
    await repository.rollback()
    session.flush.assert_not_called()
    session.commit.assert_awaited_once()
    session.rollback.assert_awaited_once()


@pytest.mark.parametrize("error_type", [IntegrityError, DataError])
async def test_media_repository_reports_rejected_commits_without_database_details(error_type):
    session = MagicMock(commit=AsyncMock(side_effect=error_type("private query", {}, Exception())))
    with pytest.raises(MediaWriteRejected) as caught:
        await SqlMediaRepository(session).commit()
    assert str(caught.value) == ""
    assert caught.value.__suppress_context__


@pytest.mark.parametrize("sqlstate", ["22001", "23514"])
async def test_media_repository_recognizes_asyncpg_rejections_by_sqlstate(sqlstate):
    error = DBAPIError("private query", {}, SimpleNamespace(sqlstate=sqlstate))
    session = MagicMock(commit=AsyncMock(side_effect=error))
    with pytest.raises(MediaWriteRejected):
        await SqlMediaRepository(session).commit()


@pytest.mark.parametrize("sqlstate", [None, "08006"])
async def test_media_repository_preserves_uncertain_connection_failures(sqlstate):
    error = OperationalError(
        "private query", {}, SimpleNamespace(sqlstate=sqlstate), connection_invalidated=True
    )
    session = MagicMock(commit=AsyncMock(side_effect=error))
    with pytest.raises(OperationalError) as caught:
        await SqlMediaRepository(session).commit()
    assert caught.value is error
