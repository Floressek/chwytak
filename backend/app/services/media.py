"""Upload validation, temporary read access and transaction-safe compensation."""

import asyncio
import logging
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import BinaryIO, Protocol
from uuid import uuid4

from starlette.concurrency import run_in_threadpool

from app.domain.media import MediaAsset, MediaKind, MediaLink, detect_media_type

logger = logging.getLogger(__name__)


class UploadTooLarge(Exception):
    """The actual body exceeds an upload or request size limit."""


class UnsupportedMedia(Exception):
    """A file is not a supported format for the requested operation."""


class StorageUnavailable(Exception):
    """The private store could not complete an operation."""


class MediaWriteRejected(Exception):
    """The database rejected the transaction without committing its changes."""


class ObjectStore(Protocol):
    """Storage operations used by the application, without provider-specific types."""

    async def put(self, asset: MediaAsset, source: BinaryIO) -> None:
        """Save a file positioned at its start."""

    async def delete(self, key: str) -> None: ...

    async def sign(self, key: str, ttl: int) -> str:
        """Sign a read URL with a lifetime in seconds."""


class MediaRepository(Protocol):
    """Shared transaction for metadata and the object that references it."""

    async def add(self, asset: MediaAsset) -> None:
        """Stage metadata without flushing or committing the enclosing transaction."""

    async def commit(self) -> None:
        """Raise MediaWriteRejected for a confirmed database rejection."""

    async def rollback(self) -> None: ...


def _inspect(source: BinaryIO, kind: MediaKind, limit: int, now: datetime) -> MediaAsset:
    source.seek(0)
    header = source.read(min(4096, limit + 1))
    size = len(header)
    while size <= limit and (chunk := source.read(min(1024**2, limit + 1 - size))):
        size += len(chunk)
    if size > limit:
        raise UploadTooLarge
    content_type = detect_media_type(kind, header, size)
    if content_type is None:
        raise UnsupportedMedia
    source.seek(0)
    asset_id = uuid4()
    return MediaAsset(asset_id, f"{kind}/{asset_id.hex}", content_type, size, now)


@dataclass(slots=True)
class MediaService:
    """Keep provider details out of use cases and coordinate their media writes."""

    store: ObjectStore
    repository: MediaRepository
    image_limit: int
    recording_limit: int
    url_ttl: int
    clock: Callable[[], datetime]

    async def save(
        self, kind: MediaKind, source: BinaryIO, attach: Callable[[MediaAsset], Awaitable[None]]
    ) -> MediaAsset:
        """Run attach in the metadata transaction; remove the object on confirmed rollback."""
        limit = self.image_limit if kind is MediaKind.IMAGE else self.recording_limit
        try:
            asset = await run_in_threadpool(_inspect, source, kind, limit, self.clock())
        except (UploadTooLarge, UnsupportedMedia) as exc:
            logger.info("Media upload rejected kind=%s error_type=%s", kind, type(exc).__name__)
            raise
        try:
            await self.store.put(asset, source)
        except StorageUnavailable as exc:
            logger.warning("Media upload failed id=%s error_type=%s", asset.id, type(exc).__name__)
            raise
        try:
            await self.repository.add(asset)
            await attach(asset)
        except (Exception, asyncio.CancelledError) as exc:
            logger.warning(
                "Media attachment aborted id=%s error_type=%s", asset.id, type(exc).__name__
            )
            await self._compensate(asset)
            raise

        # A connection failure during COMMIT can leave its outcome unknown; never delete then.
        try:
            await self.repository.commit()
        except MediaWriteRejected as exc:
            logger.warning("Media write rejected id=%s error_type=%s", asset.id, type(exc).__name__)
            await self._compensate(asset)
            raise
        except (Exception, asyncio.CancelledError) as exc:
            logger.error(
                "Unknown commit outcome for media id=%s error_type=%s", asset.id, type(exc).__name__
            )
            raise
        logger.info("Media saved id=%s kind=%s size_bytes=%s", asset.id, kind, asset.size_bytes)
        return asset

    async def _compensate(self, asset: MediaAsset) -> None:
        try:
            await self.repository.rollback()
            await self.store.delete(asset.object_key)
        except Exception as exc:
            logger.error(
                "Media compensation failed for id=%s error_type=%s", asset.id, type(exc).__name__
            )
        else:
            logger.info("Unreferenced media removed id=%s", asset.id)

    async def read_link(self, asset: MediaAsset) -> MediaLink:
        """Issue a bearer URL only after the caller has checked access."""
        expires_at = self.clock() + timedelta(seconds=self.url_ttl)
        try:
            url = await self.store.sign(asset.object_key, self.url_ttl)
        except StorageUnavailable as exc:
            logger.warning("Media signing failed id=%s error_type=%s", asset.id, type(exc).__name__)
            raise
        logger.debug("Media read link issued id=%s ttl_seconds=%s", asset.id, self.url_ttl)
        return MediaLink(url, expires_at)
