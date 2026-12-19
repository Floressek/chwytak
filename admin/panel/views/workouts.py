"""Shared workout editing, exact board selection and immutable-version restoration."""

import copy
from dataclasses import replace
from uuid import uuid4

import streamlit as st

from panel import state
from panel.client import AdminApi, image_bytes
from panel.components.holds import holds_canvas
from panel.config import Settings
from panel.drafts import Json
from panel.drafts.workouts import (
    FINGER_LABELS,
    FINGERS,
    LEVEL_LABELS,
    LEVELS,
    WorkoutDraft,
    checked_video,
    new_set,
    workout_draft,
)


def _open_draft(draft: WorkoutDraft) -> None:
    st.session_state[state.WORKOUT_DRAFT] = draft
    st.rerun()


def _versions(api: AdminApi, workouts: list[Json]) -> None:
    by_id = {item["id"]: item for item in workouts}
    selected = st.selectbox(
        "Trening publiczny",
        list(by_id),
        index=None,
        format_func=lambda value: (
            f"{by_id[value]['name']} · aktywna v{by_id[value]['active_version']}"
        ),
        key=f"open_workout_{state.revision('workouts')}",
    )
    edit, create = st.columns(2)
    with edit:
        if st.button("Edytuj aktywną wersję", disabled=selected is None, use_container_width=True):
            _open_draft(workout_draft(by_id[str(selected)]))
    with create:
        if st.button("Nowy trening publiczny", use_container_width=True):
            _open_draft(WorkoutDraft())
    if not selected:
        return
    with st.expander("Historia wersji i przywracanie"):
        versions = api.versions(selected)
        chosen = st.selectbox(
            "Wersja treningu",
            range(len(versions)),
            index=len(versions) - 1,
            format_func=lambda index: (
                f"v{versions[index]['version']} · {versions[index]['name']} · "
                f"{versions[index]['created_at']}"
                + (" · wideo" if versions[index]["has_video"] else "")
            ),
        )
        version = versions[chosen]
        st.json(
            {
                key: version.get(key)
                for key in (
                    "name",
                    "description",
                    "level",
                    "warmup_seconds",
                    "hangboard_id",
                    "hangboard_version",
                    "sets",
                )
            },
            expanded=False,
        )
        if version["has_video"] and st.toggle(
            "Pokaż wideo tej wersji", key=f"version_video_{selected}_{version['version']}"
        ):
            st.video(api.video(selected, version["version"])["url"])
        if st.button("Edytuj na podstawie tej wersji"):
            _open_draft(workout_draft(version))
        restore = st.checkbox(
            "Potwierdzam wybór tej wersji jako aktywnej",
            key=f"restore_confirm_{selected}_{version['version']}",
        )
        if st.button(
            "Przywróć wybraną wersję",
            disabled=not restore or version["version"] == version["active_version"],
        ):
            result = api.restore(selected, version["version"])
            state.finish(
                f"Aktywna wersja treningu: v{result['active_version']}. "
                "Historia wykonań pozostała bez zmian.",
                "workouts",
                state.WORKOUT_DRAFT,
            )
    with st.expander("Usuń trening"):
        st.caption(
            "Usuwa trening ze wszystkimi wersjami i wideo. Tego nie da się cofnąć. Treningu, "
            "który ktoś już wykonał, nie można usunąć, bo jest częścią historii użytkowników."
        )
        confirmed = st.checkbox(
            "Rozumiem, że usunięcie jest nieodwracalne", key=f"delete_workout_confirm_{selected}"
        )
        if st.button("Usuń trening na stałe", disabled=not confirmed):
            api.delete_workout(selected)
            draft = state.workout_draft()
            stale = [state.WORKOUT_DRAFT] if draft and draft.id == selected else []
            state.finish(f"Usunięto trening {by_id[selected]['name']}.", "workouts", *stale)


def _video_editor(api: AdminApi, draft: WorkoutDraft, active: Json | None, limit: int) -> None:
    st.subheader("Wideo instruktażowe")
    if active is not None and active["has_video"]:
        st.caption(
            "Aktywna wersja ma wideo. Nowa wersja je zachowa, chyba że wgrasz inne lub je usuniesz."
        )
        if st.toggle("Pokaż wideo aktywnej wersji", key=f"active_video_{draft.uid}"):
            st.video(api.video(str(draft.id))["url"])
        draft.remove_video = st.checkbox(
            "Zapisz nową wersję bez wideo",
            value=draft.remove_video,
            key=f"remove_video_{draft.uid}",
            disabled=bool(draft.video),
        )
    uploaded = st.file_uploader(
        "Nowe wideo MP4 (opcjonalnie)", type=["mp4"], key=f"video_{draft.video_key}"
    )
    video = uploaded.getvalue() if uploaded is not None else b""
    if video != draft.video:
        draft.video = checked_video(video, limit) if video else b""


