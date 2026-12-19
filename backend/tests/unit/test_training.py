import hashlib
import json
from datetime import UTC, datetime, timedelta
from io import BytesIO
from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock, call
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError

from app.api.deps import (
    get_catalog_service,
    get_clock,
    get_object_store,
    get_session,
    get_workout_service,
    require_admin,
    require_mobile,
)
from app.api.workouts import _payload_hash
from app.core.config import Settings
from app.domain.auth import Role, User
from app.domain.media import MediaAsset, MediaType
from app.domain.training import (
    Board,
    BoardDefinition,
    Execution,
    Grip,
    GripTechnique,
    Position,
    Shared,
    Workout,
    WorkoutDefinition,
    WorkoutLevel,
    owner_in,
)
from app.infra.repositories.workouts import SqlWorkoutRepository, VersionRow, WorkoutRow
from app.main import create_app
from app.services.catalog import CatalogService
from app.services.errors import (
    Conflict,
    ForeignHold,
    FutureExecution,
    MediaWriteRejected,
    NotFound,
    ResourceInUse,
    StorageUnavailable,
    UnknownBoardVersion,
)
from app.services.media import MediaService
from app.services.workouts import WorkoutService

NOW = datetime(2026, 12, 6, tzinfo=UTC)
USER = uuid4()
OTHER = uuid4()
PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + b"image"
MP4 = b"\x00\x00\x00\x18ftypisom\x00\x00\x00\x00isommp42"
BOARD_DATA = {
    "name": "Board",
    "holds": [
        {
            "id": "left",
            "name": "Left pocket",
            "type": "POCKET",
            "position": {"x": 0.1, "y": 0.2, "width": 0.2, "height": 0.1},
        }
    ],
}
GRIP = {"hand": "LEFT", "hold_id": "left", "fingers": ["MIDDLE", "RING"]}
SET = {
    "repetitions": 6,
    "hang_duration_seconds": 7,
    "rest_between_repetitions_seconds": 3,
    "rest_after_set_seconds": 180,
    "grips": [GRIP],
}
DEFINITION_DATA = {
    "name": "Workout",
    "hangboard_id": "board",
    "hangboard_version": 1,
    "sets": [SET],
}
DEFINITION = WorkoutDefinition.model_validate(DEFINITION_DATA)
FORM = {"definition": json.dumps(DEFINITION_DATA)}
BOARD = Board(
    id="board",
    version=1,
    definition=BoardDefinition.model_validate(BOARD_DATA),
    image_id=uuid4(),
    created_at=NOW,
)
ASSET = MediaAsset(BOARD.image_id, "image/example", MediaType.PNG, len(PNG), NOW)


def workout(owner=USER, version=1, active=1):
    return Workout(
        id=uuid4(),
        owner_id=owner,
        version=version,
        active_version=active,
        definition=DEFINITION,
        created_at=NOW,
    )


def execution(owner=USER, recording=None):
    return Execution(
        id=uuid4(),
        user_id=owner,
        workout_id=uuid4(),
        workout_version=1,
        performed_at=NOW,
        created_at=NOW,
        recording_id=recording,
    )


@pytest.fixture
def setup():
    repository = Mock()
    for name in (
        "commit",
        "rollback",
        "list_workouts",
        "workout",
        "versions",
        "next_version",
        "activate",
        "list_executions",
        "execution",
        "attach_recording",
        "recording",
        "delete_workout",
        "video",
        "find_workout_by_create_key",
        "find_workout_version_by_operation",
        "find_execution_by_operation",
    ):
        setattr(repository, name, AsyncMock())
    catalog = Mock(
        board=AsyncMock(return_value=BOARD),
        list_boards=AsyncMock(return_value=[BOARD]),
        images=AsyncMock(return_value={ASSET.id: ASSET}),
        lock_board=AsyncMock(),
        rollback=AsyncMock(),
        commit=AsyncMock(),
        delete_board=AsyncMock(return_value=["image/example"]),
    )
    repository.workout.return_value = workout()
    repository.execution.return_value = execution()
    repository.next_version.return_value = 4
    repository.recording.return_value = ASSET
    repository.attach_recording.return_value = True
    repository.delete_workout.return_value = []
    repository.video.return_value = ASSET
    repository.list_workouts.return_value = [repository.workout.return_value]
    repository.versions.return_value = [repository.workout.return_value]
    repository.list_executions.return_value = [repository.execution.return_value]
    store = Mock(
        put=AsyncMock(),
        delete=AsyncMock(),
        sign=AsyncMock(return_value="https://private.example/signed"),
    )
    media_repository = Mock(add=AsyncMock(), commit=AsyncMock(), rollback=AsyncMock())
    media = MediaService(store, media_repository, 1024, 1024, 300, lambda: NOW)
    service = WorkoutService(repository, catalog, media, lambda: NOW)
    catalog_service = CatalogService(catalog, media, lambda: NOW)
    app = create_app(Settings(database_url="postgresql://unused/db", _env_file=None))
    app.dependency_overrides[require_mobile] = lambda: USER
    app.dependency_overrides[require_admin] = lambda: User(USER, "subject", Role.ADMIN)
    app.dependency_overrides[get_workout_service] = lambda: service
    app.dependency_overrides[get_catalog_service] = lambda: catalog_service
    with TestClient(app) as client:
        yield SimpleNamespace(
            repository=repository,
            catalog=catalog,
            store=store,
            media_repository=media_repository,
            media=media,
            service=service,
            catalog_service=catalog_service,
            app=app,
            client=client,
        )


