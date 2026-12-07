"""Media metadata and first-version upload format rules."""

from dataclasses import dataclass
from datetime import datetime
from enum import StrEnum
from uuid import UUID


class MediaKind(StrEnum):
    """The purpose of a file, independent of its recorded content type."""

    IMAGE = "image"
    RECORDING = "recording"
    VIDEO = "video"  # administrator instructional MP4 attached to a workout version


class MediaType(StrEnum):
    """Formats we serve as-is, with a server-selected content type."""

    JPEG = "image/jpeg"
    PNG = "image/png"
    MP4 = "video/mp4"


@dataclass(frozen=True, slots=True)
class MediaAsset:
    """Permanent metadata for a private object."""

    id: UUID
    object_key: str
    content_type: MediaType
    size_bytes: int
    created_at: datetime


@dataclass(frozen=True, slots=True)
class MediaLink:
    """A temporary bearer URL, never persisted."""

    url: str
    expires_at: datetime


_MP4_BRANDS = {b"isom", b"iso2", b"iso4", b"iso5", b"iso6", b"mp41", b"mp42", b"avc1"}


def detect_media_type(kind: MediaKind, header: bytes, size: int) -> MediaType | None:
    """Recognize container signatures, not client-supplied MIME types or extensions."""
    if kind is MediaKind.IMAGE:
        if header.startswith(b"\xff\xd8\xff"):
            return MediaType.JPEG
        if header.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"):
            return MediaType.PNG
        return None

    box_size = int.from_bytes(header[:4], "big")
    if header[4:8] != b"ftyp" or not 16 <= box_size <= min(len(header), size) or box_size % 4:
        return None
    brands = (header[offset : offset + 4] for offset in range(16, box_size, 4))
    if header[8:12] in _MP4_BRANDS or _MP4_BRANDS.intersection(brands):
        return MediaType.MP4
    return None