def _set_editor(item: Json, board: Json, prefix: str) -> None:
    a, b, c, d = st.columns(4)
    fields = [
        (a, "repetitions", "Powtórzenia", 1, 1000),
        (b, "hang_duration_seconds", "Zwis [s]", 1, 86400),
        (c, "rest_between_repetitions_seconds", "Przerwa między powtórzeniami [s]", 0, 86400),
        (d, "rest_after_set_seconds", "Przerwa po serii [s]", 0, 86400),
    ]
    for column, field, label, low, high in fields:
        with column:
            item[field] = st.number_input(
                label,
                min_value=low,
                max_value=high,
                value=int(item[field]),
                step=1,
                key=f"{prefix}_{field}",
            )
    holds = {hold["id"]: hold for hold in board["holds"]}
    grips = {grip["hand"]: grip for grip in item["grips"]}
    updated = []
    for column, hand, label in zip(
        st.columns(2), ("LEFT", "RIGHT"), ("Lewa dłoń", "Prawa dłoń"), strict=True
    ):
        with column:
            enabled = st.checkbox(label, value=hand in grips, key=f"{prefix}_{hand}_enabled")
            if not enabled:
                continue
            previous = grips.get(hand, {"hold_id": None, "fingers": []})
            options = list(holds)
            index = options.index(previous["hold_id"]) if previous["hold_id"] in holds else None
            hold_id = st.selectbox(
                "Chwyt",
                options,
                index=index,
                format_func=lambda value: (
                    f"{holds[value]['name']} · {holds[value]['type']}"
                    + (
                        f" · {holds[value]['depth_mm']:g} mm"
                        if holds[value]["depth_mm"] is not None
                        else ""
                    )
                ),
                key=f"{prefix}_{hand}_hold_{board['id']}_{board['version']}",
            )
            fingers = st.multiselect(
                "Palce",
                FINGERS,
                default=previous["fingers"],
                format_func=lambda finger: FINGER_LABELS[finger],
                key=f"{prefix}_{hand}_fingers",
            )
            updated.append(
                {
                    "hand": hand,
                    "hold_id": hold_id,
                    "fingers": [finger for finger in FINGERS if finger in fingers],
                }
            )
    item["grips"] = updated