@pytest.mark.parametrize(
    "patch", [{"x": 0.9}, {"y": 0.95}, {"width": 0}, {"height": -1}, {"x": float("nan")}]
)
def test_rectangles_must_fit_the_source_image(patch):
    with pytest.raises(ValidationError):
        Position.model_validate(BOARD_DATA["holds"][0]["position"] | patch)


def test_definitions_reject_duplicate_holds_hands_and_fingers():
    with pytest.raises(ValidationError, match="unique"):
        BoardDefinition.model_validate(BOARD_DATA | {"holds": BOARD_DATA["holds"] * 2})
    with pytest.raises(ValidationError, match="each hand"):
        WorkoutDefinition.model_validate(DEFINITION_DATA | {"sets": [SET | {"grips": [GRIP] * 2}]})
    with pytest.raises(ValidationError, match="repeat"):
        Grip(hold_id="left", hand="LEFT", fingers=["RING", "RING"])
    assert DEFINITION.uses_holds_from(BOARD)


@pytest.mark.parametrize(
    "owner,caller,write,allowed",
    [
        (None, USER, False, True),
        (None, USER, True, False),
        (USER, USER, True, True),
        (OTHER, USER, False, False),
        (USER, Shared.SCOPE, False, False),
        (USER, Shared.SCOPE, True, False),
        (None, Shared.SCOPE, True, True),
    ],
)
async def test_workout_access_uses_ownership_not_administrator_role(
    setup, owner, caller, write, allowed
):
    a = setup
    a.repository.workout.return_value = workout(owner)
    if allowed:
        assert await a.service.workout(uuid4(), caller, write=write)
    else:
        with pytest.raises(NotFound):
            await a.service.workout(uuid4(), caller, write=write)


async def test_missing_workout_and_execution_are_hidden(setup):
    a = setup
    a.repository.workout.return_value = None
    a.repository.execution.return_value = None
    with pytest.raises(NotFound):
        await a.service.workout(uuid4(), USER)
    with pytest.raises(NotFound):
        await a.service.execution(uuid4(), USER)


@pytest.mark.parametrize(
    "board,error",
    [
        (None, UnknownBoardVersion),
        (
            BOARD.model_copy(
                update={
                    "definition": BoardDefinition.model_validate(
                        {"name": "Other", "holds": [BOARD_DATA["holds"][0] | {"id": "other"}]}
                    )
                }
            ),
            ForeignHold,
        ),
    ],
)
async def test_workout_rejects_nonexistent_board_or_foreign_hold(setup, board, error):
    a = setup
    a.catalog.board.return_value = board
    with pytest.raises(error):
        await a.service.create(DEFINITION, USER)
    a.repository.commit.assert_not_awaited()


async def test_restore_keeps_versions_and_next_edit_uses_maximum_number(setup):
    a = setup
    selected = a.repository.workout.return_value
    restored = await a.service.restore(selected.id, 1, USER)
    assert restored.active_version == 1
    assert not a.repository.add_workout.called
    edited = await a.service.edit(selected.id, DEFINITION, USER)
    assert edited.version == edited.active_version == 4
    assert selected.version == selected.active_version == 1
    a.repository.activate.assert_awaited_with(selected.id, 4)
    a.repository.next_version.assert_awaited_once_with(selected.id)


async def test_execution_pins_version_and_tolerates_only_small_client_clock_drift(setup):
    a = setup
    saved = await a.service.record(uuid4(), 1, NOW, USER)
    assert saved.workout_version == 1
    assert saved.user_id == USER
    assert await a.service.record(uuid4(), 1, NOW + timedelta(minutes=5), USER)
    with pytest.raises(FutureExecution):
        await a.service.record(uuid4(), 1, NOW + timedelta(minutes=5, seconds=1), USER)
    assert a.repository.commit.await_count == 2


async def test_only_the_performer_can_read_or_upload_recordings(setup):
    a = setup
    a.repository.execution.return_value = execution(OTHER)
    with pytest.raises(NotFound):
        await a.service.recording(uuid4(), USER)
    with pytest.raises(NotFound):
        await a.service.upload(uuid4(), USER, BytesIO(MP4))
    a.store.sign.assert_not_awaited()
    a.store.put.assert_not_awaited()


async def test_recording_is_optional_and_cannot_be_overwritten(setup):
    a = setup
    with pytest.raises(NotFound):
        await a.service.recording(uuid4(), USER)
    a.repository.execution.return_value = execution(recording=uuid4())
    with pytest.raises(Conflict):
        await a.service.upload(uuid4(), USER, BytesIO(MP4))
    a.store.put.assert_not_awaited()


