"""Separate mobile and admin authorization over the same workout operations."""

import hashlib
import json
from collections.abc import Callable
from datetime import datetime
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Form, Header, Path, Query, Response, UploadFile
from fastapi.exceptions import RequestValidationError
from pydantic import AwareDatetime, Field

from app.api.deps import (
    DefinitionForm,
    Limit,
    Offset,
    get_workout_service,
    parse_form,
    require_admin,
    require_mobile,
)
from app.domain.auth import User
from app.domain.media import MediaLink
from app.domain.training import (
    Definition,
    Execution,
    Scope,
    Shared,
    Workout,
    WorkoutDefinition,
)
from app.services.workouts import WorkoutService

Service = Annotated[WorkoutService, Depends(get_workout_service)]


def _payload_hash(value: Definition) -> str:
    """Stable request fingerprint used to reject key reuse with another body.

    Fields left at their defaults are excluded, so adding an optional field does not change the
    fingerprint of a retried request stored before the field existed.
    """
    payload = json.dumps(
        value.model_dump(mode="json", exclude_defaults=True), sort_keys=True, separators=(",", ":")
    ).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


class WorkoutResponse(WorkoutDefinition):
    """Keep the mobile definition flat while exposing its version, ownership and video flag."""

    id: UUID
    version: int
    active_version: int
    owner_id: UUID | None
    created_at: datetime
    has_video: bool


def _response(workout: Workout) -> WorkoutResponse:
    return WorkoutResponse(
        **workout.definition.model_dump(),
        id=workout.id,
        version=workout.version,
        active_version=workout.active_version,
        owner_id=workout.owner_id,
        created_at=workout.created_at,
        has_video=workout.video_id is not None,
    )


async def _private_actor(user_id: Annotated[UUID, Depends(require_mobile)]) -> Scope:
    return user_id


async def _shared_actor(user: Annotated[User, Depends(require_admin)]) -> Scope:
    return Shared.SCOPE


def workout_router(actor: Callable[..., object]) -> APIRouter:
    """Mount identical read and restore operations with a router-specific authorization policy.

    Writes differ per channel: mobile sends JSON, the panel sends multipart with an optional video.
    """
    router = APIRouter(prefix="/workouts", tags=["workouts"], dependencies=[Depends(actor)])

    @router.get("")
    async def workouts(
        service: Service,
        caller: Annotated[Scope, Depends(actor)],
        limit: Limit = 50,
        offset: Offset = 0,
    ) -> list[WorkoutResponse]:
        """List active versions, newest first: shared and own on mobile, shared in the panel."""
        return [_response(item) for item in await service.workouts(caller, limit, offset)]

    @router.get("/{workout_id}")
    async def workout(
        workout_id: UUID,
        service: Service,
        caller: Annotated[Scope, Depends(actor)],
        version: Annotated[int | None, Query(gt=0, le=2_147_483_647)] = None,
    ) -> WorkoutResponse:
        """Return one version, the active one by default; inaccessible workouts are 404."""
        return _response(await service.workout(workout_id, caller, version))

    @router.get("/{workout_id}/video")
    async def video(
        workout_id: UUID,
        service: Service,
        caller: Annotated[Scope, Depends(actor)],
        response: Response,
        version: Annotated[int | None, Query(gt=0, le=2_147_483_647)] = None,
    ) -> MediaLink:
        """Issue a short-lived signed URL for a version's video, the active one by default."""
        response.headers["Cache-Control"] = "no-store"
        return await service.video(workout_id, caller, version)

    @router.get("/{workout_id}/versions")
    async def versions(
        workout_id: UUID, service: Service, caller: Annotated[Scope, Depends(actor)]
    ) -> list[WorkoutResponse]:
        """List every immutable version of an accessible workout, oldest first."""
        return [_response(item) for item in await service.versions(workout_id, caller)]

    @router.put("/{workout_id}/active-version/{version}")
    async def restore(
        workout_id: UUID,
        version: Annotated[int, Path(gt=0, le=2_147_483_647)],
        service: Service,
        caller: Annotated[Scope, Depends(actor)],
    ) -> WorkoutResponse:
        """Make an existing version active again without changing or deleting any version."""
        return _response(await service.restore(workout_id, version, caller))

    return router


router = workout_router(_private_actor)
admin_router = workout_router(_shared_actor)
Private = Annotated[Scope, Depends(_private_actor)]


@router.post("", status_code=201)
async def create(
    definition: WorkoutDefinition,
    service: Service,
    caller: Private,
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key", max_length=128)] = None,
) -> WorkoutResponse:
    """Create version 1; retries with the same key and payload return the original result."""
    return _response(
        await service.create(
            definition,
            caller,
            idempotency_key=idempotency_key,
            payload_hash=_payload_hash(definition) if idempotency_key is not None else None,
        )
    )


