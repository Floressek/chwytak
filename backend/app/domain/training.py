"""Immutable board and workout definitions, independent of persistence and HTTP."""

from __future__ import annotations

from datetime import datetime, timedelta
from enum import Enum, StrEnum
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

Slug = Annotated[str, Field(min_length=1, max_length=80, pattern=r"^[a-z0-9][a-z0-9_-]*$")]
Name = Annotated[str, Field(min_length=1, max_length=160, pattern=r"\S")]
# Optional free text; an empty string means no description.
Description = Annotated[str, Field(max_length=2000)]
VersionNumber = Annotated[int, Field(strict=True, gt=0, le=2_147_483_647)]
Seconds = Annotated[int, Field(strict=True, ge=0, le=86400)]
PositiveSeconds = Annotated[int, Field(strict=True, gt=0, le=86400)]

# Phone clocks may run slightly ahead of the server; only clearly future executions are invalid.
EXECUTION_CLOCK_TOLERANCE = timedelta(minutes=5)


class Shared(Enum):
    """The administrator scope: shared definitions only, never another user's private data."""

    SCOPE = "shared"


# A private owner's ID or the explicit shared scope; None is deliberately not a scope.
type Scope = UUID | Literal[Shared.SCOPE]


def owner_in(scope: Scope) -> UUID | None:
    """Return the private owner for a scope, or None for shared definitions."""
    return None if scope is Shared.SCOPE else scope


def performed_in_past(performed_at: datetime, now: datetime) -> bool:
    """Allow EXECUTION_CLOCK_TOLERANCE of client clock drift into the future."""
    return performed_at <= now + EXECUTION_CLOCK_TOLERANCE


class Definition(BaseModel):
    """Reject unknown fields and keep published values immutable."""

    model_config = ConfigDict(frozen=True, extra="forbid")


class HoldType(StrEnum):
    """Administrator-supplied classification, never inferred from an image."""

    EDGE = "EDGE"
    POCKET = "POCKET"
    JUG = "JUG"
    SLOPER = "SLOPER"
    PINCH = "PINCH"


class Hand(StrEnum):
    """The hand using an assigned hold."""

    LEFT = "LEFT"
    RIGHT = "RIGHT"


class Finger(StrEnum):
    """An anatomical finger, independent of hold geometry."""

    THUMB = "THUMB"
    INDEX = "INDEX"
    MIDDLE = "MIDDLE"
    RING = "RING"
    LITTLE = "LITTLE"


class WorkoutLevel(StrEnum):
    """Difficulty the author assigns to a plan; never derived from its sets."""

    BEGINNER = "BEGINNER"
    INTERMEDIATE = "INTERMEDIATE"
    ADVANCED = "ADVANCED"


class GripTechnique(StrEnum):
    """How the fingers hold during a set, independent of the hold type."""

    OPEN_HAND = "OPEN_HAND"
    HALF_CRIMP = "HALF_CRIMP"
    FULL_CRIMP = "FULL_CRIMP"
    THREE_FINGER_DRAG = "THREE_FINGER_DRAG"
    TWO_FINGER_POCKET = "TWO_FINGER_POCKET"


class Position(Definition):
    """A rectangle relative to the complete image, including its margins."""

    x: Annotated[float, Field(ge=0, le=1, allow_inf_nan=False)]
    y: Annotated[float, Field(ge=0, le=1, allow_inf_nan=False)]
    width: Annotated[float, Field(gt=0, le=1, allow_inf_nan=False)]
    height: Annotated[float, Field(gt=0, le=1, allow_inf_nan=False)]

    @model_validator(mode="after")
    def inside_image(self) -> Position:
        if self.x + self.width > 1 or self.y + self.height > 1:
            raise ValueError("Hold rectangle must fit inside the image")
        return self


class Hold(Definition):
    """A stable label within a particular board version."""

    id: Slug
    name: Name
    type: HoldType
    position: Position
    depth_mm: Annotated[float, Field(gt=0, le=1000, allow_inf_nan=False)] | None = None


