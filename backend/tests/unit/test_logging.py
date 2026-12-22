import json
import logging
import logging.config
from collections.abc import Iterator
from datetime import datetime, timedelta

import pytest
from uvicorn.config import LOGGING_CONFIG

from app.core.logging import configure_logging

LOGGER_NAMES = (None, "uvicorn", "uvicorn.error", "uvicorn.access")


@pytest.fixture(autouse=True)
def restore_loggers() -> Iterator[None]:
    """Handlers bound to this test's captured stdout must not outlive it."""
    loggers = [logging.getLogger(name) for name in LOGGER_NAMES]
    before = [(item.handlers[:], item.level, item.propagate) for item in loggers]
    yield
    for item, (handlers, level, propagate) in zip(loggers, before, strict=True):
        item.handlers[:] = handlers
        item.setLevel(level)
        item.propagate = propagate


@pytest.mark.parametrize(
    ("level", "expected"),
    [
        (logging.DEBUG, "debug"),
        (logging.INFO, "info"),
        (logging.WARNING, "warn"),
        (logging.ERROR, "error"),
        (logging.CRITICAL, "error"),
    ],
)
def test_json_log_uses_the_level_names_railway_documents(
    capsys: pytest.CaptureFixture[str], level: int, expected: str
) -> None:
    configure_logging("DEBUG", "json")

    logging.getLogger("app.example").log(level, "Workout created workout_id=%s", 7)

    entry = json.loads(capsys.readouterr().out)
    assert entry["level"] == expected
    assert entry["logger"] == "app.example"
    assert entry["message"] == "Workout created workout_id=7"
    # The log drain reads this field as the entry's time, so it must carry an offset.
    assert datetime.fromisoformat(entry["timestamp"]).utcoffset() == timedelta(0)


def test_json_log_keeps_a_traceback_in_one_entry(capsys: pytest.CaptureFixture[str]) -> None:
    configure_logging("INFO", "json")

    try:
        raise RuntimeError("database is down")
    except RuntimeError:
        logging.getLogger("app.example").exception("Request failed")

    lines = capsys.readouterr().out.splitlines()
    assert len(lines) == 1
    message = json.loads(lines[0])["message"]
    assert message.startswith("Request failed\nTraceback")
    assert message.endswith("RuntimeError: database is down")


def test_uvicorn_logs_go_to_stdout_in_the_application_format(
    capsys: pytest.CaptureFixture[str],
) -> None:
    logging.config.dictConfig(LOGGING_CONFIG)  # uvicorn does this before it builds the app
    configure_logging("INFO", "json")

    logging.getLogger("uvicorn.error").info("Application startup complete.")
    logging.getLogger("uvicorn.access").info(
        '%s - "%s %s HTTP/%s" %d', "127.0.0.1:1", "GET", "/health", "1.1", 200
    )

    captured = capsys.readouterr()
    entries = [json.loads(line) for line in captured.out.splitlines()]
    assert captured.err == ""
    assert [(entry["logger"], entry["level"]) for entry in entries] == [
        ("uvicorn.error", "info"),
        ("uvicorn.access", "info"),
    ]
    assert entries[1]["message"] == '127.0.0.1:1 - "GET /health HTTP/1.1" 200'


def test_text_log_stays_readable_for_local_work(capsys: pytest.CaptureFixture[str]) -> None:
    configure_logging("INFO", "text")

    logging.getLogger("app.example").info("Workout created")

    assert capsys.readouterr().out.endswith(" INFO app.example: Workout created\n")
