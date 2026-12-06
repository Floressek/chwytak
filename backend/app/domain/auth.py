"""Provider-independent identity and mobile session records."""

from dataclasses import dataclass
from datetime import datetime
from enum import StrEnum
from uuid import UUID


class Role(StrEnum):
    """Roles assigned by the operator, never taken from Google claims."""

    USER = "user"
    ADMIN = "admin"


@dataclass(frozen=True, slots=True)
class User:
    """An application identity linked to the stable Google subject."""

    id: UUID
    google_subject: str
    role: Role


@dataclass(frozen=True, slots=True)
class RefreshSession:
    """Server-side mobile session with an absolute expiration."""

    user_id: UUID
    token_digest: str
    expires_at: datetime
