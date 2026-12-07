"""Board drafts: hold geometry, metadata and the publication definition."""

import copy
import hashlib
import json
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any
from uuid import uuid4

from pydantic import BaseModel, ConfigDict, Field, model_validator

from panel.drafts import DraftError, Json

HOLD_TYPES = ["EDGE", "POCKET", "JUG", "SLOPER", "PINCH"]


class Position(BaseModel):
    """Finite normalized geometry suitable for a complete source frame."""

    model_config = ConfigDict(extra="forbid")
    x: float = Field(ge=0, le=1, allow_inf_nan=False)
    y: float = Field(ge=0, le=1, allow_inf_nan=False)
    width: float = Field(gt=0, le=1, allow_inf_nan=False)
    height: float = Field(gt=0, le=1, allow_inf_nan=False)

    @model_validator(mode="after")
    def inside(self) -> Position:
        if self.x + self.width > 1 or self.y + self.height > 1:
            raise ValueError("Prostokąt musi mieścić się w zdjęciu.")
        return self


def checked_image(image: bytes, limit: int) -> bytes:
    """Reject obvious wrong formats and sizes before sending a file to the backend."""
    if not image or len(image) > limit:
        raise DraftError("Zdjęcie jest puste lub przekracza limit rozmiaru.")
    if not (
        image.startswith(b"\xff\xd8\xff")
        or image.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
    ):
        raise DraftError("Wybierz zdjęcie PNG albo JPEG.")
    return image


@dataclass(slots=True)
class BoardDraft:
    """An unpublished edit; published records are never changed in place."""

    id: str = ""
    name: str = ""
    holds: list[Json] = field(default_factory=list)
    image: bytes = b""
    source_version: int | None = None
    uid: str = field(default_factory=lambda: uuid4().hex)
    revision: int = 0
    selected: str | None = None

    def select(self, hold_id: str) -> Json | None:
        """Return the selected draft hold, or None for a stale selection."""
        return next((hold for hold in self.holds if hold["id"] == hold_id), None)

    def add_region(self, position: Json) -> None:
        """Append a region that must be named and classified before publication."""
        hold_id = "hold-" + uuid4().hex[:12]
        self.holds.append(
            {
                "id": hold_id,
                "name": f"Chwyt {len(self.holds) + 1}",
                "type": None,
                "depth_mm": None,
                "position": Position.model_validate(position).model_dump(),
            }
        )
        self.selected = hold_id
        self.revision += 1

    def definition(self) -> Json:
        """Validate complete editable metadata before its single publication request."""
        if not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,79}", self.id):
            raise DraftError("ID tablicy: 1-80 małych liter, cyfr, myślników lub podkreśleń.")
        if not self.name.strip() or len(self.name) > 160:
            raise DraftError("Podaj nazwę tablicy (do 160 znaków).")
        if not 1 <= len(self.holds) <= 100:
            raise DraftError("Tablica musi mieć od 1 do 100 chwytów.")
        seen: set[str] = set()
        for hold in self.holds:
            hold_id = hold.get("id", "")
            if (
                not isinstance(hold_id, str)
                or not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,79}", hold_id)
                or hold_id in seen
            ):
                raise DraftError("Każdy chwyt musi mieć poprawny, unikalny ID.")
            seen.add(hold_id)
            if (
                not isinstance(hold.get("name"), str)
                or not hold["name"].strip()
                or len(hold["name"]) > 160
            ):
                raise DraftError("Nadaj nazwę każdemu chwytowi (do 160 znaków).")
            if hold.get("type") not in HOLD_TYPES:
                raise DraftError("Ustaw typ każdego chwytu przed publikacją.")
            Position.model_validate(hold.get("position"))
            depth = hold.get("depth_mm")
            if depth is not None and (not isinstance(depth, (int, float)) or not 0 < depth <= 1000):
                raise DraftError("Głębokość musi być dodatnia albo pozostać pusta.")
        return {"name": self.name.strip(), "holds": copy.deepcopy(self.holds)}

    def export(self) -> bytes:
        """Export only the draft metadata; tokens and signed links are never included."""
        return json.dumps(
            {"id": self.id, "name": self.name, "holds": self.holds}, ensure_ascii=False, indent=2
        ).encode()


def imported_draft(value: Any, image: bytes = b"") -> BoardDraft:
    """Accept saved metadata, including unclassified holds, without opening supplied paths."""
    if (
        not isinstance(value, dict)
        or not isinstance(value.get("holds"), list)
        or len(value["holds"]) > 100
    ):
        raise DraftError("Szkic musi zawierać listę do 100 chwytów.")
    holds = []
    for item in value["holds"]:
        if not isinstance(item, dict):
            raise DraftError("Nieprawidłowy chwyt w szkicu.")
        position = Position.model_validate(item.get("position")).model_dump()
        holds.append(
            {
                "id": str(item.get("id", "")),
                "name": str(item.get("name", "")),
                "type": item.get("type"),
                "depth_mm": item.get("depth_mm"),
                "position": position,
            }
        )
    return BoardDraft(
        id=str(value.get("id", "")), name=str(value.get("name", "")), holds=holds, image=image
    )


def samples(directory: Path) -> list[Json]:
    """Read bundled starter geometry, which still requires administrator review."""
    catalog = directory / "catalog.draft.json"
    if not catalog.is_file():
        return []
    data: list[Json] = json.loads(catalog.read_text(encoding="utf-8"))["hangboards"]
    return data


def sample_draft(directory: Path, sample: Json) -> BoardDraft:
    """Read only a bundled image in the catalog directory and verify its original hash."""
    image_path = (directory / sample["image_file"]).resolve()
    if image_path.parent != directory.resolve():
        raise DraftError("Nieprawidłowa ścieżka zdjęcia w katalogu.")
    image = image_path.read_bytes()
    if hashlib.sha256(image).hexdigest() != sample["image_sha256"]:
        raise DraftError("Zdjęcie nie odpowiada współrzędnym szkicu.")
    return imported_draft(sample, image)