def page(api: AdminApi, settings: Settings) -> None:
    """Manage only shared definitions, preserving exact board and workout versions."""
    st.header("Treningi publiczne")
    st.caption("Każda seria ma własne chwyty, palce i przerwy. Zapis tworzy nową wersję.")
    workouts = api.workouts()
    _versions(api, workouts)
    draft = state.workout_draft()
    if draft is None:
        return
    st.divider()
    boards = api.boards()
    if not boards:
        st.info("Najpierw opublikuj tablicę w Katalogu tablic.")
        return
    by_id = {board["id"]: board for board in boards}
    draft.name = st.text_input(
        "Nazwa treningu", value=draft.name, max_chars=160, key=f"workout_name_{draft.uid}"
    )
    draft.description = st.text_area(
        "Opis treningu",
        value=draft.description,
        max_chars=2000,
        key=f"workout_description_{draft.uid}",
    )
    levels: list[str | None] = [None, *LEVELS]
    draft.level = st.selectbox(
        "Poziom trudności",
        levels,
        index=levels.index(draft.level) if draft.level in levels else 0,
        format_func=lambda value: "Nie określono" if value is None else LEVEL_LABELS[value],
        key=f"workout_level_{draft.uid}",
    )
    draft.warmup_seconds = int(
        st.number_input(
            "Rozgrzewka [s]",
            min_value=0,
            max_value=86400,
            value=draft.warmup_seconds,
            step=1,
            key=f"workout_warmup_{draft.uid}",
        )
    )
    st.caption("Ćwiczenie, technika i obciążenie serii przechodzą do nowej wersji bez zmian.")
    board_id = st.selectbox(
        "Tablica treningu",
        list(by_id),
        index=list(by_id).index(draft.board_id) if draft.board_id in by_id else 0,
        format_func=lambda value: by_id[value]["name"],
        key=f"workout_board_{draft.uid}",
    )
    if board_id != draft.board_id:
        draft.board_id = board_id
        draft.board_version = by_id[board_id]["version"]
    draft.board_version = int(
        st.number_input(
            "Wersja tablicy",
            min_value=1,
            max_value=by_id[board_id]["version"],
            value=draft.board_version,
            step=1,
            key=f"workout_board_version_{draft.uid}_{board_id}",
        )
    )
    board = api.board(board_id, draft.board_version)
    images: dict[str, bytes] = st.session_state.setdefault(state.PREVIEW_IMAGES, {})
    image_key = f"{board_id}:{draft.board_version}"
    if image_key not in images:
        images[image_key] = image_bytes(board["image_url"], settings.image_limit)
    preview = st.selectbox(
        "Podgląd serii",
        range(len(draft.sets)),
        format_func=lambda index: f"Seria {index + 1}",
        key=f"preview_set_{draft.uid}",
    )
    selected_hand = st.radio(
        "Dłoń wybierana na zdjęciu",
        ["LEFT", "RIGHT"],
        format_func=lambda value: "Lewa" if value == "LEFT" else "Prawa",
        horizontal=True,
        key=f"preview_hand_{draft.uid}",
    )
    grips = draft.sets[preview]["grips"]
    highlights: dict[str, str] = {}
    for grip in grips:
        if grip["hold_id"]:
            highlights[grip["hold_id"]] = "BOTH" if grip["hold_id"] in highlights else grip["hand"]
    selected_hold = next((grip["hold_id"] for grip in grips if grip["hand"] == selected_hand), None)
    event = holds_canvas(
        images[image_key],
        board["holds"],
        key=f"workout_canvas_{draft.uid}",
        selected=selected_hold,
        highlights=highlights,
        title=board["name"],
    )
    st.caption(
        "Niebieski: lewa dłoń · pomarańczowy: prawa · fioletowy: obie. "
        "Kliknięcie przypisuje chwyt do wybranej dłoni w serii podglądu."
    )
    if event and event.get("type") == "select":
        grip = next((item for item in grips if item["hand"] == selected_hand), None)
        if grip is None:
            grips.append({"hand": selected_hand, "hold_id": event["id"], "fingers": []})
        else:
            grip["hold_id"] = event["id"]
        prefix = f"set_{draft.uid}_{preview}_{selected_hand}"
        st.session_state[f"{prefix}_enabled"] = True
        st.session_state[f"{prefix}_hold_{board_id}_{board['version']}"] = event["id"]
        st.rerun()
    for index, item in enumerate(draft.sets):
        with st.expander(f"Seria {index + 1}", expanded=True):
            _set_editor(item, board, f"set_{draft.uid}_{index}")
            duplicate, remove, up = st.columns(3)
            with duplicate:
                if st.button(
                    "Duplikuj serię",
                    key=f"duplicate_{draft.uid}_{index}",
                    disabled=len(draft.sets) >= 100,
                ):
                    draft.sets.append(copy.deepcopy(item))
                    st.rerun()
            with remove:
                if st.button(
                    "Usuń serię", key=f"remove_{draft.uid}_{index}", disabled=len(draft.sets) == 1
                ):
                    draft.sets.pop(index)
                    # A new uid gives the shifted sets fresh widget keys.
                    _open_draft(replace(draft, uid=uuid4().hex))
            with up:
                if st.button("Przenieś wyżej", key=f"up_{draft.uid}_{index}", disabled=index == 0):
                    draft.sets[index - 1], draft.sets[index] = (
                        draft.sets[index],
                        draft.sets[index - 1],
                    )
                    _open_draft(replace(draft, uid=uuid4().hex))
    if st.button("Dodaj serię", disabled=len(draft.sets) >= 100):
        draft.sets.append(new_set())
        st.rerun()
    st.divider()
    active = next((item for item in workouts if item["id"] == draft.id), None)
    _video_editor(api, draft, active, settings.video_limit)
    st.divider()
    confirmed = st.checkbox(
        "Sprawdziłem serie, palce i wersję tablicy", key=f"workout_confirm_{draft.uid}"
    )
    if st.button("Zapisz nową wersję treningu", type="primary", disabled=not confirmed):
        result = api.save_workout(
            draft.definition(),
            draft.id,
            draft.video or None,
            remove_video=draft.remove_video and not draft.video,
        )
        state.finish(
            f"Zapisano {result['name']} · v{result['version']}.", "workouts", state.WORKOUT_DRAFT
        )
