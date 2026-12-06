from uuid import uuid4

import pytest
from sqlalchemy import select

from app.infra.repositories.auth import UserRow
from app.infra.repositories.media import SqlMediaRepository
from app.services.errors import MediaWriteRejected


@pytest.mark.parametrize("invalid_values", [{"role": "other"}, {"google_subject": "x" * 256}])
async def test_commit_reports_database_rejections_without_a_manual_flush(sessions, invalid_values):
    values = {"google_subject": str(uuid4()), "role": "user"} | invalid_values
    async with sessions() as session:
        repository = SqlMediaRepository(session)
        session.add(UserRow(**values))
        with pytest.raises(MediaWriteRejected):
            await repository.commit()
        await repository.rollback()
        assert (
            await session.scalar(
                select(UserRow.id).where(UserRow.google_subject == values["google_subject"])
            )
            is None
        )
