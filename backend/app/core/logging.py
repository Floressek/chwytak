"""Process-wide logging setup: plain text to stdout, collected by Railway."""

import logging.config


def configure_logging(level: str) -> None:
    """Send all records, uvicorn's and SQLAlchemy's included, through one stdout handler."""
    logging.config.dictConfig(
        {
            "version": 1,
            "disable_existing_loggers": False,
            "formatters": {
                "default": {"format": "%(asctime)s %(levelname)s %(name)s: %(message)s"},
            },
            "handlers": {
                "stdout": {
                    "class": "logging.StreamHandler",
                    "stream": "ext://sys.stdout",
                    "formatter": "default",
                },
            },
            "root": {"level": level, "handlers": ["stdout"]},
        }
    )
