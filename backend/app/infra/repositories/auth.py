"""PostgreSQL persistence for users and rotating refresh credentials."""

from datetime import datetime
from uuid import UUID, uuid4

from sqlalchemy import CheckConstraint, DateTime, ForeignKey, String, delete, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped, mapped_column

from app.domain.auth import RefreshSession, Role, User
from app.infra.db import Base


class UserRow(Base):
    """Store the role independently of OAuth claims."""

    __tablename__ = "users"
    __table_args__ = (CheckConstraint("role IN ('user', 'admin')", name="valid_role"),)

    id: Mapped[UUID] = mapped_column(primary_key=True, default=uuid4)
    google_subject: Mapped[str] = mapped_column(String(255), unique=True)
    role: Mapped[str] = mapped_column(String(5), server_default=Role.USER.value)


class RefreshRow(Base):
    """Keep the digest, never the credential the client presents."""

    __tablename__ = "auth_refresh_sessions"

    token_digest: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True)


class SqlAuthRepository:
    """Scope SQL changes to the service-owned transaction."""

    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def ensure_user(self, subject: str) -> User:
        """Concurrent first logins converge on the same unique Google subject."""
        await self._session.execute(
            insert(UserRow)
            .values(google_subject=subject)
            .on_conflict_do_nothing(index_elements=[UserRow.google_subject])
        )
        row = (
            await self._session.scalars(select(UserRow).where(UserRow.google_subject == subject))
        ).one()
        return User(row.id, row.google_subject, Role(row.role))

    async def user_for_subject(self, subject: str) -> User | None:
        """Resolve role on every panel request, including after demotion."""
        row = await self._session.scalar(select(UserRow).where(UserRow.google_subject == subject))
        return None if row is None else User(row.id, row.google_subject, Role(row.role))

    def add_refresh(self, refresh: RefreshSession) -> None:
        """Stage the digest with its original session deadline; leave commit to the service."""
        self._session.add(
            RefreshRow(
                token_digest=refresh.token_digest,
                user_id=refresh.user_id,
                expires_at=refresh.expires_at,
            )
        )

    async def rotate_refresh(self, current: str, replacement: str, now: datetime) -> UUID | None:
        """An atomic update prevents two requests consuming the same digest."""
        return await self._session.scalar(
            update(RefreshRow)
            .where(RefreshRow.token_digest == current, RefreshRow.expires_at > now)
            .values(token_digest=replacement)
            .returning(RefreshRow.user_id)
        )

    async def delete_refresh(self, digest: str) -> None:
        """Remove the submitted digest if it has not already been rotated."""
        await self._session.execute(delete(RefreshRow).where(RefreshRow.token_digest == digest))

    async def commit(self) -> None:
        """Commit the use case's staged changes; database errors propagate."""
        await self._session.commit()
