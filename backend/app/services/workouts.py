"""Workout versioning and ownership checks for definitions and execution history."""

import logging
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime
from typing import BinaryIO, Protocol
from uuid import UUID, uuid4

from app.domain.media import MediaAsset, MediaKind, MediaLink
from app.domain.training import (
    Execution,
    Scope,
    Workout,
    WorkoutDefinition,
    owner_in,
    performed_in_past,
)
from app.services.catalog import CatalogRepository
from app.services.errors import (
    Conflict,
    ForeignHold,
    FutureExecution,
    NotFound,
    UnknownBoardVersion,
)
from app.services.media import MediaService

logger = logging.getLogger(__name__)


class WorkoutRepository(Protocol):
    """Version writes use the same transaction and a locked workout identity."""

    async def list_workouts(self, owner_id: UUID | None, limit: int, offset: int) -> list[Workout]:
        """Active versions of shared workouts plus, with owner_id, that owner's."""

    async def workout(
        self, workout_id: UUID, version: int | None = None, *, lock: bool = False
    ) -> Workout | None:
        """One version, the active by default; lock=True locks the identity until commit."""

    async def versions(self, workout_id: UUID) -> list[Workout]:
        """All versions of an existing workout, oldest first."""

    async def next_version(self, workout_id: UUID) -> int:
        """One above the highest version number ever used for this workout."""

    def add_workout(self, workout: Workout) -> None:
        """Stage a version, and the identity for version 1, without I/O."""

    async def activate(self, workout_id: UUID, version: int) -> None:
        """Point the workout at an existing version within the current transaction."""

    async def commit(self) -> None:
        """Commit staged changes; raise MediaWriteRejected if the database rejects them."""

    async def rollback(self) -> None:
        """End the current transaction, releasing its connection."""

    async def list_executions(self, owner_id: UUID, limit: int, offset: int) -> list[Execution]:
        """One user's executions, most recently performed first."""

    async def execution(self, execution_id: UUID) -> Execution | None:
        """One execution regardless of owner; callers check access."""

    def add_execution(self, execution: Execution) -> None:
        """Stage an execution without I/O."""

    async def attach_recording(self, execution_id: UUID, asset_id: UUID) -> bool:
        """Attach only if the execution has no recording yet; report whether it was attached."""

    async def recording(self, execution: Execution) -> MediaAsset:
        """Metadata of the attached recording."""


@dataclass(slots=True)
class WorkoutService:
    """Shared scope covers shared definitions only; private data always requires its owner."""

    repository: WorkoutRepository
    catalog: CatalogRepository
    media: MediaService
    clock: Callable[[], datetime]

    async def _validate(self, definition: WorkoutDefinition) -> None:
        board = await self.catalog.board(definition.hangboard_id, definition.hangboard_version)
        if board is None:
            raise UnknownBoardVersion
        if not definition.uses_holds_from(board):
            raise ForeignHold

    async def workouts(self, scope: Scope, limit: int, offset: int) -> list[Workout]:
        """Active versions visible in the scope, newest first."""
        return await self.repository.list_workouts(owner_in(scope), limit, offset)

    async def workout(
        self, workout_id: UUID, scope: Scope, version: int | None = None, *, write: bool = False
    ) -> Workout:
        """Return a version visible in the scope; with write, also lock it and require ownership."""
        workout = await self.repository.workout(workout_id, version, lock=write)
        if workout is None or not workout.readable_in(scope):
            raise NotFound
        if write and not workout.writable_in(scope):
            raise NotFound
        return workout

    async def create(self, definition: WorkoutDefinition, scope: Scope) -> Workout:
        """Validate against the board version and commit version 1 owned by the scope."""
        await self._validate(definition)
        workout = Workout(
            id=uuid4(),
            version=1,
            active_version=1,
            owner_id=owner_in(scope),
            definition=definition,
            created_at=self.clock(),
        )
        self.repository.add_workout(workout)
        await self.repository.commit()
        logger.info("Workout created workout_id=%s shared=%s", workout.id, workout.owner_id is None)
        return workout

    async def edit(self, workout_id: UUID, definition: WorkoutDefinition, scope: Scope) -> Workout:
        """Commit the definition as version max+1 and activate it."""
        previous = await self.workout(workout_id, scope, write=True)
        await self._validate(definition)
        version = await self.repository.next_version(workout_id)
        workout = Workout(
            id=workout_id,
            version=version,
            active_version=version,
            owner_id=previous.owner_id,
            definition=definition,
            created_at=self.clock(),
        )
        self.repository.add_workout(workout)
        await self.repository.activate(workout_id, version)
        await self.repository.commit()
        logger.info("Workout version created workout_id=%s version=%s", workout_id, version)
        return workout

    async def versions(self, workout_id: UUID, scope: Scope) -> list[Workout]:
        """All versions of a workout readable in the scope."""
        await self.workout(workout_id, scope)
        return await self.repository.versions(workout_id)

    async def restore(self, workout_id: UUID, version: int, scope: Scope) -> Workout:
        """Commit a new active-version pointer; versions themselves are never modified."""
        await self.workout(workout_id, scope, write=True)
        selected = await self.workout(workout_id, scope, version)
        await self.repository.activate(workout_id, version)
        await self.repository.commit()
        logger.info("Workout restored workout_id=%s version=%s", workout_id, version)
        return selected.model_copy(update={"active_version": version})

    async def record(
        self, workout_id: UUID, version: int, performed_at: datetime, user_id: UUID
    ) -> Execution:
        """Commit a history entry for a readable version, allowing small client clock drift."""
        await self.workout(workout_id, user_id, version)
        now = self.clock()
        if not performed_in_past(performed_at, now):
            raise FutureExecution
        execution = Execution(
            id=uuid4(),
            user_id=user_id,
            workout_id=workout_id,
            workout_version=version,
            performed_at=performed_at,
            created_at=now,
        )
        self.repository.add_execution(execution)
        await self.repository.commit()
        logger.info("Workout execution recorded execution_id=%s", execution.id)
        return execution

    async def executions(self, user_id: UUID, limit: int, offset: int) -> list[Execution]:
        """The user's own executions, most recently performed first."""
        return await self.repository.list_executions(user_id, limit, offset)

    async def execution(self, execution_id: UUID, user_id: UUID) -> Execution:
        """One of the user's executions; NotFound for anyone else's."""
        execution = await self.repository.execution(execution_id)
        if execution is None or execution.user_id != user_id:
            raise NotFound
        return execution

    async def upload(self, execution_id: UUID, user_id: UUID, source: BinaryIO) -> MediaAsset:
        """Store and attach the owner's first recording.

        Raises Conflict when one is already attached, including after losing a concurrent upload;
        the losing object is then removed from storage.
        """
        execution = await self.execution(execution_id, user_id)
        if execution.recording_id is not None:
            raise Conflict
        # End the read transaction so no connection or lock is held during the upload.
        await self.repository.rollback()

        async def attach(asset: MediaAsset) -> None:
            # A concurrent upload may have won since the check; save then removes this object.
            if not await self.repository.attach_recording(execution_id, asset.id):
                raise Conflict

        return await self.media.save(MediaKind.RECORDING, source, attach)

    async def recording(self, execution_id: UUID, user_id: UUID) -> MediaLink:
        """A fresh signed URL for the user's recording; NotFound when none is attached."""
        execution = await self.execution(execution_id, user_id)
        if execution.recording_id is None:
            raise NotFound
        return await self.media.read_link(await self.repository.recording(execution))
