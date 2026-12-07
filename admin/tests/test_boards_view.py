import copy

from panel.drafts.boards import BoardDraft
from tests.ui import HOLD, PNG, button, widget


def test_catalog_publication_sends_complete_draft_and_original_photo(app_setup):
    at, api = app_setup
    at.session_state["board_draft"] = BoardDraft(
        id="board", name="Board", image=PNG, holds=[copy.deepcopy(HOLD)]
    )
    at.run()
    assert not at.exception
    assert button(at, "Opublikuj nową wersję tablicy").disabled
    widget(at.checkbox, "Sprawdziłem zdjęcie, typy i pozycje chwytów").check().run()
    button(at, "Opublikuj nową wersję tablicy").click().run()
    assert not at.exception
    api.publish.assert_called_once()
    assert api.publish.call_args.args[2] == PNG
    assert api.publish.call_args.args[1]["holds"][0]["id"] == "left"
    assert at.success


def test_hold_depth_and_position_are_saved_only_after_form_submit(app_setup):
    at, _ = app_setup
    at.session_state["board_draft"] = BoardDraft(
        id="board", name="Board", image=PNG, holds=[copy.deepcopy(HOLD)]
    )
    at.run()
    widget(at.number_input, "Głębokość [mm]").set_value(20.0)
    widget(at.number_input, "x").set_value(0.2)
    button(at, "Zastosuj dane chwytu").click().run()
    assert not at.exception
    hold = at.session_state["board_draft"].holds[0]
    assert hold["depth_mm"] == 20.0
    assert hold["position"]["x"] == 0.2
    button(at, "Usuń chwyt ze szkicu").click().run()
    assert not at.session_state["board_draft"].holds
    button(at, "Cofnij usunięcie chwytu").click().run()
    assert at.session_state["board_draft"].holds[0]["id"] == "left"


def test_opening_old_publication_preserves_exact_version_and_ids(app_setup):
    at, api = app_setup
    at.run()
    widget(at.selectbox, "Opublikowana tablica").select("board").run()
    widget(at.number_input, "Wersja do otwarcia").set_value(1)
    button(at, "Edytuj jako nową wersję").click().run()
    assert not at.exception
    api.board.assert_called_with("board", 1)
    draft = at.session_state["board_draft"]
    assert draft.id == "board"
    assert widget(at.text_input, "ID tablicy").disabled


def test_unclassified_hold_shows_the_specific_draft_message(app_setup):
    at, api = app_setup
    at.session_state["board_draft"] = BoardDraft(
        id="board", name="Board", image=PNG, holds=[copy.deepcopy(HOLD) | {"type": None}]
    )
    at.run()
    widget(at.checkbox, "Sprawdziłem zdjęcie, typy i pozycje chwytów").check().run()
    button(at, "Opublikuj nową wersję tablicy").click().run()
    assert not at.exception
    assert at.error[0].value == "Ustaw typ każdego chwytu przed publikacją."
    api.publish.assert_not_called()


def test_canvas_add_and_selection_events_update_only_the_draft(app_setup, monkeypatch):
    at, api = app_setup
    events = iter([{"type": "add", "position": HOLD["position"]}, None, None])
    monkeypatch.setattr(
        "panel.views.boards.holds_canvas", lambda *_args, **_kwargs: next(events, None)
    )
    at.session_state["board_draft"] = BoardDraft(id="board", name="Board", image=PNG)
    at.run()
    assert not at.exception
    assert len(at.session_state["board_draft"].holds) == 1
    api.publish.assert_not_called()


def test_bulk_classification_is_an_explicit_draft_change(app_setup):
    at, api = app_setup
    at.session_state["board_draft"] = BoardDraft(
        id="board", name="Board", image=PNG, holds=[copy.deepcopy(HOLD) | {"type": None}]
    )
    at.run()
    button(at, "Przypisz do chwytów bez typu").click().run()
    assert not at.exception
    assert at.session_state["board_draft"].holds[0]["type"] == "EDGE"
    api.publish.assert_not_called()


def test_board_deletion_requires_confirmation_and_clears_its_draft(app_setup):
    at, api = app_setup
    at.session_state["board_draft"] = BoardDraft(
        id="board", name="Board", image=PNG, holds=[copy.deepcopy(HOLD)], source_version=2
    )
    at.run()
    widget(at.selectbox, "Tablica do usunięcia").select("board").run()
    assert button(at, "Usuń tablicę na stałe").disabled
    widget(at.checkbox, "Rozumiem, że usunięcie jest nieodwracalne").check().run()
    button(at, "Usuń tablicę na stałe").click().run()
    assert not at.exception
    api.delete_board.assert_called_once_with("board")
    assert "board_draft" not in at.session_state
    assert at.success[0].value == "Usunięto tablicę Board."
