"""Workout drafts: plan details, per-set grips and rests, and an optional video."""

import copy
from dataclasses import dataclass, field
from uuid import uuid4

from panel.drafts import DraftError, Json

FINGERS = ["THUMB", "INDEX", "MIDDLE", "RING", "LITTLE"]
FINGER_LABELS = {
    "THUMB": "Kciuk",
    "INDEX": "Wskazujący",
    "MIDDLE": "Środkowy",
    "RING": "Serdeczny",
    "LITTLE": "Mały",
}
LEVELS = ["BEGINNER", "INTERMEDIATE", "ADVANCED"]
LEVEL_LABELS = {
    "BEGINNER": "Podstawowy",
    "INTERMEDIATE": "Średniozaawansowany",
    "ADVANCED": "Zaawansowany",
}


def checked_video(video: bytes, limit: int) -> bytes:
    """Reject obvious non-MP4 files and oversized videos; the backend verifies the container."""
    if not video or len(video) > limit:
        raise DraftError("Wideo jest puste lub przekracza limit rozmiaru.")
    if video[4:8] != b"ftyp":
        raise DraftError("Wybierz wideo MP4.")
    return video


def new_set() -> Json:
    """Editable starting values; every set keeps its own hand and finger choices."""
    return {
        "repetitions": 5,
        "hang_duration_seconds": 7,
        "rest_between_repetitions_seconds": 3,
        "rest_after_set_seconds": 120,
        "grips": [],
    }


@dataclass(slots=True)
class WorkoutDraft:
    """The version being edited, detached from previously published definitions."""

    id: str | None = None
    name: str = ""
    description: str = ""
    level: str | None = None  # None: the author has not rated the plan
    warmup_seconds: int = 0
    board_id: str = ""
    board_version: int = 1
    sets: list[Json] = field(default_factory=lambda: [new_set()])
    uid: str = field(default_factory=lambda: uuid4().hex)
    video: bytes = b""  # a new MP4 for the next version; empty keeps or removes the active one
    remove_video: bool = False
    # Survives reopening with a new uid, so the file uploader keeps the selected video.
    video_key: str = field(default_factory=lambda: uuid4().hex)

    def definition(self) -> Json:
        """Reject incomplete grip choices before sending the full definition to the API."""
        if not self.name.strip() or not self.board_id:
            raise DraftError("Podaj nazwę i wybierz tablicę.")
        if not 1 <= len(self.sets) <= 100 or any(
            not item["grips"]
            or any(not grip["hold_id"] or not grip["fingers"] for grip in item["grips"])
            for item in self.sets
        ):
            raise DraftError("Każda seria wymaga chwytu i palców dla co najmniej jednej dłoni.")
        if (
            len(self.description) > 2000
            or self.level not in (None, *LEVELS)
            or not 0 <= self.warmup_seconds <= 86400
        ):
            raise DraftError("Sprawdź opis, poziom i czas rozgrzewki.")
        return {
            "name": self.name.strip(),
            "description": self.description.strip(),
            "level": self.level,
            "warmup_seconds": self.warmup_seconds,
            "hangboard_id": self.board_id,
            "hangboard_version": self.board_version,
            "sets": copy.deepcopy(self.sets),
        }


def workout_draft(workout: Json) -> WorkoutDraft:
    """Copy a published version so local editing cannot mutate the API response.

    Plan details fall back to unset values when an older API omits them.
    """
    return WorkoutDraft(
        id=workout["id"],
        name=workout["name"],
        description=workout.get("description", ""),
        level=workout.get("level"),
        warmup_seconds=workout.get("warmup_seconds", 0),
        board_id=workout["hangboard_id"],
        board_version=workout["hangboard_version"],
        sets=copy.deepcopy(workout["sets"]),
    )
