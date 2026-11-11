"""Settings from environment variables (and optional .env); no config lives in code."""

from functools import lru_cache
from typing import Literal

from pydantic import SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

_ASYNC_DRIVER_PREFIX = "postgresql+asyncpg://"
_SYNC_PREFIXES = ("postgres://", "postgresql://")


class Settings(BaseSettings):
    """Typed environment; secrets are ``SecretStr`` so they stay out of logs."""

    # Repo-root .env first, backend/.env may override it; missing files are ignored.
    # extra="ignore": Railway injects many variables of its own.
    model_config = SettingsConfigDict(
        env_file=("../.env", ".env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    environment: Literal["local", "test", "staging", "production"] = "local"
    log_level: Literal["DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"] = "INFO"

    database_url: str

    # Not consumed yet; declared so missing configuration is visible early.
    jwt_secret: SecretStr | None = None
    google_client_id: str | None = None
    cf_account_id: str | None = None
    cf_stream_token: SecretStr | None = None
    cf_webhook_secret: SecretStr | None = None

    @field_validator("database_url")
    @classmethod
    def _use_asyncpg_driver(cls, value: str) -> str:
        """Railway exposes postgres:// URLs; the async engine needs the asyncpg driver."""
        for prefix in _SYNC_PREFIXES:
            if value.startswith(prefix):
                return _ASYNC_DRIVER_PREFIX + value.removeprefix(prefix)
        return value


@lru_cache
def get_settings() -> Settings:
    """Parsed once; a missing DATABASE_URL fails at startup, not on first request."""
    return Settings()