def test_mobile_workout_routes_create_private_versions_and_history(setup):
    a = setup
    base = "/api/v1"
    identity = a.repository.workout.return_value.id
    assert a.client.post(base + "/workouts", json=DEFINITION_DATA).status_code == 201
    assert a.repository.add_workout.call_args.args[0].owner_id == USER
    assert a.client.get(base + "/workouts?limit=1&offset=2").status_code == 200
    a.repository.list_workouts.assert_awaited_with(USER, 1, 2)
    assert a.client.get(f"{base}/workouts/{identity}?version=1").status_code == 200
    assert a.client.get(f"{base}/workouts/{identity}/versions").status_code == 200
    assert (
        a.client.post(f"{base}/workouts/{identity}/versions", json=DEFINITION_DATA).status_code
        == 201
    )
    assert a.client.put(f"{base}/workouts/{identity}/active-version/1").status_code == 200
    result = a.client.post(
        base + "/executions",
        json={"workout_id": str(identity), "workout_version": 1, "performed_at": NOW.isoformat()},
    )
    assert result.status_code == 201
    assert a.client.get(base + "/executions").status_code == 200
    assert a.client.get(f"{base}/executions/{uuid4()}").status_code == 200


def _service_for_idempotency_tests(repository):
    catalog = Mock()
    store = Mock(put=AsyncMock(), delete=AsyncMock(), sign=AsyncMock())
    media_repository = Mock(add=AsyncMock(), commit=AsyncMock(), rollback=AsyncMock())
    media = MediaService(store, media_repository, 1024, 1024, 300, lambda: NOW)
    return WorkoutService(repository, catalog, media, lambda: NOW)


@pytest.mark.asyncio
async def test_create_idempotency_returns_existing_workout_without_duplicate_insert():
    existing = workout()
    repository = Mock(
        find_workout_by_create_key=AsyncMock(return_value=(existing, "a" * 64)),
        add_workout=Mock(),
        commit=AsyncMock(),
    )
    service = _service_for_idempotency_tests(repository)

    result = await service.create(
        DEFINITION, USER, idempotency_key="retry-create-1", payload_hash="a" * 64
    )

    assert result is existing
    repository.find_workout_by_create_key.assert_awaited_once_with("retry-create-1")
    repository.add_workout.assert_not_called()
    repository.commit.assert_not_awaited()


@pytest.mark.asyncio
async def test_idempotency_key_cannot_be_reused_with_another_payload():
    repository = Mock(
        find_workout_by_create_key=AsyncMock(return_value=(workout(), "a" * 64)),
        add_workout=Mock(),
    )
    service = _service_for_idempotency_tests(repository)

    with pytest.raises(Conflict):
        await service.create(
            DEFINITION, USER, idempotency_key="retry-create-1", payload_hash="b" * 64
        )
    repository.add_workout.assert_not_called()


@pytest.mark.asyncio
async def test_edit_rejects_stale_if_match_version():
    repository = Mock(
        find_workout_version_by_operation=AsyncMock(return_value=None),
        workout=AsyncMock(return_value=workout(version=3, active=3)),
        add_workout=Mock(),
    )
    service = _service_for_idempotency_tests(repository)

    with pytest.raises(Conflict):
        await service.edit(
            uuid4(),
            DEFINITION,
            USER,
            expected_version=2,
            idempotency_key="stale-edit-1",
            payload_hash="a" * 64,
        )
    repository.add_workout.assert_not_called()


def _racing_service(**methods):
    """A service whose commit fails because a request with the same key committed first."""
    repository = Mock(
        **{
            "add_workout": Mock(),
            "add_execution": Mock(),
            "activate": AsyncMock(),
            "next_version": AsyncMock(return_value=2),
            "workout": AsyncMock(return_value=workout()),
            "commit": AsyncMock(side_effect=MediaWriteRejected),
            "rollback": AsyncMock(),
            **methods,
        }
    )
    service = _service_for_idempotency_tests(repository)
    service.catalog = Mock(board=AsyncMock(return_value=BOARD))
    return service, repository


@pytest.mark.asyncio
async def test_create_racing_the_same_key_returns_the_stored_workout():
    stored = workout()
    service, repository = _racing_service(
        find_workout_by_create_key=AsyncMock(side_effect=[None, (stored, "a" * 64)])
    )

    result = await service.create(DEFINITION, USER, idempotency_key="race-1", payload_hash="a" * 64)

    assert result is stored
    repository.rollback.assert_awaited_once()


@pytest.mark.asyncio
async def test_edit_racing_the_same_key_returns_the_stored_version():
    stored = workout(version=2, active=2)
    service, repository = _racing_service(
        find_workout_version_by_operation=AsyncMock(side_effect=[None, (stored, "a" * 64)])
    )

    result = await service.edit(
        stored.id, DEFINITION, USER, idempotency_key="race-2", payload_hash="a" * 64
    )

    assert result is stored
    repository.rollback.assert_awaited_once()


