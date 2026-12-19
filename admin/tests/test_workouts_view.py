import copy

from panel.client import ApiError
from panel.drafts.workouts import WorkoutDraft
from tests.ui import MP4, SET, WORKOUT, button, video_uploader, widget


def test_workout_edit_keeps_old_board_version_and_saves_new_workout_version(app_setup):
    at, api = app_setup
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["workout_draft"] = WorkoutDraft(
        id="workout", name="Workout", board_id="board", board_version=1, sets=[copy.deepcopy(SET)]
    )
    at.run()
    assert not at.exception
    api.board.assert_called_with("board", 1)
    widget(at.number_input, "Przerwa między powtórzeniami [s]").set_value(4).run()
    widget(at.checkbox, "Sprawdziłem serie, palce i wersję tablicy").check().run()
    button(at, "Zapisz nową wersję treningu").click().run()
    assert not at.exception
    definition, identity, video = api.save_workout.call_args.args
    assert identity == "workout"
    assert video is None
    assert api.save_workout.call_args.kwargs == {"remove_video": False}
    assert definition["hangboard_version"] == 1
    assert definition["sets"][0]["rest_between_repetitions_seconds"] == 4
    assert at.success


def test_plan_details_are_edited_and_set_extras_survive_a_new_version(app_setup):
    at, api = app_setup
    at.session_state["page"] = "Treningi publiczne"
    detailed = copy.deepcopy(SET) | {"technique": "OPEN_HAND", "added_load_kg": 5.0}
    at.session_state["workout_draft"] = WorkoutDraft(
        id="workout", name="Workout", board_id="board", board_version=1, sets=[detailed]
    )
    at.run()
    widget(at.text_area, "Opis treningu").input("Blok siłowy").run()
    widget(at.selectbox, "Poziom trudności").select("INTERMEDIATE").run()
    widget(at.number_input, "Rozgrzewka [s]").set_value(240).run()
    widget(at.checkbox, "Sprawdziłem serie, palce i wersję tablicy").check().run()
    button(at, "Zapisz nową wersję treningu").click().run()
    assert not at.exception
    definition = api.save_workout.call_args.args[0]
    assert (definition["description"], definition["level"], definition["warmup_seconds"]) == (
        "Blok siłowy",
        "INTERMEDIATE",
        240,
    )
    assert definition["sets"][0]["technique"] == "OPEN_HAND"
    assert definition["sets"][0]["added_load_kg"] == 5.0


def test_workout_versions_can_be_restored_without_editing_history(app_setup):
    at, api = app_setup
    at.session_state["page"] = "Treningi publiczne"
    at.run()
    widget(at.selectbox, "Trening publiczny").select("workout").run()
    widget(at.selectbox, "Wersja treningu").select(0).run()
    assert button(at, "Przywróć wybraną wersję").disabled
    widget(at.checkbox, "Potwierdzam wybór tej wersji jako aktywnej").check().run()
    button(at, "Przywróć wybraną wersję").click().run()
    assert not at.exception
    api.restore.assert_called_once_with("workout", 1)
    api.save_workout.assert_not_called()


def test_incomplete_grips_cannot_be_published(app_setup):
    at, api = app_setup
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["workout_draft"] = WorkoutDraft(
        name="Workout", board_id="board", board_version=1
    )
    at.run()
    widget(at.checkbox, "Sprawdziłem serie, palce i wersję tablicy").check().run()
    button(at, "Zapisz nową wersję treningu").click().run()
    assert not at.exception
    assert at.error[0].value == "Każda seria wymaga chwytu i palców dla co najmniej jednej dłoni."
    api.save_workout.assert_not_called()


def test_duplicate_delete_and_reorder_sets_preserve_individual_grips(app_setup):
    at, _ = app_setup
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["workout_draft"] = WorkoutDraft(
        name="Workout", board_id="board", board_version=1, sets=[copy.deepcopy(SET)]
    )
    at.run()
    button(at, "Duplikuj serię").click().run()
    assert not at.exception
    draft = at.session_state["workout_draft"]
    assert len(draft.sets) == 2
    assert draft.sets[0] is not draft.sets[1]
    [value for value in at.button if value.label == "Przenieś wyżej"][1].click().run()
    assert not at.exception
    button(at, "Usuń serię").click().run()
    assert len(at.session_state["workout_draft"].sets) == 1


def test_editing_selected_workout_version_keeps_its_definition(app_setup):
    at, _ = app_setup
    at.session_state["page"] = "Treningi publiczne"
    at.run()
    widget(at.selectbox, "Trening publiczny").select("workout").run()
    button(at, "Edytuj aktywną wersję").click().run()
    assert at.session_state["workout_draft"].id == "workout"
    button(at, "Edytuj na podstawie tej wersji").click().run()
    assert at.session_state["workout_draft"].sets == [SET]


def test_a_missing_catalog_disables_workout_creation(app_setup):
    at, api = app_setup
    api.boards.return_value = []
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["workout_draft"] = WorkoutDraft()
    at.run()
    assert "Najpierw opublikuj" in at.info[0].value
    api.save_workout.assert_not_called()


