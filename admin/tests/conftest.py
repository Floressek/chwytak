import copy
from unittest.mock import Mock

import pytest
from streamlit.testing.v1 import AppTest

from tests.ui import BOARD, PNG, ROOT, WORKOUT


@pytest.fixture
def app_setup(monkeypatch, tmp_path):
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("GOOGLE_ADMIN_CLIENT_ID", "test-client")
    monkeypatch.setenv("GOOGLE_ADMIN_CLIENT_SECRET", "fixture-secret")
    monkeypatch.setenv("ADMIN_COOKIE_SECRET", "fixture-cookie-" * 4)
    monkeypatch.setenv("ADMIN_CATALOG_DIR", str(tmp_path / "empty"))
    api = Mock()
    api.boards.return_value = [copy.deepcopy(BOARD)]
    api.workouts.return_value = [copy.deepcopy(WORKOUT)]
    api.versions.return_value = [WORKOUT | {"version": 1}, WORKOUT]
    api.board.return_value = BOARD
    api.publish.return_value = BOARD
    api.save_workout.return_value = WORKOUT | {"version": 3}
    api.restore.return_value = WORKOUT | {"active_version": 1}
    monkeypatch.setattr("panel.client.AdminApi", Mock(return_value=api))
    monkeypatch.setattr("panel.views.boards.image_bytes", lambda *_: PNG)
    monkeypatch.setattr("panel.views.workouts.image_bytes", lambda *_: PNG)
    monkeypatch.setattr("panel.views.boards.holds_canvas", lambda *_args, **_kwargs: None)
    monkeypatch.setattr("panel.views.workouts.holds_canvas", lambda *_args, **_kwargs: None)
    import httpx

    monkeypatch.setattr(
        httpx.Client, "send", Mock(side_effect=AssertionError("UI tests must not open sockets"))
    )
    at = AppTest.from_file(str(ROOT / "panel" / "app.py"), default_timeout=10)
    at.user = {"is_logged_in": True, "tokens": {"id": "fixture-id-token"}}
    return at, api
