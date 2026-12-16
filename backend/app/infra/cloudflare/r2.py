"""Cloudflare R2 implementation of the private S3-compatible object store."""

from functools import cached_property
from typing import BinaryIO, Literal, Protocol

import boto3  # type: ignore[import-untyped]
from botocore.config import Config  # type: ignore[import-untyped]
from botocore.exceptions import BotoCoreError, ClientError  # type: ignore[import-untyped]
from starlette.concurrency import run_in_threadpool

from app.core.config import Settings
from app.domain.media import MediaAsset
from app.services.errors import StorageUnavailable


class S3Client(Protocol):
    """Only the synchronous SDK operations exposed by this adapter."""

    def put_object(
        self, *, Bucket: str, Key: str, Body: BinaryIO, ContentLength: int, ContentType: str
    ) -> object: ...

    def delete_object(self, *, Bucket: str, Key: str) -> object: ...

    def generate_presigned_url(
        self, method: Literal["get_object"], *, Params: dict[str, str], ExpiresIn: int
    ) -> str: ...


class R2Store:
    """Defer SDK construction and all synchronous SDK calls to a worker thread."""

    def __init__(self, settings: Settings, client: S3Client | None = None) -> None:
        self._settings = settings
        self._client_override = client

    @cached_property
    def _client(self) -> S3Client:
        """Build the boto3 client on first use; missing credentials raise StorageUnavailable."""
        if self._client_override is not None:
            return self._client_override
        settings = self._settings
        if not (
            settings.r2_account_id and settings.r2_access_key_id and settings.r2_secret_access_key
        ):
            raise StorageUnavailable
        config = Config(
            signature_version="s3v4",
            connect_timeout=5,
            read_timeout=30,
            retries={"mode": "standard", "total_max_attempts": 2},
            request_checksum_calculation="when_required",
            response_checksum_validation="when_required",
        )
        client: S3Client = boto3.client(
            "s3",
            endpoint_url=f"https://{settings.r2_account_id}.r2.cloudflarestorage.com",
            region_name="auto",
            config=config,
            aws_access_key_id=settings.r2_access_key_id.get_secret_value(),
            aws_secret_access_key=settings.r2_secret_access_key.get_secret_value(),
        )
        return client

    def _bucket(self) -> str:
        if not self._settings.r2_bucket:
            raise StorageUnavailable
        return self._settings.r2_bucket

    async def put(self, asset: MediaAsset, source: BinaryIO) -> None:
        """The caller must supply validated metadata and a rewound stream."""
        await run_in_threadpool(self._put, asset, source)

    def _put(self, asset: MediaAsset, source: BinaryIO) -> None:
        try:
            bucket = self._bucket()
            self._client.put_object(
                Bucket=bucket,
                Key=asset.object_key,
                Body=source,
                ContentLength=asset.size_bytes,
                ContentType=asset.content_type,
            )
        except (BotoCoreError, ClientError):
            raise StorageUnavailable from None

    async def delete(self, key: str) -> None:
        """Remove an object; SDK failures raise StorageUnavailable."""
        await run_in_threadpool(self._delete, key)

    def _delete(self, key: str) -> None:
        try:
            bucket = self._bucket()
            self._client.delete_object(Bucket=bucket, Key=key)
        except (BotoCoreError, ClientError):
            raise StorageUnavailable from None

    async def sign(self, key: str, ttl: int) -> str:
        """Use the private S3 endpoint; ttl is in seconds."""
        return await run_in_threadpool(self._sign, key, ttl)

    def _sign(self, key: str, ttl: int) -> str:
        try:
            bucket = self._bucket()
            return self._client.generate_presigned_url(
                "get_object", Params={"Bucket": bucket, "Key": key}, ExpiresIn=ttl
            )
        except (BotoCoreError, ClientError):
            raise StorageUnavailable from None