@pytest.mark.asyncio
async def test_edit_that_waited_for_the_lock_returns_the_version_its_key_stored():
    # The first request committed version 2 while this one waited, so If-Match is stale now.
    stored = workout(version=2, active=2)
    service, repository = _racing_service(
        find_workout_version_by_operation=AsyncMock(side_effect=[None, (stored, "a" * 64)]),
        workout=AsyncMock(return_value=stored),
    )

    result = await service.edit(
        stored.id,
        DEFINITION,
        USER,
        expected_version=1,
        idempotency_key="race-5",
        payload_hash="a" * 64,
    )

    assert result is stored
    repository.add_workout.assert_not_called()
    repository.rollback.assert_awaited_once()


@pytest.mark.asyncio
async def test_record_racing_the_same_key_returns_the_stored_entry():
    stored = execution()
    service, repository = _racing_service(
        find_execution_by_operation=AsyncMock(side_effect=[None, (stored, "a" * 64)])
    )

    result = await service.record(
        stored.workout_id,
        stored.workout_version,
        stored.performed_at,
        USER,
        idempotency_key="race-3",
        payload_hash="a" * 64,
    )

    assert result is stored
    repository.rollback.assert_awaited_once()


@pytest.mark.asyncio
async def test_a_rejected_write_without_a_stored_twin_still_fails():
    service, repository = _racing_service(find_workout_by_create_key=AsyncMock(return_value=None))

    with pytest.raises(MediaWriteRejected):
        await service.create(DEFINITION, USER, idempotency_key="race-4", payload_hash="a" * 64)
    with pytest.raises(MediaWriteRejected):
        await service.create(DEFINITION, USER)
    repository.rollback.assert_awaited_once()


@pytest.mark.asyncio
async def test_execution_idempotency_returns_existing_history_entry():
    existing = execution()
    repository = Mock(
        find_execution_by_operation=AsyncMock(return_value=(existing, "a" * 64)),
        add_execution=Mock(),
        commit=AsyncMock(),
    )
    service = _service_for_idempotency_tests(repository)

    result = await service.record(
        existing.workout_id,
        existing.workout_version,
        existing.performed_at,
        USER,
        idempotency_key="retry-execution-1",
        payload_hash="a" * 64,
    )

    assert result is existing
    repository.find_execution_by_operation.assert_awaited_once_with("retry-execution-1")
    repository.add_execution.assert_not_called()
    repository.commit.assert_not_awaited()


def test_admin_can_create_shared_workouts_but_not_access_private_definitions(setup):
    a = setup
    assert a.client.post("/api/v1/admin/workouts", data=FORM).status_code == 201
    assert a.repository.add_workout.call_args.args[0].owner_id is None
    identity = a.repository.workout.return_value.id
    assert a.client.get(f"/api/v1/admin/workouts/{identity}").status_code == 404
    a.repository.workout.return_value = workout(None)
    assert a.client.get("/api/v1/admin/workouts").status_code == 200
    a.repository.list_workouts.assert_awaited_with(None, 50, 0)


def test_catalog_issues_expiring_urls_and_publishes_next_version(setup):

    a = setup
    for prefix in ("/api/v1", "/api/v1/admin"):
        response = a.client.get(prefix + "/hangboards")
        assert response.status_code == 200
        assert response.headers["cache-control"] == "no-store"
        assert response.json()[0]["image_url_expires_at"]
        assert a.client.get(prefix + "/hangboards/board?version=1").status_code == 200
    response = a.client.post(
        "/api/v1/admin/hangboards/board/versions",
        data={"definition": json.dumps(BOARD_DATA)},
        files={"image": ("ignored.png", PNG)},
    )
    assert response.status_code == 201
    assert response.json()["version"] == 2
    a.catalog.rollback.assert_awaited_once()
    a.media_repository.commit.assert_awaited_once()
    assert a.catalog.add_board.call_args.args[0].version == 2
    a.catalog.board.return_value = None
    assert a.client.get("/api/v1/hangboards/missing").status_code == 404
    assert (
        a.client.post(
            "/api/v1/admin/hangboards/board/versions",
            data={"definition": json.dumps(BOARD_DATA)},
            files={"image": ("ignored", PNG)},
        ).json()["version"]
        == 1
    )


def test_upload_and_read_link_are_bound_to_execution(setup):
    a = setup
    identity = a.repository.execution.return_value.id
    response = a.client.post(
        f"/api/v1/executions/{identity}/recording", files={"file": ("video.mp4", MP4)}
    )
    assert response.status_code == 201
    a.repository.attach_recording.assert_awaited_once()
    a.repository.execution.return_value = execution(recording=ASSET.id)
    response = a.client.get(f"/api/v1/executions/{identity}/recording")
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"
    assert response.json()["url"] == "https://private.example/signed"


@pytest.mark.parametrize("content,status", [(b"invalid", 415), (PNG * 100, 413)])
def test_http_uploads_enforce_actual_type_and_size(setup, content, status):
    response = setup.client.post(
        "/api/v1/admin/hangboards/board/versions",
        data={"definition": json.dumps(BOARD_DATA)},
        files={"image": ("fake.png", content, "image/png")},
    )
    assert response.status_code == status
    setup.store.put.assert_not_awaited()


