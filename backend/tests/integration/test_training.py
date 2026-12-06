import asyncio
import json
from datetime import UTC, datetime
from unittest.mock import AsyncMock, Mock
from uuid import UUID, uuid4

import httpx
import pytest
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.api.deps import get_object_store, get_session, require_admin, require_mobile
from app.core.config import Settings
from app.domain.auth import Role, User
from app.infra.repositories.auth import UserRow
from app.infra.repositories.workouts import ExecutionRow, VersionRow, WorkoutRow
from app.main import create_app

PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDRtest"
MP4 = b"\x00\x00\x00\x18ftypisom\x00\x00\x00\x00isommp42"
BOARD_DATA = {
    "name": "Board",
    "holds": [
        {
            "id": "left",
            "name": "Left pocket",
            "type": "POCKET",
            "position": {"x": 0.1, "y": 0.2, "width": 0.2, "height": 0.1},
        },
        {
            "id": "right",
            "name": "Right edge",
            "type": "EDGE",
            "position": {"x": 0.6, "y": 0.2, "width": 0.2, "height": 0.1},
        },
    ],
}


@pytest.fixture
async def api(sessions):
    owner, other = uuid4(), uuid4()
    async with sessions() as session:
        session.add_all(
            [
                UserRow(id=owner, google_subject=str(owner), role="admin"),
                UserRow(id=other, google_subject=str(other), role="user"),
            ]
        )
        await session.commit()
    app = create_app(Settings(database_url="postgresql://unused/db", _env_file=None))
    current = {"id": owner}
    store = Mock(
        put=AsyncMock(),
        delete=AsyncMock(),
        sign=AsyncMock(return_value="https://private.example/link"),
    )

    async def session_override():
        async with sessions() as session:
            yield session

    app.dependency_overrides[get_session] = session_override
    app.dependency_overrides[get_object_store] = lambda: store
    app.dependency_overrides[require_mobile] = lambda: current["id"]
    app.dependency_overrides[require_admin] = lambda: User(owner, str(owner), Role.ADMIN)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test/api/v1/"
    ) as client:
        yield client, store, current, owner, other


async def publish(client, board_id):
    response = await client.post(
        f"admin/hangboards/{board_id}/versions",
        data={"definition": json.dumps(BOARD_DATA)},
        files={"image": ("board.png", PNG)},
    )
    assert response.status_code == 201, response.text
    return response.json()


def definition(board_id):
    return {
        "name": "Original",
        "hangboard_id": board_id,
        "hangboard_version": 1,
        "sets": [
            {
                "repetitions": 6,
                "hang_duration_seconds": 7,
                "rest_between_repetitions_seconds": 3,
                "rest_after_set_seconds": 180,
                "grips": [{"hand": "LEFT", "hold_id": "left", "fingers": ["MIDDLE", "RING"]}],
            }
        ],
    }


