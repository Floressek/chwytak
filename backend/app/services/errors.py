"""All use-case errors raised by services; app.api.exception_handlers maps them to HTTP."""

from typing import ClassVar

# --- Resources and definitions ---------------------------------------------------------------


class NotFound(Exception):
    """The requested resource is absent or not accessible to this caller."""


class Conflict(Exception):
    """A concurrent write or an invalid state prevents this operation."""


class ResourceInUse(Conflict):
    """Other records still reference the resource, so it cannot be deleted."""


class InvalidDefinition(Exception):
    """A well-formed request is inconsistent with stored data or the server clock."""

    detail: ClassVar[str] = "Invalid definition"


class UnknownBoardVersion(InvalidDefinition):
    """The definition references a board version that was never published."""

    detail = "Hangboard version not found"


class ForeignHold(InvalidDefinition):
    """A grip references a hold outside the selected board version."""

    detail = "A hold does not belong to the selected hangboard version"


class FutureExecution(InvalidDefinition):
    """The execution time is later than the server time plus the allowed clock drift."""

    detail = "Execution time is in the future"


# --- Authentication --------------------------------------------------------------------------


class InvalidCredentials(Exception):
    """A credential is invalid, expired or intended for another client."""


class AdminRequired(Exception):
    """A verified Google identity has not been promoted by an operator."""


class AuthUnavailable(Exception):
    """An authentication provider or configuration is unavailable."""


# --- Media -----------------------------------------------------------------------------------


class UploadTooLarge(Exception):
    """The actual body exceeds an upload or request size limit."""


class UnsupportedMedia(Exception):
    """A file is not a supported format for the requested operation."""


class StorageUnavailable(Exception):
    """The private store could not complete an operation."""


class MediaWriteRejected(Exception):
    """The database rejected the transaction without committing its changes."""
