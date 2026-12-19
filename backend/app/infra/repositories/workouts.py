"""PostgreSQL workout identities, immutable versions and private execution history."""

from datetime import datetime
from typing import Any
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    DateTime,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    String,
    delete,
    func,
    or_,
    select,
    update,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Mapped, mapped_column
from sqlalchemy.sql.elements import ColumnElement

from app.domain.media import MediaAsset
from app.domain.training import Execution, Workout, WorkoutDefinition
from app.infra.db import Base
from app.infra.repositories.media import MediaRow, SqlMediaRepository
from app.services.errors import ResourceInUse


class WorkoutRow(Base):
    """An ownerless identity is a shared workout; private ownership never changes."""

    __tablename__ = "workouts"
    __table_args__ = (
        ForeignKeyConstraint(
            ["id", "active_version"],
            ["workout_versions.workout_id", "workout_versions.version"],
            name="fk_workouts_active_version",
            use_alter=True,
            deferrable=True,
            initially="DEFERRED",
        ),
    )

    id: Mapped[UUID] = mapped_column(primary_key=True)
    owner_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"), index=True)
    active_version: Mapped[int]
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    create_idempotency_key: Mapped[str | None] = mapped_column(String(128), unique=True)
    create_payload_hash: Mapped[str | None] = mapped_column(String(64))


class VersionRow(Base):
    """An immutable definition, written once and always read whole.

    Sets and their grips are a JSONB document validated by the domain model on write and read;
    grips cannot go stale because board versions and their holds are immutable too.
    """

    __tablename__ = "workout_versions"
    __table_args__ = (
        CheckConstraint("version > 0", name="positive_version"),
        # CASE keeps jsonb_array_length from erroring on a non-array value.
        CheckConstraint(
            "CASE WHEN jsonb_typeof(sets) = 'array' "
            "THEN jsonb_array_length(sets) BETWEEN 1 AND 100 ELSE false END",
            name="valid_sets",
        ),
        ForeignKeyConstraint(
            ["hangboard_id", "hangboard_version"], ["hangboards.id", "hangboards.version"]
        ),
        CheckConstraint(
            "level IS NULL OR level IN ('BEGINNER','INTERMEDIATE','ADVANCED')", name="valid_level"
        ),
        CheckConstraint("warmup_seconds BETWEEN 0 AND 86400", name="valid_warmup"),
    )

    workout_id: Mapped[UUID] = mapped_column(
        ForeignKey("workouts.id", deferrable=True, initially="DEFERRED"), primary_key=True
    )
    version: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(160))
    # Server defaults let the previous app version insert rows during a deployment.
    description: Mapped[str] = mapped_column(String(2000), server_default="")
    level: Mapped[str | None] = mapped_column(String(12))
    warmup_seconds: Mapped[int] = mapped_column(server_default="0")
    hangboard_id: Mapped[str] = mapped_column(String(80))
    hangboard_version: Mapped[int]
    sets: Mapped[list[dict[str, Any]]] = mapped_column(JSONB)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    # Versions of one workout may share a video; other workouts never reference it.
    video_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("media_assets.id", deferrable=True, initially="DEFERRED")
    )
    operation_idempotency_key: Mapped[str | None] = mapped_column(String(128), unique=True)
    operation_payload_hash: Mapped[str | None] = mapped_column(String(64))

    def to_workout(self, identity: WorkoutRow) -> Workout:
        """Combine this version with its identity; the JSONB sets are revalidated."""
        return Workout(
            id=self.workout_id,
            version=self.version,
            active_version=identity.active_version,
            owner_id=identity.owner_id,
            created_at=self.created_at,
            video_id=self.video_id,
            definition=WorkoutDefinition.model_validate(
                {
                    "name": self.name,
                    "description": self.description,
                    "level": self.level,
                    "warmup_seconds": self.warmup_seconds,
                    "hangboard_id": self.hangboard_id,
                    "hangboard_version": self.hangboard_version,
                    "sets": self.sets,
                }
            ),
        )


class ExecutionRow(Base):
    """A recording and history entry belong to the performer, including for shared plans."""

    __tablename__ = "workout_executions"
    __table_args__ = (
        ForeignKeyConstraint(
            ["workout_id", "workout_version"],
            ["workout_versions.workout_id", "workout_versions.version"],
        ),
        # Serves the per-user history ordered by performed time (scanned backwards).
        Index("ix_workout_executions_user_id_performed_at", "user_id", "performed_at"),
    )

    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    workout_id: Mapped[UUID]
    workout_version: Mapped[int]
    performed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    recording_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("media_assets.id", deferrable=True, initially="DEFERRED"), unique=True
    )
    operation_idempotency_key: Mapped[str | None] = mapped_column(String(128), unique=True)
    operation_payload_hash: Mapped[str | None] = mapped_column(String(64))

    def to_execution(self) -> Execution:
        """Map to the domain value; recording_id stays None until an upload succeeds."""
        return Execution.model_validate(self, from_attributes=True)