def test_malformed_multipart_definition_does_not_expose_input(setup):
    response = setup.client.post(
        "/api/v1/admin/hangboards/board/versions",
        data={"definition": "sensitive-malformed-json"},
        files={"image": ("image", PNG)},
    )
    assert response.status_code == 422
    assert "sensitive-malformed-json" not in response.text


@pytest.mark.parametrize(
    "error,status", [(StorageUnavailable(), 503), (MediaWriteRejected(), 409), (Conflict(), 409)]
)
def test_media_failures_return_sanitized_http_errors(setup, error, status):
    setup.repository.execution.side_effect = error
    response = setup.client.get(f"/api/v1/executions/{uuid4()}")
    assert response.status_code == status


def test_invalid_foreign_hold_and_naive_dates_fail_at_api_boundary(setup):
    setup.catalog.board.return_value = None
    response = setup.client.post("/api/v1/workouts", json=DEFINITION_DATA)
    assert response.status_code == 422
    assert response.json() == {"detail": "Hangboard version not found"}
    assert (
        setup.client.post(
            "/api/v1/executions",
            json={
                "workout_id": str(uuid4()),
                "workout_version": 1,
                "performed_at": "2026-12-01T10:00:00",
            },
        ).status_code
        == 422
    )


def test_all_new_routes_require_channel_authentication(setup):
    setup.app.dependency_overrides.pop(require_mobile)
    setup.app.dependency_overrides.pop(require_admin)
    for method, path in [
        ("get", "/hangboards"),
        ("get", "/workouts"),
        ("get", "/executions"),
        ("get", "/admin/hangboards"),
        ("get", "/admin/workouts"),
    ]:
        assert getattr(setup.client, method)("/api/v1" + path).status_code == 401


def test_real_service_dependencies_share_one_session_without_storage_network(setup):
    from unittest.mock import MagicMock

    from app.infra.repositories.catalog import BoardRow, HoldRow
    from app.infra.repositories.media import MediaRow

    a = setup
    a.app.dependency_overrides.pop(get_catalog_service)
    a.app.dependency_overrides.pop(get_workout_service)
    row = BoardRow(
        id=BOARD.id,
        version=1,
        name="Board",
        image_id=ASSET.id,
        created_at=NOW,
        holds=[
            HoldRow(
                hangboard_id="board",
                hangboard_version=1,
                **{k: v for k, v in BOARD_DATA["holds"][0].items() if k != "position"},
                **BOARD_DATA["holds"][0]["position"],
            )
        ],
    )
    media = MediaRow(
        id=ASSET.id,
        object_key=ASSET.object_key,
        content_type=ASSET.content_type,
        size_bytes=ASSET.size_bytes,
        created_at=NOW,
    )
    session = MagicMock()
    session.scalar = AsyncMock(return_value=row)
    session.scalars = AsyncMock(return_value=[media])
    session.execute = AsyncMock(return_value=MagicMock(all=lambda: []))
    a.app.dependency_overrides[get_session] = lambda: session
    a.app.dependency_overrides[get_object_store] = lambda: a.store
    a.app.dependency_overrides[get_clock] = lambda: lambda: NOW
    assert a.client.get("/api/v1/hangboards/board").status_code == 200
    assert a.client.get("/api/v1/workouts").json() == []


@pytest.mark.parametrize("chunked", [False, True])
@pytest.mark.parametrize(
    "path",
    [
        f"/api/v1/executions/{uuid4()}/recording",
        "/api/v1/admin/workouts",
        f"/api/v1/admin/workouts/{uuid4()}/versions",
    ],
)
def test_oversized_multipart_body_is_rejected_before_service_upload(setup, chunked, path):
    # Chunked input must be capped even without a Content-Length header.
    a = setup
    data = (
        b'--boundary\r\nContent-Disposition: form-data; name="file"; filename="large.mp4"\r\n\r\n'
        + b"x" * (128 * 1024 + 1025)
        + b"\r\n--boundary--\r\n"
    )
    a.app.state.settings.recording_upload_max_bytes = 1024
    content = iter([data[:100], data[100:]]) if chunked else data
    response = a.client.post(
        path,
        content=content,
        headers={"Content-Type": "multipart/form-data; boundary=boundary"},
    )
    assert response.status_code == 413
    a.store.put.assert_not_awaited()


def test_catalog_body_limit_does_not_trust_a_small_content_length(setup):
    a = setup
    a.app.state.settings.image_upload_max_bytes = 10
    data = (
        b'--boundary\r\nContent-Disposition: form-data; name="image"; filename="large.png"\r\n\r\n'
        + b"x" * (128 * 1024 + 100)
        + b"\r\n--boundary--\r\n"
    )
    response = a.client.post(
        "/api/v1/admin/hangboards/board/versions",
        content=data,
        headers={"Content-Type": "multipart/form-data; boundary=boundary", "Content-Length": "1"},
    )
    assert response.status_code == 413
    a.store.put.assert_not_awaited()


