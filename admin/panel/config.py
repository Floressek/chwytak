"""Environment-backed panel settings, separate from backend credentials."""

from pathlib import Path
from urllib.parse import urlsplit

from pydantic import AliasChoices, Field, SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """The panel has no database URL, R2 keys or mobile signing secret."""

    model_config = SettingsConfigDict(
        env_file=("../.env", ".env"),
        env_ignore_empty=True,
        extra="ignore",
        hide_input_in_errors=True,
    )

    api_url: str = Field(default="http://localhost:8000", validation_alias="ADMIN_API_URL")
    port: int = Field(
        default=8501, ge=1, le=65535, validation_alias=AliasChoices("PORT", "ADMIN_PORT")
    )
    bind_address: str = Field(default="127.0.0.1", validation_alias="ADMIN_BIND_ADDRESS")
    redirect_uri: str = Field(
        default="http://localhost:8501/oauth2callback", validation_alias="ADMIN_REDIRECT_URI"
    )
    cookie_secret: SecretStr | None = Field(default=None, validation_alias="ADMIN_COOKIE_SECRET")
    google_client_id: str | None = Field(default=None, validation_alias="GOOGLE_ADMIN_CLIENT_ID")
    google_client_secret: SecretStr | None = Field(
        default=None, validation_alias="GOOGLE_ADMIN_CLIENT_SECRET"
    )
    metadata_url: str = Field(
        default="https://accounts.google.com/.well-known/openid-configuration",
        validation_alias="ADMIN_OIDC_METADATA_URL",
    )
    catalog_dir: Path = Field(
        default=Path(__file__).resolve().parents[2] / "backend" / "data" / "hangboards",
        validation_alias="ADMIN_CATALOG_DIR",
    )
    image_limit: int = Field(
        default=10 * 1024**2, ge=1, le=50 * 1024**2, validation_alias="IMAGE_UPLOAD_MAX_BYTES"
    )
    # Instructional videos share the backend recording limit; the panel holds them in memory.
    video_limit: int = Field(
        default=100 * 1024**2, ge=1, le=1024**3, validation_alias="RECORDING_UPLOAD_MAX_BYTES"
    )

    @field_validator("api_url", "redirect_uri", "metadata_url")
    @classmethod
    def http_url(cls, value: str) -> str:
        parsed = urlsplit(value)
        if (
            parsed.scheme not in {"http", "https"}
            or not parsed.hostname
            or parsed.username
            or parsed.password
            or parsed.query
            or parsed.fragment
        ):
            raise ValueError("An HTTP(S) URL without credentials, query or fragment is required")
        return value.rstrip("/")

    @field_validator("cookie_secret")
    @classmethod
    def strong_cookie_secret(cls, value: SecretStr | None) -> SecretStr | None:
        if value is not None and len(value.get_secret_value().encode()) < 32:
            raise ValueError("ADMIN_COOKIE_SECRET must contain at least 32 bytes")
        return value

    @property
    def auth_configured(self) -> bool:
        """Whether the complete OIDC configuration is available."""
        return bool(self.cookie_secret and self.google_client_id and self.google_client_secret)
