"""Process-wide logging setup: every record goes to stdout, where Railway collects it."""

import json
import logging
import logging.config
from datetime import UTC, datetime
from typing import Literal

# Uvicorn installs its own handlers before it builds the app; its INFO lines go to stderr,
# which Railway reports as errors.
_UVICORN_LOGGERS = ("uvicorn", "uvicorn.access", "uvicorn.error")


class JsonFormatter(logging.Formatter):
    """One JSON object per line, so a multi-line traceback stays a single log entry."""

    def format(self, record: logging.LogRecord) -> str:
        """Append any traceback to ``message``, the only field the log drain sends as text."""
        return json.dumps(
            {
                "timestamp": datetime.fromtimestamp(record.created, UTC).isoformat(),
                "level": _railway_level(record.levelno),
                "logger": record.name,
                "message": super().format(record),
            },
            ensure_ascii=False,
        )


def _railway_level(levelno: int) -> str:
    """Map to the four severities Railway documents; it has none for CRITICAL."""
    if levelno >= logging.ERROR:
        return "error"
    if levelno >= logging.WARNING:
        return "warn"
    return "info" if levelno >= logging.INFO else "debug"


def configure_logging(level: str, log_format: Literal["text", "json"]) -> None:
    """Send all records, uvicorn's and SQLAlchemy's included, through one stdout handler."""
    logging.config.dictConfig(
        {
            "version": 1,
            "disable_existing_loggers": False,
            "formatters": {
                "text": {"format": "%(asctime)s %(levelname)s %(name)s: %(message)s"},
                "json": {"()": JsonFormatter},
            },
            "handlers": {
                "stdout": {
                    "class": "logging.StreamHandler",
                    "stream": "ext://sys.stdout",
                    "formatter": log_format,
                },
            },
            "root": {"level": level, "handlers": ["stdout"]},
            "loggers": {name: {"handlers": [], "propagate": True} for name in _UVICORN_LOGGERS},
        }
    )
