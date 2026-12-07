"""Generate private OIDC configuration from Settings and launch the Streamlit CLI."""

import json
import logging
import signal
import subprocess
import sys
import tempfile
from pathlib import Path
from types import FrameType

from panel.config import Settings


def auth_toml(settings: Settings) -> str:
    """Serialize only the auth configuration Streamlit requires; never log this value."""
    if not settings.auth_configured:
        return ""
    values = {
        "redirect_uri": settings.redirect_uri,
        "cookie_secret": settings.cookie_secret.get_secret_value()
        if settings.cookie_secret
        else "",
        "client_id": settings.google_client_id,
        "client_secret": settings.google_client_secret.get_secret_value()
        if settings.google_client_secret
        else "",
        "server_metadata_url": settings.metadata_url,
        "expose_tokens": ["id"],
    }
    return (
        "[auth]\n"
        + "\n".join(f"{key} = {json.dumps(value)}" for key, value in values.items())
        + "\n"
    )


def main() -> None:
    """Keep generated secrets outside the repository and forward shutdown to the server."""
    settings = Settings()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
    with tempfile.TemporaryDirectory(prefix="chwytak-admin-") as temporary:
        secrets = Path(temporary) / "secrets.toml"
        secrets.write_text(auth_toml(settings), encoding="utf-8")
        secrets.chmod(0o600)
        command = [
            sys.executable,
            "-m",
            "streamlit",
            "run",
            str(Path(__file__).with_name("app.py")),
            "--server.address",
            settings.bind_address,
            "--server.port",
            str(settings.port),
            "--server.headless",
            "true",
            "--browser.gatherUsageStats",
            "false",
            "--secrets.files",
            str(secrets),
            "--server.maxUploadSize",
            str(max(1, max(settings.image_limit, settings.video_limit) // 1024**2)),
            "--client.showErrorDetails",
            "none",
        ]
        child = subprocess.Popen(command)  # noqa: S603 - fixed interpreter/module, no shell

        def terminate(_signal: int, _frame: FrameType | None) -> None:
            child.terminate()

        previous = signal.signal(signal.SIGTERM, terminate)
        try:
            raise SystemExit(child.wait())
        except KeyboardInterrupt:
            child.terminate()
            child.wait()
        finally:
            signal.signal(signal.SIGTERM, previous)


if __name__ == "__main__":
    main()