async def test_public_workout_versions_restore_and_history_survive_edits(api, sessions):
    client, store, current, owner, other = api
    board_id = "board-" + uuid4().hex
    first = await publish(client, board_id)
    assert first["version"] == 1
    body = definition(board_id)
    result = await client.post("admin/workouts", json=body)
    assert result.status_code == 201, result.text
    workout_id = result.json()["id"]
    current["id"] = other
    performed_at = datetime.now(UTC).isoformat()
    result = await client.post(
        "executions",
        json={"workout_id": workout_id, "workout_version": 1, "performed_at": performed_at},
    )
    assert result.status_code == 201, result.text
    execution_id = result.json()["id"]
    result = await client.post(
        f"executions/{execution_id}/recording", files={"file": ("movie.mp4", MP4)}
    )
    assert result.status_code == 201, result.text
    assert (await client.get(f"executions/{execution_id}/recording")).status_code == 200
    assert (
        await client.post(
            f"executions/{execution_id}/recording", files={"file": ("movie.mp4", MP4)}
        )
    ).status_code == 409
    assert (await client.post(f"workouts/{workout_id}/versions", json=body)).status_code == 404
    result = await client.post(
        f"admin/workouts/{workout_id}/versions", json=body | {"name": "Second"}
    )
    assert result.status_code == 201, result.text
    assert result.json()["version"] == 2
    result = await client.put(f"admin/workouts/{workout_id}/active-version/1")
    assert result.status_code == 200, result.text
    assert result.json()["active_version"] == 1
    result = await client.post(
        f"admin/workouts/{workout_id}/versions", json=body | {"name": "Third"}
    )
    assert result.status_code == 201, result.text
    assert result.json()["version"] == 3
    assert (await client.get(f"workouts/{workout_id}?version=1")).json()["name"] == "Original"
    assert len((await client.get(f"workouts/{workout_id}/versions")).json()) == 3
    assert (await client.get(f"executions/{execution_id}")).json()["workout_version"] == 1
    latest_board = await publish(client, board_id)
    assert latest_board["version"] == 2
    assert (await client.get(f"hangboards/{board_id}")).json()["version"] == 2
    assert (await client.get(f"hangboards/{board_id}?version=1")).json()["version"] == 1
    assert (await client.get(f"workouts/{workout_id}")).json()["hangboard_version"] == 1
    current["id"] = owner
    before = store.sign.await_count
    assert (await client.get(f"executions/{execution_id}")).status_code == 404
    assert (await client.get(f"executions/{execution_id}/recording")).status_code == 404
    assert store.sign.await_count == before
    assert all(item["id"] != execution_id for item in (await client.get("executions")).json())
    async with sessions() as session:
        assert (await session.get(WorkoutRow, workout_id)).active_version == 3


async def test_private_workouts_are_visible_only_to_owner_even_for_admin(api):
    client, _store, current, owner, other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    current["id"] = other
    result = await client.post("workouts", json=definition(board_id))
    assert result.status_code == 201, result.text
    identity = result.json()["id"]
    assert result.json()["owner_id"] == str(other)
    assert (await client.get(f"workouts/{identity}")).status_code == 200
    assert (
        await client.post(f"workouts/{identity}/versions", json=definition(board_id))
    ).status_code == 201
    assert (await client.put(f"workouts/{identity}/active-version/1")).status_code == 200
    current["id"] = owner
    for path in (
        f"workouts/{identity}",
        f"workouts/{identity}/versions",
        f"admin/workouts/{identity}",
    ):
        assert (await client.get(path)).status_code == 404
    assert all(item["id"] != identity for item in (await client.get("workouts")).json())
    assert all(item["id"] != identity for item in (await client.get("admin/workouts")).json())
    assert (
        await client.post(
            "executions",
            json={
                "workout_id": identity,
                "workout_version": 1,
                "performed_at": datetime.now(UTC).isoformat(),
            },
        )
    ).status_code == 404


async def test_concurrent_publications_and_edits_allocate_distinct_versions(api):
    client, _store, _current, _owner, _other = api
    board_id = "board-" + uuid4().hex
    boards = await asyncio.gather(publish(client, board_id), publish(client, board_id))
    assert sorted(board["version"] for board in boards) == [1, 2]
    result = await client.post("admin/workouts", json=definition(board_id))
    identity = result.json()["id"]
    results = await asyncio.gather(
        *[
            client.post(f"admin/workouts/{identity}/versions", json=definition(board_id))
            for _ in range(2)
        ]
    )
    assert [r.status_code for r in results] == [201, 201]
    assert sorted(r.json()["version"] for r in results) == [2, 3]


async def test_database_enforces_active_version_and_set_document_shape(api, sessions):
    client, _store, _current, _owner, _other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    identity = (await client.post("workouts", json=definition(board_id))).json()["id"]
    async with sessions() as session:
        row = await session.scalar(select(WorkoutRow).where(WorkoutRow.id == identity))
        row.active_version = 999
        with pytest.raises(IntegrityError):
            await session.commit()
        await session.rollback()
    async with sessions() as session:
        row = await session.scalar(select(VersionRow).where(VersionRow.workout_id == identity))
        row.sets = {"not": "an array"}
        with pytest.raises(IntegrityError):
            await session.commit()
        await session.rollback()