@router.delete("/{workout_id}", status_code=204)
async def delete(workout_id: UUID, service: Service, caller: Private) -> None:
    """Delete the caller's private workout together with their executions and recordings of it."""
    await service.delete(workout_id, caller)


@router.post("/{workout_id}/versions", status_code=201)
async def edit(
    workout_id: UUID,
    definition: WorkoutDefinition,
    service: Service,
    caller: Private,
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key", max_length=128)] = None,
    expected_version: Annotated[int | None, Header(alias="If-Match", gt=0)] = None,
) -> WorkoutResponse:
    """Append a version only when the client's base version is still active."""
    return _response(
        await service.edit(
            workout_id,
            definition,
            caller,
            expected_version=expected_version,
            idempotency_key=idempotency_key,
            payload_hash=_payload_hash(definition) if idempotency_key is not None else None,
        )
    )


@admin_router.post("", status_code=201)
async def create_shared(
    service: Service, definition: DefinitionForm, video: UploadFile | None = None
) -> WorkoutResponse:
    """Create version 1 of a shared workout from a JSON `definition` field and an optional MP4."""
    parsed = parse_form(WorkoutDefinition, definition)
    return _response(
        await service.create(parsed, Shared.SCOPE, None if video is None else video.file)
    )


@admin_router.post("/{workout_id}/versions", status_code=201)
async def edit_shared(
    workout_id: UUID,
    service: Service,
    definition: DefinitionForm,
    video: UploadFile | None = None,
    remove_video: Annotated[bool, Form()] = False,
) -> WorkoutResponse:
    """Save a new active version; without `video` it keeps the active version's video.

    `remove_video` saves the version without a video and cannot be combined with `video`.
    """
    if video is not None and remove_video:
        raise RequestValidationError(
            [{"loc": ("body", "remove_video"), "msg": "Conflicts with video", "type": "conflict"}]
        )
    parsed = parse_form(WorkoutDefinition, definition)
    source = None if video is None else video.file
    return _response(
        await service.edit(workout_id, parsed, Shared.SCOPE, source, keep_video=not remove_video)
    )


@admin_router.delete("/{workout_id}", status_code=204)
async def delete_shared(workout_id: UUID, service: Service) -> None:
    """Delete a shared workout with every version and video; 409 once anyone performed it."""
    await service.delete(workout_id, Shared.SCOPE)


execution_router = APIRouter(
    prefix="/executions", tags=["history"], dependencies=[Depends(require_mobile)]
)
Owner = Annotated[UUID, Depends(require_mobile)]


class ExecutionRequest(Definition):
    """The version the user actually performed, not necessarily today's active version."""

    workout_id: UUID
    workout_version: Annotated[int, Field(strict=True, gt=0, le=2_147_483_647)]
    performed_at: AwareDatetime


class RecordingResponse(Definition):
    """Metadata identifying the recording attached to an execution."""

    id: UUID
    created_at: datetime


@execution_router.get("")
async def executions(
    owner: Owner, service: Service, limit: Limit = 50, offset: Offset = 0
) -> list[Execution]:
    """List the caller's own executions, most recently performed first."""
    return await service.executions(owner, limit, offset)


@execution_router.post("", status_code=201)
async def record(
    body: ExecutionRequest,
    owner: Owner,
    service: Service,
    idempotency_key: Annotated[str | None, Header(alias="Idempotency-Key", max_length=128)] = None,
) -> Execution:
    """Add a history entry; repeat submissions with the same key do not duplicate it."""
    return await service.record(
        body.workout_id,
        body.workout_version,
        body.performed_at,
        owner,
        idempotency_key=idempotency_key,
        payload_hash=_payload_hash(body) if idempotency_key is not None else None,
    )


@execution_router.get("/{execution_id}")
async def execution(execution_id: UUID, owner: Owner, service: Service) -> Execution:
    """Return one of the caller's own executions; anyone else's is 404."""
    return await service.execution(execution_id, owner)


@execution_router.post("/{execution_id}/recording", status_code=201)
async def upload(
    execution_id: UUID, file: UploadFile, owner: Owner, service: Service
) -> RecordingResponse:
    """Attach the optional MP4 recording once; a second or concurrent losing upload gets 409."""
    asset = await service.upload(execution_id, owner, file.file)
    return RecordingResponse(id=asset.id, created_at=asset.created_at)


@execution_router.get("/{execution_id}/recording")
async def recording(
    execution_id: UUID, owner: Owner, service: Service, response: Response
) -> MediaLink:
    """Issue a short-lived signed URL for the caller's recording; 404 when none is attached."""
    response.headers["Cache-Control"] = "no-store"
    return await service.recording(execution_id, owner)
