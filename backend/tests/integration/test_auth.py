import asyncio
from datetime import UTC, datetime, timedelta
from unittest.mock import AsyncMock, Mock
from uuid import uuid4

import pytest
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.domain.auth import GoogleIdentity, RefreshSession, Role
from app.infra.repositories.auth import RefreshRow, SqlAuthRepository, UserRow
from app.services.auth import AuthService
from app.services.errors import AdminRequired


async def test_refresh_rotation_consumes_digest_once_and_does_not_extend_expiry(sessions):
    now = datetime.now(UTC)
    subject = str(uuid4())
    digest = uuid4().hex * 2
    async with sessions() as session:
        repo = SqlAuthRepository(session)
        user = await repo.ensure_user(subject)
        assert user.role is Role.USER
        repo.add_refresh(RefreshSession(user.id, digest, now + timedelta(minutes=1)))
        await repo.commit()
        assert await repo.ensure_user(subject) == user

    async def rotate(replacement, at):
        async with sessions() as session:
            repo = SqlAuthRepository(session)
            winner = await repo.rotate_refresh(digest, replacement, at)
            await repo.commit()
            return winner

    results = await asyncio.gather(rotate(uuid4().hex * 2, now), rotate(uuid4().hex * 2, now))
    assert results.count(user.id) == 1
    async with sessions() as session:
        repo = SqlAuthRepository(session)
        active = (
            await session.scalars(select(RefreshRow).where(RefreshRow.user_id == user.id))
        ).one()
        assert active.token_digest != digest
        assert (
            await repo.rotate_refresh(active.token_digest, uuid4().hex * 2, active.expires_at)
            is None
        )
        await repo.delete_refresh(active.token_digest)
        await repo.commit()
        assert await session.get(RefreshRow, active.token_digest) is None


async def test_db_rejects_invalid_roles_and_refresh_sessions_without_users(sessions):
    async with sessions() as session:
        session.add(UserRow(google_subject=str(uuid4()), role="other"))
        with pytest.raises(IntegrityError):
            await session.commit()
        await session.rollback()
        session.add(
            RefreshRow(token_digest=uuid4().hex * 2, user_id=uuid4(), expires_at=datetime.now(UTC))
        )
        with pytest.raises(IntegrityError):
            await session.commit()


async def test_panel_email_allowlist_registers_by_subject_and_db_role_cannot_bypass_it(sessions):
    subject = str(uuid4())
    google = Mock()
    google.verify = AsyncMock(return_value=GoogleIdentity(subject, "admin@gmail.com"))
    async with sessions() as session:
        service = AuthService(
            SqlAuthRepository(session),
            google,
            Mock(),
            "mobile",
            "panel",
            600,
            3600,
            lambda: datetime.now(UTC),
            ("admin@gmail.com",),
        )
        panel_user = await service.administrator("fixture-token")
        assert panel_user.role is Role.ADMIN
    async with sessions() as session:
        repository = SqlAuthRepository(session)
        stored = await repository.user_for_subject(subject)
        assert stored.id == panel_user.id
        assert stored.role is Role.USER
        service.repository = repository
        assert (await service.administrator("fixture-token")).id == stored.id
        row = await session.get(UserRow, stored.id)
        row.role = "admin"
        await session.commit()
        service.admin_emails = ()
        with pytest.raises(AdminRequired):
            await service.administrator("fixture-token")
