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
from app.infra.repositories.catalog import BoardRow, HoldRow
from app.infra.repositories.media import MediaRow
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


def form(body):
    """Panel workout writes are multipart: a JSON definition field and an optional video."""
    return {"definition": json.dumps(body)}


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
    result = await client.post("admin/workouts", data=form(body))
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
        f"admin/workouts/{workout_id}/versions", data=form(body | {"name": "Second"})
    )
    assert result.status_code == 201, result.text
    assert result.json()["version"] == 2
    result = await client.put(f"admin/workouts/{workout_id}/active-version/1")
    assert result.status_code == 200, result.text
    assert result.json()["active_version"] == 1
    result = await client.post(
        f"admin/workouts/{workout_id}/versions", data=form(body | {"name": "Third"})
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
    result = await client.post("admin/workouts", data=form(definition(board_id)))
    identity = result.json()["id"]
    results = await asyncio.gather(
        *[
            client.post(f"admin/workouts/{identity}/versions", data=form(definition(board_id)))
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


async def test_plan_details_and_set_extras_are_stored_and_checked(api, sessions):
    client, _store, _current, _owner, _other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    body = definition(board_id)
    plain = body["sets"][0]
    detailed = body | {
        "description": "Strength block",
        "level": "INTERMEDIATE",
        "warmup_seconds": 240,
        "sets": [
            plain | {"exercise": {"name": "Pockets"}, "technique": "OPEN_HAND", "added_load_kg": 5},
            plain,
        ],
    }
    result = await client.post("workouts", json=detailed)
    assert result.status_code == 201, result.text
    identity = result.json()["id"]
    fetched = (await client.get(f"workouts/{identity}")).json()
    assert (fetched["description"], fetched["level"], fetched["warmup_seconds"]) == (
        "Strength block",
        "INTERMEDIATE",
        240,
    )
    assert fetched["sets"][0]["exercise"] == {"name": "Pockets", "description": ""}
    assert fetched["sets"][0]["added_load_kg"] == 5
    assert fetched["sets"][1]["technique"] is None
    for column, invalid in (("level", "EXPERT"), ("warmup_seconds", -1)):
        async with sessions() as session:
            row = await session.scalar(select(VersionRow).where(VersionRow.workout_id == identity))
            assert row.sets[1].keys() == plain.keys()
            setattr(row, column, invalid)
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


async def test_used_board_and_performed_workout_cannot_be_deleted(api, sessions):
    client, store, current, _owner, other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    shared = (await client.post("admin/workouts", data=form(definition(board_id)))).json()
    current["id"] = other
    private = await client.post("workouts", json=definition(board_id))
    assert private.status_code == 201, private.text
    performed = await client.post(
        "executions",
        json={
            "workout_id": shared["id"],
            "workout_version": 1,
            "performed_at": datetime.now(UTC).isoformat(),
        },
    )
    assert performed.status_code == 201, performed.text
    # Both a shared and another user's private workout keep the board in use.
    result = await client.delete(f"admin/hangboards/{board_id}")
    assert result.status_code == 409
    assert result.json() == {"detail": "Resource is still in use"}
    assert (await client.delete(f"admin/workouts/{shared['id']}")).status_code == 409
    async with sessions() as session:
        assert await session.get(WorkoutRow, UUID(shared["id"])) is not None
        assert (
            await session.scalars(select(HoldRow).where(HoldRow.hangboard_id == board_id))
        ).first() is not None
    store.delete.assert_not_awaited()


async def test_unused_board_and_workout_are_deleted_with_their_objects(api, sessions):
    client, store, _current, _owner, _other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    await publish(client, board_id)
    created = await client.post(
        "admin/workouts", data=form(definition(board_id)), files={"video": ("clip.mp4", MP4)}
    )
    assert created.status_code == 201, created.text
    workout_id = created.json()["id"]
    async with sessions() as session:
        video_id = (
            await session.scalars(
                select(VersionRow.video_id).where(VersionRow.workout_id == UUID(workout_id))
            )
        ).one()
        image_keys = set(
            await session.scalars(
                select(MediaRow.object_key)
                .join(BoardRow, BoardRow.image_id == MediaRow.id)
                .where(BoardRow.id == board_id)
            )
        )
        video_key = (await session.get(MediaRow, video_id)).object_key
    assert len(image_keys) == 2
    assert (await client.delete(f"admin/workouts/{workout_id}")).status_code == 204
    assert (await client.delete(f"admin/hangboards/{board_id}")).status_code == 204
    assert (await client.delete(f"admin/hangboards/{board_id}")).status_code == 404
    async with sessions() as session:
        assert await session.get(WorkoutRow, UUID(workout_id)) is None
        assert await session.get(MediaRow, video_id) is None
        for model, column in ((BoardRow, BoardRow.id), (HoldRow, HoldRow.hangboard_id)):
            assert (await session.scalars(select(model).where(column == board_id))).first() is None
    removed = {item.args[0] for item in store.delete.await_args_list}
    assert removed == image_keys | {video_key}


async def test_versions_keep_replace_or_remove_the_video(api, sessions):
    client, _store, current, _owner, other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    created = await client.post(
        "admin/workouts", data=form(definition(board_id)), files={"video": ("clip.mp4", MP4)}
    )
    workout_id = created.json()["id"]
    path = f"admin/workouts/{workout_id}/versions"
    kept = await client.post(path, data=form(definition(board_id)))
    removed = await client.post(path, data=form(definition(board_id)) | {"remove_video": "true"})
    replaced = await client.post(
        path, data=form(definition(board_id)), files={"video": ("other.mp4", MP4)}
    )
    assert [r.json()["has_video"] for r in (created, kept, removed, replaced)] == [
        True,
        True,
        False,
        True,
    ]
    async with sessions() as session:
        videos = list(
            await session.scalars(
                select(VersionRow.video_id)
                .where(VersionRow.workout_id == UUID(workout_id))
                .order_by(VersionRow.version)
            )
        )
        content_type = (await session.get(MediaRow, videos[3])).content_type
    assert videos[0] == videos[1] and videos[2] is None and videos[3] not in (None, videos[0])
    assert content_type == "video/mp4"
    current["id"] = other
    link = await client.get(f"workouts/{workout_id}/video?version=1")
    assert link.status_code == 200, link.text
    assert link.json()["url"] == "https://private.example/link"
    assert (await client.get(f"workouts/{workout_id}/video?version=3")).status_code == 404


async def test_owner_deletes_a_performed_private_workout_with_their_history(api, sessions):
    client, store, current, _owner, other = api
    board_id = "board-" + uuid4().hex
    await publish(client, board_id)
    current["id"] = other
    workout_id = (await client.post("workouts", json=definition(board_id))).json()["id"]
    execution_id = (
        await client.post(
            "executions",
            json={
                "workout_id": workout_id,
                "workout_version": 1,
                "performed_at": datetime.now(UTC).isoformat(),
            },
        )
    ).json()["id"]
    uploaded = await client.post(
        f"executions/{execution_id}/recording", files={"file": ("movie.mp4", MP4)}
    )
    assert uploaded.status_code == 201, uploaded.text
    recording_key = store.put.await_args.args[0].object_key
    current["id"] = _owner
    assert (await client.delete(f"workouts/{workout_id}")).status_code == 404
    current["id"] = other
    assert (await client.delete(f"workouts/{workout_id}")).status_code == 204
    async with sessions() as session:
        assert await session.get(WorkoutRow, UUID(workout_id)) is None
        assert await session.get(ExecutionRow, UUID(execution_id)) is None
        assert await session.get(MediaRow, UUID(uploaded.json()["id"])) is None
    store.delete.assert_awaited_once_with(recording_key)
    # The board is no longer in use once the private workout is gone.
    assert (await client.delete(f"admin/hangboards/{board_id}")).status_code == 204
