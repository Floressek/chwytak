import json
from pathlib import Path
from unittest.mock import Mock

import pytest
from pydantic import SecretStr

from panel import launch
from panel.config import Settings


def test_launcher_keeps_secrets_out_of_arguments_and_forwards_termination(monkeypatch):
    settings = Settings(
        _env_file=None,
        GOOGLE_ADMIN_CLIENT_ID="fixture-client",
        GOOGLE_ADMIN_CLIENT_SECRET=SecretStr("fixture-only-client-value"),
        ADMIN_COOKIE_SECRET=SecretStr("fixture-only-cookie-value-" * 2),
    )
    monkeypatch.setattr(launch, "Settings", lambda: settings)
    child = Mock()
    child.wait.return_value = 0
    captured = {}

    def start(command):
        captured["args"] = command
        secrets = Path(command[command.index("--secrets.files") + 1])
        captured["private"] = secrets.stat().st_mode & 0o777
        captured["exists"] = secrets
        captured["config"] = secrets.read_text()
        return child

    monkeypatch.setattr(launch.subprocess, "Popen", start)

    def set_signal(_signal, callback):
        if callable(callback):
            callback(15, None)
        return None

    monkeypatch.setattr(launch.signal, "signal", set_signal)
    with pytest.raises(SystemExit) as result:
        launch.main()
    assert result.value.code == 0
    assert captured["private"] == 0o600
    assert not captured["exists"].exists()
    assert "fixture-only-client-value" not in json.dumps(captured["args"])
    assert "fixture-only-client-value" in captured["config"]
    child.terminate.assert_called_once()


def test_launcher_stops_child_on_keyboard_interrupt(monkeypatch):
    monkeypatch.setattr(launch, "Settings", lambda: Settings(_env_file=None))
    child = Mock()
    child.wait.side_effect = [KeyboardInterrupt(), 0]
    monkeypatch.setattr(launch.subprocess, "Popen", Mock(return_value=child))
    monkeypatch.setattr(launch.signal, "signal", Mock())
    launch.main()
    child.terminate.assert_called_once()
