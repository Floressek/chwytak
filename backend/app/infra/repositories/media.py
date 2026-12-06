"""SQL model and transaction adapter for private object metadata."""

from datetime import datetime
from uuid import UUID

from sqlalchemy import BigInteger, CheckConstraint, DateTime, String
from sqlalchemy.exc import DataError, DBAPIError, IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped, mapped_column

from app.domain.media import MediaAsset, MediaType
from app.infra.db import Base
from app.services.errors import MediaWriteRejected


class MediaRow(Base):
    """Store a durable object reference, not its signed URL."""

    __tablename__ = "media_assets"
    __table_args__ = (
        CheckConstraint("size_bytes > 0", name="positive_size"),
        CheckConstraint(
            "content_type IN ('image/jpeg','image/png','video/mp4')", name="valid_type"
        ),
    )

    id: Mapped[UUID] = mapped_column(primary_key=True)
    object_key: Mapped[str] = mapped_column(String(100), unique=True)
    content_type: Mapped[str] = mapped_column(String(20))
    size_bytes: Mapped[int] = mapped_column(BigInteger)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))

    def to_asset(self) -> MediaAsset:
        """Map to the domain metadata used by services and the object store."""
        return MediaAsset(
            self.id, self.object_key, MediaType(self.content_type), self.size_bytes, self.created_at
        )


class SqlMediaRepository:
    """Allow enclosing use cases to share one database transaction with the media write."""

    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def add(self, asset: MediaAsset) -> None:
        """Stage metadata so the service can commit it with its reference."""
        self._session.add(
            MediaRow(
                id=asset.id,
                object_key=asset.object_key,
                content_type=asset.content_type.value,
                size_bytes=asset.size_bytes,
                created_at=asset.created_at,
            )
        )

    async def commit(self) -> None:
        """Report rejected writes without exposing database diagnostics."""
        try:
            await self._session.commit()
        except DBAPIError as exc:
            # asyncpg exposes some data errors only through PostgreSQL's SQLSTATE.
            sqlstate = getattr(exc.orig, "sqlstate", None)
            if isinstance(exc, (DataError, IntegrityError)) or (
                isinstance(sqlstate, str) and sqlstate.startswith(("22", "23"))
            ):
                raise MediaWriteRejected from None
            raise

    async def rollback(self) -> None:
        """Discard staged changes and return the connection to the pool."""
        await self._session.rollback()