@pytest.mark.parametrize(
    "path",
    [
        "/api/v1/hangboards/board?version=2147483648",
        f"/api/v1/workouts/{uuid4()}?version=2147483648",
        f"/api/v1/workouts/{uuid4()}/active-version/2147483648",
    ],
)
def test_versions_outside_database_range_are_rejected_at_the_edge(setup, path):
    method = setup.client.put if "active-version" in path else setup.client.get
    assert method(path).status_code == 422


def test_fingers_are_stored_in_one_canonical_order():
    grip = Grip(hold_id="left", hand="RIGHT", fingers=["RING", "INDEX", "MIDDLE"])
    assert [finger.value for finger in grip.fingers] == ["INDEX", "MIDDLE", "RING"]


def test_each_set_has_its_own_grips_and_both_rests():
    two_holds = BoardDefinition.model_validate(
        BOARD_DATA | {"holds": [BOARD_DATA["holds"][0], BOARD_DATA["holds"][0] | {"id": "right"}]}
    )
    second = SET | {
        "rest_between_repetitions_seconds": 0,
        "grips": [GRIP | {"hand": "RIGHT", "hold_id": "right"}],
    }
    definition = WorkoutDefinition.model_validate(DEFINITION_DATA | {"sets": [SET, second]})
    assert [item.grips[0].hold_id for item in definition.sets] == ["left", "right"]
    assert definition.uses_holds_from(BOARD.model_copy(update={"definition": two_holds}))
    assert not definition.uses_holds_from(BOARD)
    for invalid in ({"rest_after_set_seconds": -1}, {"grips": []}):
        with pytest.raises(ValidationError):
            WorkoutDefinition.model_validate(DEFINITION_DATA | {"sets": [SET | invalid]})


DETAILED_SET = SET | {
    "exercise": {"name": "Pocket repeaters", "description": "Keep the shoulders active."},
    "technique": "HALF_CRIMP",
    "added_load_kg": 2.5,
}
DETAILED_DATA = DEFINITION_DATA | {
    "description": "Short strength block.",
    "level": "ADVANCED",
    "warmup_seconds": 300,
    "sets": [DETAILED_SET, SET],
}


def test_plan_details_and_set_extras_default_to_unset():
    assert (DEFINITION.description, DEFINITION.level, DEFINITION.warmup_seconds) == ("", None, 0)
    plain = DEFINITION.sets[0]
    assert (plain.exercise, plain.technique, plain.added_load_kg) == (None, None, None)
    detailed = WorkoutDefinition.model_validate(DETAILED_DATA)
    assert detailed.level is WorkoutLevel.ADVANCED
    assert detailed.sets[0].technique is GripTechnique.HALF_CRIMP
    assert detailed.sets[0].exercise is not None
    assert detailed.sets[0].exercise.name == "Pocket repeaters"


@pytest.mark.parametrize(
    "plan",
    [
        {"level": "EXPERT"},
        {"level": "beginner"},
        {"warmup_seconds": -1},
        {"warmup_seconds": 86401},
        {"description": "x" * 2001},
    ],
)
def test_plan_details_are_validated(plan):
    with pytest.raises(ValidationError):
        WorkoutDefinition.model_validate(DEFINITION_DATA | plan)


@pytest.mark.parametrize(
    "extra",
    [
        {"technique": "PINCH"},
        {"added_load_kg": 0},
        {"added_load_kg": 500.5},
        {"added_load_kg": float("nan")},
        {"exercise": {"name": " "}},
        {"exercise": {"name": "Hang", "description": "x" * 2001}},
        {"exercise": {"name": "Hang", "unknown": True}},
    ],
)
def test_set_extras_are_validated(extra):
    with pytest.raises(ValidationError):
        WorkoutDefinition.model_validate(DEFINITION_DATA | {"sets": [SET | extra]})


def test_versions_stored_before_plan_details_still_read():
    identity = WorkoutRow(id=uuid4(), owner_id=USER, active_version=1, created_at=NOW)
    row = VersionRow(
        workout_id=identity.id,
        version=1,
        name="Workout",
        description="",
        level=None,
        warmup_seconds=0,
        hangboard_id="board",
        hangboard_version=1,
        sets=[SET],
        created_at=NOW,
    )
    assert row.to_workout(identity).definition == DEFINITION


def test_unset_set_details_are_left_out_of_the_stored_document():
    session = Mock()
    repository = SqlWorkoutRepository(session)
    detailed = workout().model_copy(
        update={"definition": WorkoutDefinition.model_validate(DETAILED_DATA), "version": 2}
    )
    repository.add_workout(detailed)
    stored = session.add.call_args.args[0]
    assert isinstance(stored, VersionRow)
    assert (stored.description, stored.level, stored.warmup_seconds) == (
        "Short strength block.",
        "ADVANCED",
        300,
    )
    assert stored.sets[0]["technique"] == "HALF_CRIMP"
    assert stored.sets[1].keys() == SET.keys()
    assert stored.to_workout(WorkoutRow(active_version=2, owner_id=USER)).definition == (
        detailed.definition
    )