class BoardDefinition(Definition):
    """All holds and the display name published with a single image."""

    name: Name
    holds: Annotated[tuple[Hold, ...], Field(min_length=1, max_length=100)]

    @model_validator(mode="after")
    def unique_holds(self) -> BoardDefinition:
        if len({hold.id for hold in self.holds}) != len(self.holds):
            raise ValueError("Hold IDs must be unique within a board version")
        return self


class Board(Definition):
    """A published version whose image is stored privately."""

    id: str
    version: int
    definition: BoardDefinition
    image_id: UUID
    created_at: datetime


class Grip(Definition):
    """One hand on one hold with an explicit, nonempty finger combination."""

    hand: Hand
    hold_id: Slug
    fingers: Annotated[tuple[Finger, ...], Field(min_length=1, max_length=5)]

    @field_validator("fingers")
    @classmethod
    def canonical_fingers(cls, fingers: tuple[Finger, ...]) -> tuple[Finger, ...]:
        if len(set(fingers)) != len(fingers):
            raise ValueError("Fingers must not repeat")
        # One stored form per combination, ordered from thumb to little finger.
        order = list(Finger)
        return tuple(sorted(fingers, key=order.index))


class ExerciseLabel(Definition):
    """Names the exercise a set belongs to; consecutive equal labels form one exercise."""

    name: Name
    description: Description = ""


class WorkoutSet(Definition):
    """Repeated hangs on the same grips; all durations are in seconds.

    The optional exercise, technique and added load are None when the author chose none.
    """

    repetitions: Annotated[int, Field(strict=True, gt=0, le=1000)]
    hang_duration_seconds: PositiveSeconds
    rest_between_repetitions_seconds: Seconds
    rest_after_set_seconds: Seconds
    grips: Annotated[tuple[Grip, ...], Field(min_length=1, max_length=2)]
    exercise: ExerciseLabel | None = None
    technique: GripTechnique | None = None
    added_load_kg: Annotated[float, Field(gt=0, le=500, allow_inf_nan=False)] | None = None

    @model_validator(mode="after")
    def one_grip_per_hand(self) -> WorkoutSet:
        if len({grip.hand for grip in self.grips}) != len(self.grips):
            raise ValueError("Assign at most one hold to each hand")
        return self


class WorkoutDefinition(Definition):
    """The complete definition copied into every new workout version.

    A level of None means unrated and a warm-up of 0 means none; both stay unset by default
    so definitions written before these fields existed remain valid.
    """

    name: Name
    description: Description = ""
    level: WorkoutLevel | None = None
    warmup_seconds: Seconds = 0
    hangboard_id: Slug
    hangboard_version: VersionNumber
    sets: Annotated[tuple[WorkoutSet, ...], Field(min_length=1, max_length=100)]

    def uses_holds_from(self, board: Board) -> bool:
        """True when every grip in every set uses a hold of this board version."""
        holds = {hold.id for hold in board.definition.holds}
        return all(grip.hold_id in holds for item in self.sets for grip in item.grips)


class Workout(Definition):
    """An immutable definition with its identity and active-selection metadata."""

    id: UUID
    version: int
    active_version: int
    owner_id: UUID | None
    definition: WorkoutDefinition
    created_at: datetime
    video_id: UUID | None = None

    def readable_in(self, scope: Scope) -> bool:
        """Shared workouts are readable in every scope, private ones only by the owner."""
        return self.owner_id is None or self.owner_id == owner_in(scope)

    def writable_in(self, scope: Scope) -> bool:
        """Shared definitions are writable only in the shared scope, private ones by their owner."""
        return self.owner_id == owner_in(scope)


class Execution(Definition):
    """An owner's historical reference to an exact workout version."""

    id: UUID
    user_id: UUID
    workout_id: UUID
    workout_version: int
    performed_at: datetime
    created_at: datetime
    recording_id: UUID | None = None
