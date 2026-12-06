"""Separate mobile and admin authorization over the same workout operations."""

from collections.abc import Callable
from datetime import datetime
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Path, Query, Response, UploadFile
from pydantic import AwareDatetime, Field

from app.api.deps import Limit, Offset, get_workout_service, require_admin, require_mobile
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


class WorkoutResponse(WorkoutDefinition):
    """Keep the mobile definition flat while exposing its version and ownership."""

    id: UUID
    version: int
    active_version: int
    owner_id: UUID | None
    created_at: datetime


def _response(workout: Workout) -> WorkoutResponse:
    return WorkoutResponse(
        **workout.definition.model_dump(),
        id=workout.id,
        version=workout.version,
        active_version=workout.active_version,
        owner_id=workout.owner_id,
        created_at=workout.created_at,
    )


async def _private_actor(user_id: Annotated[UUID, Depends(require_mobile)]) -> Scope:
    return user_id


async def _shared_actor(user: Annotated[User, Depends(require_admin)]) -> Scope:
    return Shared.SCOPE


def workout_router(actor: Callable[..., object]) -> APIRouter:
    """Mount identical definition operations with a fixed, router-specific authorization policy."""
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

    @router.post("", status_code=201)
    async def create(
        definition: WorkoutDefinition,
        service: Service,
        caller: Annotated[Scope, Depends(actor)],
    ) -> WorkoutResponse:
        """Create version 1: private to the caller on mobile, shared when created in the panel."""
        return _response(await service.create(definition, caller))

    @router.get("/{workout_id}")
    async def workout(
        workout_id: UUID,
        service: Service,
        caller: Annotated[Scope, Depends(actor)],
        version: Annotated[int | None, Query(gt=0, le=2_147_483_647)] = None,
    ) -> WorkoutResponse:
        """Return one version, the active one by default; inaccessible workouts are 404."""
        return _response(await service.workout(workout_id, caller, version))

    @router.post("/{workout_id}/versions", status_code=201)
    async def edit(
        workout_id: UUID,
        definition: WorkoutDefinition,
        service: Service,
        caller: Annotated[Scope, Depends(actor)],
    ) -> WorkoutResponse:
        """Save the full definition as a new active version; earlier versions stay unchanged."""
        return _response(await service.edit(workout_id, definition, caller))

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
async def record(body: ExecutionRequest, owner: Owner, service: Service) -> Execution:
    """Add a history entry: the caller performed this exact workout version at `performed_at`.

    The time may be at most 5 minutes ahead of the server clock. The recording is uploaded
    separately and is optional.
    """
    return await service.record(body.workout_id, body.workout_version, body.performed_at, owner)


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