def test_mobile_round_trips_plan_details_and_set_extras(setup):
    body = setup.client.post("/api/v1/workouts", json=DETAILED_DATA).json()
    assert (body["description"], body["level"], body["warmup_seconds"]) == (
        "Short strength block.",
        "ADVANCED",
        300,
    )
    assert body["sets"][0]["exercise"] == DETAILED_SET["exercise"]
    assert body["sets"][0]["technique"] == "HALF_CRIMP"
    assert body["sets"][0]["added_load_kg"] == 2.5
    assert body["sets"][1]["technique"] is None


def test_request_fingerprint_is_unchanged_for_fields_left_at_defaults():
    # Retries keep their Idempotency-Key across a deployment that adds optional fields.
    before = json.dumps(DEFINITION_DATA, sort_keys=True, separators=(",", ":"))
    expected = hashlib.sha256(before.encode("utf-8")).hexdigest()
    explicit = DEFINITION_DATA | {"description": "", "level": None, "warmup_seconds": 0}
    assert _payload_hash(DEFINITION) == expected
    assert _payload_hash(WorkoutDefinition.model_validate(explicit)) == expected
    assert _payload_hash(WorkoutDefinition.model_validate(DETAILED_DATA)) != expected


def test_shared_scope_is_explicit_and_never_owns_private_data():
    assert owner_in(Shared.SCOPE) is None
    assert owner_in(USER) == USER
    shared, private = workout(None), workout(USER)
    assert shared.readable_in(USER) and not shared.writable_in(USER)
    assert shared.readable_in(Shared.SCOPE) and shared.writable_in(Shared.SCOPE)
    assert private.readable_in(USER) and private.writable_in(USER)
    assert not private.readable_in(Shared.SCOPE) and not private.readable_in(OTHER)


async def test_losing_a_concurrent_recording_upload_removes_its_object(setup):
    a = setup
    a.repository.attach_recording.return_value = False
    with pytest.raises(Conflict):
        await a.service.upload(uuid4(), USER, BytesIO(MP4))
    asset = a.store.put.call_args.args[0]
    a.store.delete.assert_awaited_once_with(asset.object_key)
    a.media_repository.commit.assert_not_awaited()


async def test_uploads_end_the_read_transaction_before_sending_the_object(setup):
    a = setup
    events = []
    a.repository.rollback.side_effect = lambda: events.append("release")
    a.catalog.rollback.side_effect = lambda: events.append("release")
    a.store.put.side_effect = lambda *_: events.append("put")
    a.catalog.lock_board.side_effect = lambda *_: events.append("lock")
    await a.service.upload(uuid4(), USER, BytesIO(MP4))
    await a.catalog_service.publish("board", BOARD.definition, BytesIO(PNG))
    assert events == ["release", "put", "release", "put", "lock"]


def test_board_list_loads_all_images_with_one_query(setup):
    a = setup
    other = BOARD.model_copy(update={"id": "other", "image_id": uuid4()})
    a.catalog.list_boards.return_value = [BOARD, other]
    a.catalog.images.return_value = {ASSET.id: ASSET, other.image_id: ASSET}
    response = a.client.get("/api/v1/hangboards")
    assert [item["id"] for item in response.json()] == ["board", "other"]
    a.catalog.images.assert_awaited_once_with([BOARD.image_id, other.image_id])


def test_workout_response_is_flat_with_grips_inside_each_set(setup):
    data = DEFINITION_DATA | {"sets": [SET | {"grips": [GRIP | {"fingers": ["RING", "MIDDLE"]}]}]}
    body = setup.client.post("/api/v1/workouts", json=data).json()
    assert body["sets"][0]["grips"][0]["fingers"] == ["MIDDLE", "RING"]
    assert body["sets"][0]["rest_after_set_seconds"] == 180
    assert {"id", "version", "active_version", "owner_id", "created_at"} <= body.keys()


async def test_board_delete_commits_rows_before_removing_images(setup):
    a = setup
    order = Mock()
    a.catalog.delete_board.return_value = ["image/1", "image/2"]
    a.catalog.commit.side_effect = lambda: order("commit")
    a.store.delete.side_effect = lambda key: order(key)
    await a.catalog_service.delete("board")
    a.catalog.lock_board.assert_awaited_once_with("board")
    assert order.call_args_list == [call("commit"), call("image/1"), call("image/2")]


async def test_unknown_or_used_board_is_not_deleted(setup):
    a = setup
    a.catalog.delete_board.return_value = []
    with pytest.raises(NotFound):
        await a.catalog_service.delete("missing")
    a.catalog.delete_board.side_effect = ResourceInUse
    with pytest.raises(ResourceInUse):
        await a.catalog_service.delete("board")
    a.catalog.commit.assert_not_awaited()
    a.store.delete.assert_not_awaited()


async def test_failed_object_removal_after_commit_is_logged_not_raised(setup, caplog):
    a = setup
    a.store.delete.side_effect = StorageUnavailable
    await a.catalog_service.delete("board")
    assert "Media removal failed key=image/example error_type=StorageUnavailable" in caplog.text


