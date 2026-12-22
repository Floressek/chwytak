"""Settings from environment variables (and optional .env); no config lives in code."""

from __future__ import annotations

import re
from functools import lru_cache
from typing import Annotated, Literal

from pydantic import Field, PositiveInt, SecretStr, field_validator, model_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict

_ASYNC_DRIVER_PREFIX = "postgresql+asyncpg://"
_SYNC_PREFIXES = ("postgres://", "postgresql://")
type R2UploadLimit = Annotated[int, Field(ge=1, le=5_000_000_000)]


class Settings(BaseSettings):
    """Typed environment; secrets are ``SecretStr`` so they stay out of logs."""

    # Repo-root .env first, backend/.env may override it; missing files are ignored.
    # extra="ignore": Railway injects many variables of its own.
    model_config = SettingsConfigDict(
        env_file=("../.env", ".env"),
        env_file_encoding="utf-8",
        env_ignore_empty=True,
        extra="ignore",
    )

    environment: Literal["local", "test", "development"] = "local"
    log_level: Literal["DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"] = "INFO"
    log_format: Literal["text", "json"] = "text"

    database_url: str

    jwt_secret: SecretStr | None = None
    google_client_id: str | None = None
    google_admin_client_id: str | None = None
    admin_email: Annotated[tuple[str, ...], NoDecode, Field(max_length=2)] = ()
    access_token_ttl_seconds: PositiveInt = 600
    refresh_token_ttl_seconds: PositiveInt = 2_592_000

    r2_account_id: Annotated[str, Field(pattern=r"^[a-f0-9]{32}$")] | None = None
    r2_bucket: str | None = None
    r2_access_key_id: SecretStr | None = None
    r2_secret_access_key: SecretStr | None = None
    r2_url_ttl_seconds: Annotated[int, Field(ge=1, le=3600)] = 300
    image_upload_max_bytes: R2UploadLimit = 10 * 1024**2
    recording_upload_max_bytes: R2UploadLimit = 100 * 1024**2

    @field_validator("admin_email", mode="before")
    @classmethod
    def _parse_admin_email(cls, value: str | tuple[str, ...]) -> tuple[str, ...]:
        addresses = value.split(",") if isinstance(value, str) else value
        normalized = tuple(address.strip().casefold() for address in addresses)
        if any(
            len(address) > 254 or not re.fullmatch(r"[^@\s,]+@[^@\s,]+\.[^@\s,]+", address)
            for address in normalized
        ) or len(set(normalized)) != len(normalized):
            raise ValueError("ADMIN_EMAIL requires distinct email addresses separated by commas")
        return normalized

    @field_validator("database_url")
    @classmethod
    def _use_asyncpg_driver(cls, value: str) -> str:
        for prefix in _SYNC_PREFIXES:
            if value.startswith(prefix):
                return _ASYNC_DRIVER_PREFIX + value.removeprefix(prefix)
        return value

    @model_validator(mode="after")
    def _separate_google_audiences(self) -> Settings:
        if self.google_client_id and self.google_client_id == self.google_admin_client_id:
            raise ValueError("Mobile and admin Google audiences must differ")
        return self


@lru_cache
def get_settings() -> Settings:
    """Parsed once; a missing DATABASE_URL fails at startup, not on first request."""
    return Settings()