class SqlWorkoutRepository(SqlMediaRepository):
    """Stage writes in the shared request transaction; services decide when to commit."""

    async def list_workouts(self, owner_id: UUID | None, limit: int, offset: int) -> list[Workout]:
        """Active versions of shared and, with owner_id, that owner's workouts; newest first."""
        visible: ColumnElement[bool] = WorkoutRow.owner_id.is_(None)
        if owner_id is not None:
            visible = or_(visible, WorkoutRow.owner_id == owner_id)
        rows = (
            await self._session.execute(
                select(WorkoutRow, VersionRow)
                .join(
                    VersionRow,
                    (VersionRow.workout_id == WorkoutRow.id)
                    & (VersionRow.version == WorkoutRow.active_version),
                )
                .where(visible)
                .order_by(WorkoutRow.created_at.desc(), WorkoutRow.id)
                .limit(limit)
                .offset(offset)
            )
        ).all()
        return [version.to_workout(identity) for identity, version in rows]

    async def workout(
        self, workout_id: UUID, version: int | None = None, *, lock: bool = False
    ) -> Workout | None:
        """Load the identity (FOR UPDATE with lock) and one version, the active by default."""
        query = select(WorkoutRow).where(WorkoutRow.id == workout_id)
        if lock:
            query = query.with_for_update()
        identity = await self._session.scalar(query)
        if identity is None:
            return None
        row = await self._session.scalar(
            select(VersionRow).where(
                VersionRow.workout_id == workout_id,
                VersionRow.version == (identity.active_version if version is None else version),
            )
        )
        return None if row is None else row.to_workout(identity)

    async def versions(self, workout_id: UUID) -> list[Workout]:
        """Every version of an existing workout, oldest first."""
        identity = (
            await self._session.scalars(select(WorkoutRow).where(WorkoutRow.id == workout_id))
        ).one()
        versions = await self._session.scalars(
            select(VersionRow)
            .where(VersionRow.workout_id == workout_id)
            .order_by(VersionRow.version)
        )
        return [version.to_workout(identity) for version in versions]

    async def next_version(self, workout_id: UUID) -> int:
        """One above the highest number ever used, so numbers are never reused."""
        maximum = await self._session.scalar(
            select(func.max(VersionRow.version)).where(VersionRow.workout_id == workout_id)
        )
        return int(maximum or 0) + 1

    async def find_workout_by_create_key(
        self, key: str
    ) -> tuple[Workout, str | None] | None:
        """Find a previously committed first-version create operation."""
        row = await self._session.scalar(
            select(WorkoutRow).where(WorkoutRow.create_idempotency_key == key)
        )
        if row is None:
            return None
        version = await self._session.scalar(
            select(VersionRow).where(
                VersionRow.workout_id == row.id, VersionRow.version == 1
            )
        )
        return None if version is None else (version.to_workout(row), row.create_payload_hash)

    async def find_workout_version_by_operation(
        self, key: str
    ) -> tuple[Workout, str | None] | None:
        """Find an immutable version created by a previously acknowledged operation."""
        result = (
            await self._session.execute(
                select(WorkoutRow, VersionRow)
                .join(VersionRow, VersionRow.workout_id == WorkoutRow.id)
                .where(VersionRow.operation_idempotency_key == key)
            )
        ).one_or_none()
        if result is None:
            return None
        identity, version = result
        return version.to_workout(identity), version.operation_payload_hash

    async def find_execution_by_operation(
        self, key: str
    ) -> tuple[Execution, str | None] | None:
        """Find a previously committed history operation."""
        row = await self._session.scalar(
            select(ExecutionRow).where(ExecutionRow.operation_idempotency_key == key)
        )
        return None if row is None else (row.to_execution(), row.operation_payload_hash)

    def add_workout(
        self,
        workout: Workout,
        *,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> None:
        """Stage a version, plus the identity for version 1; nothing is written yet."""
        if workout.version == 1:
            self._session.add(
                WorkoutRow(
                    id=workout.id,
                    owner_id=workout.owner_id,
                    active_version=1,
                    created_at=workout.created_at,
                    create_idempotency_key=idempotency_key,
                    create_payload_hash=payload_hash,
                )
            )
        definition = workout.definition
        self._session.add(
            VersionRow(
                workout_id=workout.id,
                version=workout.version,
                name=definition.name,
                description=definition.description,
                level=definition.level,
                warmup_seconds=definition.warmup_seconds,
                hangboard_id=definition.hangboard_id,
                hangboard_version=definition.hangboard_version,
                # Unset optional keys are omitted, so a set without them keeps the shape that
                # code from before those keys existed can still read.
                sets=[item.model_dump(mode="json", exclude_none=True) for item in definition.sets],
                created_at=workout.created_at,
                video_id=workout.video_id,
                operation_idempotency_key=idempotency_key if workout.version > 1 else None,
                operation_payload_hash=payload_hash if workout.version > 1 else None,
            )
        )

    async def activate(self, workout_id: UUID, version: int) -> None:
        """Repoint the identity with one UPDATE; the deferred FK checks it at commit."""
        await self._session.execute(
            update(WorkoutRow)
            .where(WorkoutRow.id == workout_id)
            .values(active_version=version)
            .execution_options(synchronize_session=False)
        )

    async def delete_workout(
        self, workout_id: UUID, history_owner: UUID | None = None
    ) -> list[str]:
        """Delete the owner's executions, versions, the identity, then the media rows.

        Only history_owner's executions are deleted; any other execution fails the version DELETE
        at once, because that foreign key is not deferrable, unlike the identity/version cycle.
        """
        ids: set[UUID] = set()
        if history_owner is not None:
            recordings = await self._session.scalars(
                delete(ExecutionRow)
                .where(ExecutionRow.workout_id == workout_id, ExecutionRow.user_id == history_owner)
                .returning(ExecutionRow.recording_id)
                .execution_options(synchronize_session=False)
            )
            ids.update(item for item in recordings if item is not None)
        try:
            videos = await self._session.scalars(
                delete(VersionRow)
                .where(VersionRow.workout_id == workout_id)
                .returning(VersionRow.video_id)
                .execution_options(synchronize_session=False)
            )
            ids.update(item for item in videos if item is not None)
        except IntegrityError:
            # A DELETE can only violate a foreign key: an execution references a version.
            raise ResourceInUse from None
        await self._session.execute(
            delete(WorkoutRow)
            .where(WorkoutRow.id == workout_id)
            .execution_options(synchronize_session=False)
        )
        if not ids:
            return []
        keys = await self._session.scalars(
            delete(MediaRow)
            .where(MediaRow.id.in_(ids))
            .returning(MediaRow.object_key)
            .execution_options(synchronize_session=False)
        )
        return list(keys)

    async def video(self, workout: Workout) -> MediaAsset:
        """Metadata of the version's video; the service checks one is attached."""
        row = (
            await self._session.scalars(select(MediaRow).where(MediaRow.id == workout.video_id))
        ).one()
        return row.to_asset()

    async def list_executions(self, owner_id: UUID, limit: int, offset: int) -> list[Execution]:
        """One user's executions, most recently performed first."""
        rows = await self._session.scalars(
            select(ExecutionRow)
            .where(ExecutionRow.user_id == owner_id)
            .order_by(ExecutionRow.performed_at.desc(), ExecutionRow.id)
            .limit(limit)
            .offset(offset)
        )
        return [row.to_execution() for row in rows]

    async def execution(self, execution_id: UUID) -> Execution | None:
        """Load one execution regardless of owner; the service checks access."""
        row = await self._session.scalar(
            select(ExecutionRow).where(ExecutionRow.id == execution_id)
        )
        return None if row is None else row.to_execution()

    def add_execution(
        self,
        execution: Execution,
        *,
        idempotency_key: str | None = None,
        payload_hash: str | None = None,
    ) -> None:
        """Stage an execution for the service's commit."""
        self._session.add(
            ExecutionRow(
                **execution.model_dump(),
                operation_idempotency_key=idempotency_key,
                operation_payload_hash=payload_hash,
            )
        )

    async def attach_recording(self, execution_id: UUID, asset_id: UUID) -> bool:
        """Conditional UPDATE: attach only while recording_id IS NULL."""
        attached = await self._session.scalar(
            update(ExecutionRow)
            .where(ExecutionRow.id == execution_id, ExecutionRow.recording_id.is_(None))
            .values(recording_id=asset_id)
            .returning(ExecutionRow.id)
            .execution_options(synchronize_session=False)
        )
        return attached is not None

    async def recording(self, execution: Execution) -> MediaAsset:
        """Metadata of the attached recording; the service checks one exists."""
        row = (
            await self._session.scalars(
                select(MediaRow).where(MediaRow.id == execution.recording_id)
            )
        ).one()
        return row.to_asset()