async def test_workout_delete_commits_before_removing_its_videos(setup):
    a = setup
    order = Mock()
    a.repository.workout.return_value = workout(None)
    a.repository.delete_workout.return_value = ["video/1"]
    a.repository.commit.side_effect = lambda: order("commit")
    a.store.delete.side_effect = lambda key: order(key)
    await a.service.delete(a.repository.workout.return_value.id, Shared.SCOPE)
    assert a.repository.workout.await_args.kwargs["lock"] is True
    assert order.call_args_list == [call("commit"), call("video/1")]


def test_admin_delete_routes_return_204_or_409_while_in_use(setup):
    a = setup
    a.repository.workout.return_value = workout(None)
    identity = a.repository.workout.return_value.id
    assert a.client.delete("/api/v1/admin/hangboards/board").status_code == 204
    assert a.client.delete(f"/api/v1/admin/workouts/{identity}").status_code == 204
    a.repository.delete_workout.assert_awaited_once_with(identity, None)
    a.catalog.delete_board.side_effect = ResourceInUse
    a.repository.delete_workout.side_effect = ResourceInUse
    for path in ("/api/v1/admin/hangboards/board", f"/api/v1/admin/workouts/{identity}"):
        result = a.client.delete(path)
        assert result.status_code == 409
        assert result.json() == {"detail": "Resource is still in use"}


def test_only_the_owner_deletes_a_private_workout_with_their_own_history(setup):
    a = setup
    identity = a.repository.workout.return_value.id
    assert a.client.delete(f"/api/v1/admin/workouts/{identity}").status_code == 404
    a.repository.workout.return_value = workout(OTHER)
    assert a.client.delete(f"/api/v1/workouts/{identity}").status_code == 404
    a.repository.workout.return_value = workout(None)
    assert a.client.delete(f"/api/v1/workouts/{identity}").status_code == 404
    a.repository.delete_workout.assert_not_awaited()
    a.repository.workout.return_value = workout(USER)
    assert a.client.delete(f"/api/v1/workouts/{identity}").status_code == 204
    a.repository.delete_workout.assert_awaited_once_with(identity, USER)
    assert a.client.delete("/api/v1/hangboards/board").status_code == 405
    a.catalog.delete_board.assert_not_awaited()


def test_shared_workout_video_is_uploaded_before_its_version_is_committed(setup):
    a = setup
    result = a.client.post("/api/v1/admin/workouts", data=FORM, files={"video": ("clip.mp4", MP4)})
    assert result.status_code == 201, result.text
    assert result.json()["has_video"] is True
    staged = a.repository.add_workout.call_args.args[0]
    asset = a.store.put.await_args.args[0]
    assert staged.video_id == asset.id
    assert asset.object_key.startswith("video/")
    a.repository.rollback.assert_awaited()
    a.media_repository.commit.assert_awaited_once()
    a.repository.commit.assert_not_awaited()


def test_new_versions_keep_replace_or_remove_the_active_video(setup):
    a = setup
    kept = uuid4()
    a.repository.workout.return_value = workout(None).model_copy(update={"video_id": kept})
    path = f"/api/v1/admin/workouts/{a.repository.workout.return_value.id}/versions"
    assert a.client.post(path, data=FORM).json()["has_video"] is True
    assert a.repository.add_workout.call_args.args[0].video_id == kept
    assert a.client.post(path, data=FORM | {"remove_video": "true"}).json()["has_video"] is False
    assert a.repository.add_workout.call_args.args[0].video_id is None
    result = a.client.post(path, data=FORM, files={"video": ("clip.mp4", MP4)})
    assert result.status_code == 201, result.text
    assert a.repository.add_workout.call_args.args[0].video_id not in (None, kept)
    # The identity is locked again inside the upload transaction.
    assert a.repository.workout.await_args.kwargs["lock"] is True
    both = a.client.post(
        path, data=FORM | {"remove_video": "true"}, files={"video": ("clip.mp4", MP4)}
    )
    assert both.status_code == 422


def test_invalid_shared_workout_form_is_a_sanitized_422(setup):
    response = setup.client.post(
        "/api/v1/admin/workouts", data={"definition": '{"name": "secret-input"'}
    )
    assert response.status_code == 422
    assert "secret-input" not in response.text
    setup.repository.add_workout.assert_not_called()


def test_video_link_is_issued_only_for_versions_with_a_video(setup):
    a = setup
    a.repository.workout.return_value = workout(None).model_copy(update={"video_id": ASSET.id})
    identity = a.repository.workout.return_value.id
    for base in ("/api/v1", "/api/v1/admin"):
        result = a.client.get(f"{base}/workouts/{identity}/video?version=1")
        assert result.status_code == 200
        assert result.headers["cache-control"] == "no-store"
        assert result.json()["url"] == "https://private.example/signed"
    a.repository.workout.return_value = workout(None)
    assert a.client.get(f"/api/v1/workouts/{identity}/video").status_code == 404
