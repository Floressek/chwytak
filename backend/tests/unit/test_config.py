import pytest
from pydantic import ValidationError

from app.core.config import Settings, get_settings


@pytest.mark.parametrize(
    ("given", "expected"),
    [
        ("postgres://u:p@h:5432/db", "postgresql+asyncpg://u:p@h:5432/db"),
        ("postgresql://u:p@h:5432/db", "postgresql+asyncpg://u:p@h:5432/db"),
        ("postgresql+asyncpg://u:p@h:5432/db", "postgresql+asyncpg://u:p@h:5432/db"),
    ],
    ids=["railway-postgres-scheme", "plain-postgresql-scheme", "already-asyncpg"],
)
def test_database_url_is_normalised_to_asyncpg(given: str, expected: str) -> None:
    settings = Settings(database_url=given, _env_file=None)

    assert settings.database_url == expected


def test_settings_are_read_from_environment(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("DATABASE_URL", "postgresql://u:p@h/db")
    monkeypatch.setenv("JWT_SECRET", "not-a-real-secret")
    monkeypatch.setenv("LOG_LEVEL", "DEBUG")
    monkeypatch.setenv("LOG_FORMAT", "json")
    monkeypatch.setenv("ENVIRONMENT", "development")

    settings = Settings(_env_file=None)

    assert settings.database_url == "postgresql+asyncpg://u:p@h/db"
    assert settings.jwt_secret is not None
    assert settings.jwt_secret.get_secret_value() == "not-a-real-secret"
    assert "not-a-real-secret" not in repr(settings)
    assert settings.log_level == "DEBUG"
    assert settings.log_format == "json"
    assert settings.environment == "development"


@pytest.mark.parametrize("environment", ["local", "test", "development"])
def test_every_deployment_environment_is_accepted(environment: str) -> None:
    settings = Settings(
        database_url="postgresql://u:p@h/db", environment=environment, _env_file=None
    )

    assert settings.environment == environment


def test_unknown_environment_is_rejected() -> None:
    with pytest.raises(ValidationError, match="environment"):
        Settings(database_url="postgresql://u:p@h/db", environment="prod", _env_file=None)


def test_missing_database_url_is_rejected(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("DATABASE_URL", raising=False)

    with pytest.raises(ValidationError, match="database_url"):
        Settings(_env_file=None)


def test_get_settings_is_cached(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("DATABASE_URL", "postgresql://u:p@h/db")
    get_settings.cache_clear()
    try:
        assert get_settings() is get_settings()
    finally:
        get_settings.cache_clear()


@pytest.mark.parametrize(
    ("given", "expected"),
    [
        (" Admin@Gmail.com ", ("admin@gmail.com",)),
        ("admin@gmail.com, SECOND@gmail.com", ("admin@gmail.com", "second@gmail.com")),
        (("Admin@gmail.com",), ("admin@gmail.com",)),
    ],
)
def test_admin_email_accepts_at_most_two_comma_separated_addresses(given, expected):
    assert (
        Settings(
            database_url="postgresql://u:p@h/db", admin_email=given, _env_file=None
        ).admin_email
        == expected
    )


@pytest.mark.parametrize(
    "value",
    [
        "one@gmail.com,two@gmail.com,three@gmail.com",
        "invalid",
        "a@gmail.com,",
        "a@gmail.com,A@gmail.com",
        "a @gmail.com",
    ],
)
def test_invalid_admin_email_configuration_fails_at_startup(value):
    with pytest.raises(ValidationError):
        Settings(database_url="postgresql://u:p@h/db", admin_email=value, _env_file=None)


def test_admin_email_is_empty_by_default_and_parsed_from_environment(monkeypatch):
    monkeypatch.delenv("ADMIN_EMAIL", raising=False)
    assert Settings(database_url="postgresql://u:p@h/db", _env_file=None).admin_email == ()
    monkeypatch.setenv("ADMIN_EMAIL", " Admin@gmail.com,second@gmail.com ")
    assert Settings(database_url="postgresql://u:p@h/db", _env_file=None).admin_email == (
        "admin@gmail.com",
        "second@gmail.com",
    )
    monkeypatch.setenv("ADMIN_EMAIL", "")
    assert Settings(database_url="postgresql://u:p@h/db", _env_file=None).admin_email == ()
