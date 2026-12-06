"""Google sign-in, refresh rotation and admin authorization use cases."""

import logging
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from hashlib import sha256
from secrets import token_urlsafe
from typing import Protocol
from uuid import UUID

from app.domain.auth import GoogleIdentity, RefreshSession, Role, User
from app.services.errors import AdminRequired, AuthUnavailable, InvalidCredentials

logger = logging.getLogger(__name__)


class GoogleVerifier(Protocol):
    """Validate a Google ID token against a specific client ID."""

    async def verify(self, token: str, audience: str) -> GoogleIdentity:
        """Return the verified subject and only an email whose ownership Google confirms."""


class AccessTokens(Protocol):
    """Issue and validate credentials for the mobile API only."""

    def issue(self, user_id: UUID, expires_at: datetime) -> str:
        """Sign a mobile access token for the user, valid until expires_at."""

    def verify(self, token: str, now: datetime) -> UUID:
        """Return the identity bound to a valid access credential."""


class AuthRepository(Protocol):
    """Persistence operations needed by the authentication use cases."""

    async def ensure_user(self, subject: str) -> User:
        """Find or register an ordinary user without changing an existing role."""

    async def user_for_subject(self, subject: str) -> User | None:
        """Find an existing identity without registering an unknown account."""

    def add_refresh(self, refresh: RefreshSession) -> None:
        """Stage a digest and absolute expiry without committing."""

    async def rotate_refresh(self, current: str, replacement: str, now: datetime) -> UUID | None:
        """Atomically consume a still-active digest."""

    async def delete_refresh(self, digest: str) -> None:
        """Invalidate a refresh session if it exists."""

    async def commit(self) -> None:
        """Commit the staged changes of one use case."""


@dataclass(frozen=True, slots=True)
class MobileTokens:
    """Only the client receives the unhashed refresh credential."""

    access_token: str
    refresh_token: str
    expires_in: int


def utc_now() -> datetime:
    """Default application clock; tests can inject a fixed clock."""
    return datetime.now(UTC)


def _digest(token: str) -> str:
    return sha256(token.encode()).hexdigest()


@dataclass(slots=True)
class AuthService:
    """Keep the mobile and admin trust paths separate."""

    repository: AuthRepository
    google: GoogleVerifier
    access: AccessTokens
    mobile_audience: str | None
    admin_audience: str | None
    access_ttl: int
    refresh_ttl: int
    clock: Callable[[], datetime]
    admin_emails: tuple[str, ...] = ()

    async def sign_in(self, token: str) -> MobileTokens:
        """Commit the user and refresh digest before returning any credentials."""
        identity = await self._google_identity(token, self.mobile_audience)
        now = self.clock()
        user = await self.repository.ensure_user(identity.subject)
        result = self._tokens(user.id, now)
        self.repository.add_refresh(
            RefreshSession(
                user.id, _digest(result.refresh_token), now + timedelta(seconds=self.refresh_ttl)
            )
        )
        await self.repository.commit()
        logger.info("Mobile session created user_id=%s", user.id)
        return result

    async def refresh(self, token: str) -> MobileTokens:
        """Issue a new pair without extending the absolute session expiry."""
        replacement = token_urlsafe(32)
        now = self.clock()
        user_id = await self.repository.rotate_refresh(_digest(token), _digest(replacement), now)
        if user_id is None:
            logger.info("Mobile refresh rejected")
            raise InvalidCredentials
        result = self._tokens(user_id, now, replacement)
        await self.repository.commit()
        logger.info("Mobile session refreshed user_id=%s", user_id)
        return result

    async def logout(self, token: str) -> None:
        """Invalidate the current refresh credential; repeated calls are harmless."""
        await self.repository.delete_refresh(_digest(token))
        await self.repository.commit()
        logger.info("Mobile logout completed")

    async def administrator(self, token: str) -> User:
        """Authorize only configured verified emails; persisted roles never grant panel access."""
        identity = await self._google_identity(token, self.admin_audience)
        if identity.email is None or identity.email.casefold() not in self.admin_emails:
            logger.info("Admin access denied")
            raise AdminRequired
        user = await self.repository.user_for_subject(identity.subject)
        if user is None:
            user = await self.repository.ensure_user(identity.subject)
            await self.repository.commit()
            logger.info("Panel identity registered user_id=%s", user.id)
        logger.debug("Admin access granted user_id=%s", user.id)
        return User(user.id, user.google_subject, Role.ADMIN)

    def _tokens(self, user_id: UUID, now: datetime, refresh: str | None = None) -> MobileTokens:
        access = self.access.issue(user_id, now + timedelta(seconds=self.access_ttl))
        return MobileTokens(access, refresh or token_urlsafe(32), self.access_ttl)

    async def _google_identity(self, token: str, audience: str | None) -> GoogleIdentity:
        """Verify a Google ID token for one client ID, logging rejections without the token.

        A missing client ID is a configuration error and raises AuthUnavailable.
        """
        if not audience:
            logger.error("Google authentication is not configured")
            raise AuthUnavailable
        try:
            return await self.google.verify(token, audience)
        except InvalidCredentials:
            logger.info("Google ID token rejected")
            raise
        except AuthUnavailable as exc:
            logger.warning(
                "Google ID token verification unavailable error_type=%s", type(exc).__name__
            )
            raise