async def test_migration_matches_registered_models(sessions):
    from alembic.autogenerate import compare_metadata
    from alembic.migration import MigrationContext

    from app.infra.db import Base

    async with sessions() as session:
        connection = await session.connection()
        differences = await connection.run_sync(
            lambda conn: compare_metadata(MigrationContext.configure(conn), Base.metadata)
        )
        assert differences == []


async def test_rejected_publication_rolls_back_metadata_and_removes_uploaded_object(
    api, sessions, monkeypatch
):
    from app.infra.repositories.catalog import BoardRow, SqlCatalogRepository
    from app.infra.repositories.media import MediaRow

    client, store, _current, _owner, _other = api
    original = SqlCatalogRepository.add_board

    def invalid_reference(self, board):
        original(self, board)
        for row in self._session.new:
            if isinstance(row, BoardRow):
                row.image_id = uuid4()

    monkeypatch.setattr(SqlCatalogRepository, "add_board", invalid_reference)
    board_id = "board-" + uuid4().hex
    result = await client.post(
        f"admin/hangboards/{board_id}/versions",
        data={"definition": json.dumps(BOARD_DATA)},
        files={"image": ("board.png", PNG)},
    )
    assert result.status_code == 409, result.text
    asset = store.put.call_args.args[0]
    store.delete.assert_awaited_once_with(asset.object_key)
    async with sessions() as session:
        assert await session.get(MediaRow, asset.id) is None
        assert await session.get(BoardRow, (board_id, 1)) is None


async def test_concurrent_recording_uploads_attach_exactly_one_object(api, sessions):
    client, store, _current, _owner, _other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    identity = (await client.post("workouts", json=definition(board_id))).json()["id"]
    result = await client.post(
        "executions",
        json={
            "workout_id": identity,
            "workout_version": 1,
            "performed_at": datetime.now(UTC).isoformat(),
        },
    )
    execution_id = result.json()["id"]
    before = store.put.await_count
    results = await asyncio.gather(
        *[
            client.post(f"executions/{execution_id}/recording", files={"file": ("movie.mp4", MP4)})
            for _ in range(2)
        ]
    )
    assert sorted(result.status_code for result in results) == [201, 409]
    # Both may upload before attaching; every object that lost the race is removed again.
    uploaded = [call.args[0] for call in store.put.await_args_list[before:]]
    deleted = {call.args[0] for call in store.delete.await_args_list}
    async with sessions() as session:
        attached = (await session.get(ExecutionRow, UUID(execution_id))).recording_id
    assert attached in {asset.id for asset in uploaded}
    assert deleted == {asset.object_key for asset in uploaded if asset.id != attached}


async def test_each_set_keeps_its_own_grips_and_rests(api, sessions):
    client, _store, _current, _owner, _other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    body = definition(board_id)
    second = body["sets"][0] | {
        "rest_between_repetitions_seconds": 0,
        "rest_after_set_seconds": 0,
        "grips": [
            {"hand": "LEFT", "hold_id": "right", "fingers": ["RING", "INDEX"]},
            {"hand": "RIGHT", "hold_id": "right", "fingers": ["INDEX", "MIDDLE", "RING"]},
        ],
    }
    result = await client.post("workouts", json=body | {"sets": [*body["sets"], second]})
    assert result.status_code == 201, result.text
    stored = (await client.get(f"workouts/{result.json()['id']}")).json()["sets"]
    assert [grip["hold_id"] for grip in stored[0]["grips"]] == ["left"]
    assert stored[1]["grips"][0]["fingers"] == ["INDEX", "RING"]
    assert stored[1]["rest_after_set_seconds"] == 0
    foreign = body | {
        "sets": [second | {"grips": [{"hand": "LEFT", "hold_id": "missing", "fingers": ["RING"]}]}]
    }
    result = await client.post("workouts", json=foreign)
    assert result.status_code == 422
    assert result.json() == {"detail": "A hold does not belong to the selected hangboard version"}
