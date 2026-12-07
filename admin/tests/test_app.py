from unittest.mock import Mock

import pytest

from panel.client import ApiError
from tests.ui import PNG, button, widget


def test_unauthenticated_screen_never_calls_api(app_setup):
    at, api = app_setup
    at.user = {"is_logged_in": False}
    at.run()
    assert not at.exception
    assert button(at, "Zaloguj z Google")
    api.me.assert_not_called()


def test_missing_auth_configuration_shows_setup_without_opening_catalog(app_setup, monkeypatch):
    at, api = app_setup
    monkeypatch.delenv("ADMIN_COOKIE_SECRET")
    at.run()
    assert not at.exception
    assert "Skonfiguruj" in at.info[0].value
    api.me.assert_not_called()


@pytest.mark.parametrize("status", [401, 403])
def test_backend_authorization_failure_does_not_render_editor(app_setup, status):
    at, api = app_setup
    api.me.side_effect = ApiError("Brak uprawnień", status)
    at.run()
    assert not at.exception
    assert at.error[0].value == "Brak uprawnień"
    api.boards.assert_not_called()
    api.close.assert_called_once()


def test_missing_id_token_requires_reauthentication(app_setup):
    at, api = app_setup
    at.user = {"is_logged_in": True, "tokens": {}}
    at.run()
    assert not at.exception
    assert at.warning
    api.me.assert_not_called()


def test_unexpected_data_shape_shows_generic_message_and_logs_only_its_type(app_setup, caplog):
    at, api = app_setup
    api.boards.side_effect = KeyError("sensitive-field")
    at.run()
    assert not at.exception
    assert at.error[0].value.startswith("Sprawdź dane szkicu")
    assert "error_type=KeyError" in caplog.text
    assert "sensitive-field" not in caplog.text


def test_login_button_starts_native_oidc_flow(app_setup, monkeypatch):
    import streamlit as st

    at, api = app_setup
    login = Mock()
    monkeypatch.setattr(st, "login", login)
    at.user = {"is_logged_in": False}
    at.run()
    button(at, "Zaloguj z Google").click().run()
    login.assert_called_once()
    api.me.assert_not_called()


def test_refresh_removes_only_preview_cache_and_keeps_drafts(app_setup):
    at, _ = app_setup
    at.session_state["preview_images"] = {"old": PNG}
    at.run()
    button(at, "Odśwież dane").click().run()
    assert "preview_images" not in at.session_state
    assert not at.exception


def test_new_board_and_workout_buttons_start_blank_drafts(app_setup):
    at, _ = app_setup
    at.run()
    button(at, "Nowa tablica").click().run()
    assert at.session_state["board_draft"].holds == []
    widget(at.radio, "Sekcja").set_value("Treningi publiczne").run()
    button(at, "Nowy trening publiczny").click().run()
    assert at.session_state["workout_draft"].id is None
