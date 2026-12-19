"""Workout versioning and ownership checks for definitions and execution history."""

import logging
from collections.abc import Awaitable, Callable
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
    MediaWriteRejected,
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

    async def find_workout_by_create_key(self, key: str) -> tuple[Workout, str | None] | None:
        """Return a previously created workout and its request hash."""

    async def find_workout_version_by_operation(
        self, key: str
    ) -> tuple[Workout, str | None] | None:
        """Return a previously created immutable version and its request hash."""

    async def find_execution_by_operation(self, key: str) -> tuple[Execution, str | None] | None:
        """Return a previously recorded execution and its request hash."""

    def add_workout(
        self,
        workout: Workout,
        *,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> None:
        """Stage a version, and the identity for version 1, without I/O."""

    async def activate(self, workout_id: UUID, version: int) -> None:
        """Point the workout at an existing version within the current transaction."""

    async def delete_workout(
        self, workout_id: UUID, history_owner: UUID | None = None
    ) -> list[str]:
        """Delete the identity, every version and their media rows in the current transaction.

        With history_owner, that user's executions of the workout and their recordings are
        deleted first. Returns the object keys of all deleted media. Raises ResourceInUse when
        any other execution references one of the versions.
        """

    async def video(self, workout: Workout) -> MediaAsset:
        """Metadata of the version's video; the service checks one is attached."""

    async def commit(self) -> None:
        """Commit staged changes; raise MediaWriteRejected if the database rejects them."""

    async def rollback(self) -> None:
        """End the current transaction, releasing its connection."""

    async def list_executions(self, owner_id: UUID, limit: int, offset: int) -> list[Execution]:
        """One user's executions, most recently performed first."""

    async def execution(self, execution_id: UUID) -> Execution | None:
        """One execution regardless of owner; callers check access."""

    def add_execution(
        self,
        execution: Execution,
        *,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> None:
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

    async def _created_before(
        self, idempotency_key: str, scope: Scope, payload_hash: str | None
    ) -> Workout | None:
        """The workout an earlier create with this key committed; Conflict for another payload."""
        existing = await self.repository.find_workout_by_create_key(idempotency_key)
        if existing is None:
            return None
        workout, stored_hash = existing
        if not workout.writable_in(scope) or stored_hash != payload_hash:
            raise Conflict
        return workout

    async def _versioned_before(
        self, idempotency_key: str, scope: Scope, payload_hash: str | None
    ) -> Workout | None:
        """The version an earlier edit with this key committed; Conflict for another payload."""
        existing = await self.repository.find_workout_version_by_operation(idempotency_key)
        if existing is None:
            return None
        workout, stored_hash = existing
        if not workout.writable_in(scope) or stored_hash != payload_hash:
            raise Conflict
        return workout

    async def _recorded_before(
        self, idempotency_key: str, user_id: UUID, payload_hash: str | None
    ) -> Execution | None:
        """The entry an earlier record with this key committed; Conflict for another payload."""
        existing = await self.repository.find_execution_by_operation(idempotency_key)
        if existing is None:
            return None
        execution, stored_hash = existing
        if execution.user_id != user_id or stored_hash != payload_hash:
            raise Conflict
        return execution

    async def _after_lost_race[T](
        self, idempotency_key: str | None, replay: Callable[[str], Awaitable[T | None]]
    ) -> T | None:
        """After a rejected commit, the result a concurrent request with the same key stored.

        Both requests passed the key lookup before either committed, so the unique key rejected
        the second insert. None when the rejection had another cause; the caller re-raises it.
        """
        if idempotency_key is None:
            return None
        await self.repository.rollback()
        return await replay(idempotency_key)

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

    async def create(
        self,
        definition: WorkoutDefinition,
        scope: Scope,
        video: BinaryIO | None = None,
        *,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> Workout:
        """Validate against the board version and commit version 1 owned by the scope.

        An optional video is uploaded before the version is written; see MediaService.save.
        """
        if idempotency_key is not None:
            replay = await self._created_before(idempotency_key, scope, payload_hash)
            if replay is not None:
                return replay
        await self._validate(definition)
        workout = Workout(
            id=uuid4(),
            version=1,
            active_version=1,
            owner_id=owner_in(scope),
            definition=definition,
            created_at=self.clock(),
        )
        if video is None:
            self.repository.add_workout(
                workout, idempotency_key=idempotency_key, payload_hash=payload_hash
            )
            try:
                await self.repository.commit()
            except MediaWriteRejected:
                replay = await self._after_lost_race(
                    idempotency_key, lambda key: self._created_before(key, scope, payload_hash)
                )
                if replay is None:
                    raise
                return replay
        else:
            # End the validation read so no connection is held during the upload.
            await self.repository.rollback()

            async def attach(asset: MediaAsset) -> None:
                nonlocal workout
                workout = workout.model_copy(update={"video_id": asset.id})
                self.repository.add_workout(
                    workout, idempotency_key=idempotency_key, payload_hash=payload_hash
                )

            await self.media.save(MediaKind.VIDEO, video, attach)
        logger.info("Workout created workout_id=%s shared=%s", workout.id, workout.owner_id is None)
        return workout

    async def edit(
        self,
        workout_id: UUID,
        definition: WorkoutDefinition,
        scope: Scope,
        video: BinaryIO | None = None,
        *,
        keep_video: bool = True,
        expected_version: int | None = None,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> Workout:
        """Commit the definition as version max+1 and activate it.

        Without a new video the version keeps the active version's video, unless keep_video is
        False. A new video is uploaded first; the identity is then locked again for the write.
        """
        if idempotency_key is not None:
            replay = await self._versioned_before(idempotency_key, scope, payload_hash)
            if replay is not None:
                return replay
        previous = await self.workout(workout_id, scope, write=True)
        if idempotency_key is not None:
            # A request with this key may have committed while this one waited for the lock; its
            # version is now active, so If-Match alone would report a conflict.
            replay = await self._versioned_before(idempotency_key, scope, payload_hash)
            if replay is not None:
                await self.repository.rollback()
                return replay
        if expected_version is not None and previous.active_version != expected_version:
            raise Conflict
        await self._validate(definition)
        if video is None:
            video_id = previous.video_id if keep_video else None
            workout = await self._stage_version(
                workout_id,
                definition,
                previous.owner_id,
                video_id,
                idempotency_key=idempotency_key,
                payload_hash=payload_hash,
            )
            try:
                await self.repository.commit()
            except MediaWriteRejected:
                replay = await self._after_lost_race(
                    idempotency_key, lambda key: self._versioned_before(key, scope, payload_hash)
                )
                if replay is None:
                    raise
                return replay
        else:
            # Release the row lock and connection during the upload; attach locks again.
            await self.repository.rollback()
            staged: list[Workout] = []

            async def attach(asset: MediaAsset) -> None:
                current = await self.workout(workout_id, scope, write=True)
                staged.append(
                    await self._stage_version(
                        workout_id,
                        definition,
                        current.owner_id,
                        asset.id,
                        idempotency_key=idempotency_key,
                        payload_hash=payload_hash,
                    )
                )

            await self.media.save(MediaKind.VIDEO, video, attach)
            workout = staged[0]
        logger.info("Workout version created workout_id=%s version=%s", workout_id, workout.version)
        return workout

    async def _stage_version(
        self,
        workout_id: UUID,
        definition: WorkoutDefinition,
        owner_id: UUID | None,
        video_id: UUID | None,
        *,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> Workout:
        version = await self.repository.next_version(workout_id)
        workout = Workout(
            id=workout_id,
            version=version,
            active_version=version,
            owner_id=owner_id,
            definition=definition,
            created_at=self.clock(),
            video_id=video_id,
        )
        self.repository.add_workout(
            workout, idempotency_key=idempotency_key, payload_hash=payload_hash
        )
        await self.repository.activate(workout_id, version)
        return workout

    async def video(self, workout_id: UUID, scope: Scope, version: int | None = None) -> MediaLink:
        """A fresh signed URL for a readable version's video; NotFound when it has none."""
        workout = await self.workout(workout_id, scope, version)
        if workout.video_id is None:
            raise NotFound
        return await self.media.read_link(await self.repository.video(workout))

    async def delete(self, workout_id: UUID, scope: Scope) -> None:
        """Delete the workout with every version in one commit, then remove its media.

        A private workout takes its owner's executions and recordings with it. A shared workout
        raises ResourceInUse once anyone has performed it, so other users' history is never lost.
        """
        workout = await self.workout(workout_id, scope, write=True)
        keys = await self.repository.delete_workout(workout_id, workout.owner_id)
        await self.repository.commit()
        logger.info("Workout deleted workout_id=%s shared=%s", workout_id, workout.owner_id is None)
        await self.media.remove(keys)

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
        self,
        workout_id: UUID,
        version: int,
        performed_at: datetime,
        user_id: UUID,
        *,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> Execution:
        """Commit a history entry for a readable version, allowing small client clock drift."""
        if idempotency_key is not None:
            replay = await self._recorded_before(idempotency_key, user_id, payload_hash)
            if replay is not None:
                return replay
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
        self.repository.add_execution(
            execution, idempotency_key=idempotency_key, payload_hash=payload_hash
        )
        try:
            await self.repository.commit()
        except MediaWriteRejected:
            replay = await self._after_lost_race(
                idempotency_key, lambda key: self._recorded_before(key, user_id, payload_hash)
            )
            if replay is None:
                raise
            return replay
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