def test_save_clears_the_old_selected_label_after_active_version_changes(app_setup):
    at, api = app_setup
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["open_workout_0"] = "workout"
    at.session_state["workout_draft"] = WorkoutDraft(
        id="workout", name="Changed", board_id="board", board_version=1, sets=[copy.deepcopy(SET)]
    )
    at.run()
    widget(at.checkbox, "Sprawdziłem serie, palce i wersję tablicy").check().run()
    api.workouts.return_value = [WORKOUT | {"name": "Changed", "version": 3, "active_version": 3}]
    button(at, "Zapisz nową wersję treningu").click().run()
    assert not at.exception
    assert widget(at.selectbox, "Trening publiczny").value is None
    assert widget(at.selectbox, "Trening publiczny").key == "open_workout_1"
    assert "Changed" in widget(at.selectbox, "Trening publiczny").options[0]


def test_restore_clears_selection_before_rendering_the_new_active_label(app_setup):
    at, api = app_setup
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["open_workout_0"] = "workout"
    at.run()
    widget(at.selectbox, "Wersja treningu").select(0).run()
    widget(at.checkbox, "Potwierdzam wybór tej wersji jako aktywnej").check().run()
    api.workouts.return_value = [WORKOUT | {"version": 1, "active_version": 1}]
    button(at, "Przywróć wybraną wersję").click().run()
    assert not at.exception
    assert widget(at.selectbox, "Trening publiczny").value is None
    assert widget(at.selectbox, "Trening publiczny").key == "open_workout_1"


def test_new_video_is_sent_with_the_version_and_survives_set_reordering(app_setup, monkeypatch):
    at, api = app_setup
    video_uploader(monkeypatch, MP4)
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["workout_draft"] = WorkoutDraft(
        id="workout", name="Workout", board_id="board", board_version=1, sets=[copy.deepcopy(SET)]
    )
    at.run()
    button(at, "Duplikuj serię").click().run()
    [value for value in at.button if value.label == "Przenieś wyżej"][1].click().run()
    assert at.session_state["workout_draft"].video == MP4
    widget(at.checkbox, "Sprawdziłem serie, palce i wersję tablicy").check().run()
    button(at, "Zapisz nową wersję treningu").click().run()
    assert not at.exception
    assert api.save_workout.call_args.args[2] == MP4
    assert api.save_workout.call_args.kwargs == {"remove_video": False}


def test_active_video_can_be_previewed_or_left_out_of_the_new_version(app_setup):
    at, api = app_setup
    api.workouts.return_value = [WORKOUT | {"has_video": True}]
    api.video.return_value = {"url": "https://media.example/video", "expires_at": "x"}
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["workout_draft"] = WorkoutDraft(
        id="workout", name="Workout", board_id="board", board_version=1, sets=[copy.deepcopy(SET)]
    )
    at.run()
    widget(at.toggle, "Pokaż wideo aktywnej wersji").set_value(True).run()
    api.video.assert_called_with("workout")
    widget(at.checkbox, "Zapisz nową wersję bez wideo").check().run()
    widget(at.checkbox, "Sprawdziłem serie, palce i wersję tablicy").check().run()
    button(at, "Zapisz nową wersję treningu").click().run()
    assert not at.exception
    assert api.save_workout.call_args.args[2] is None
    assert api.save_workout.call_args.kwargs == {"remove_video": True}


def test_invalid_video_shows_the_draft_message(app_setup, monkeypatch):
    at, api = app_setup
    video_uploader(monkeypatch, b"not a video")
    at.session_state["page"] = "Treningi publiczne"
    at.session_state["workout_draft"] = WorkoutDraft(
        name="Workout", board_id="board", board_version=1, sets=[copy.deepcopy(SET)]
    )
    at.run()
    assert at.error[0].value == "Wybierz wideo MP4."
    api.save_workout.assert_not_called()


def test_workout_deletion_reports_when_history_keeps_it(app_setup):
    at, api = app_setup
    api.delete_workout.side_effect = ApiError("Nie można usunąć", 409)
    at.session_state["page"] = "Treningi publiczne"
    at.run()
    widget(at.selectbox, "Trening publiczny").select("workout").run()
    assert button(at, "Usuń trening na stałe").disabled
    widget(at.checkbox, "Rozumiem, że usunięcie jest nieodwracalne").check().run()
    button(at, "Usuń trening na stałe").click().run()
    assert not at.exception
    api.delete_workout.assert_called_once_with("workout")
    assert at.error[0].value == "Nie można usunąć"
    api.delete_workout.side_effect = None
    button(at, "Usuń trening na stałe").click().run()
    assert at.success[0].value == "Usunięto trening Workout."


def test_version_history_marks_and_previews_versions_with_video(app_setup):
    at, api = app_setup
    api.versions.return_value = [WORKOUT | {"version": 1, "has_video": True}, WORKOUT]
    api.video.return_value = {"url": "https://media.example/video", "expires_at": "x"}
    at.session_state["page"] = "Treningi publiczne"
    at.run()
    widget(at.selectbox, "Trening publiczny").select("workout").run()
    widget(at.selectbox, "Wersja treningu").select(0).run()
    widget(at.toggle, "Pokaż wideo tej wersji").set_value(True).run()
    assert not at.exception
    api.video.assert_called_with("workout", 1)
