"""Draft geometry editing and complete, immutable board publications."""

import json

import streamlit as st

from panel import state
from panel.client import AdminApi, image_bytes
from panel.components.holds import holds_canvas
from panel.config import Settings
from panel.drafts import DraftError, Json
from panel.drafts.boards import (
    HOLD_TYPES,
    BoardDraft,
    Position,
    checked_image,
    imported_draft,
    sample_draft,
    samples,
)


def _set_draft(draft: BoardDraft) -> None:
    st.session_state.pop(state.BOARD_UNDO, None)
    st.session_state[state.BOARD_DRAFT] = draft
    st.rerun()


def _sources(api: AdminApi, boards: list[Json], settings: Settings) -> None:
    with st.expander("Otwórz publikację lub szkic", expanded=state.board_draft() is None):
        existing, starter = st.columns(2)
        with existing:
            options = {board["id"]: board for board in boards}
            selected = st.selectbox(
                "Opublikowana tablica",
                list(options),
                index=None,
                format_func=lambda value: (
                    f"{options[value]['name']} · v{options[value]['version']}"
                ),
                key=f"open_board_id_{state.revision('boards')}",
            )
            version = 1
            if selected:
                version = int(
                    st.number_input(
                        "Wersja do otwarcia",
                        min_value=1,
                        max_value=options[selected]["version"],
                        value=options[selected]["version"],
                        step=1,
                    )
                )
            if st.button(
                "Edytuj jako nową wersję", disabled=selected is None, use_container_width=True
            ):
                board = api.board(str(selected), version)
                draft = imported_draft(board, image_bytes(board["image_url"], settings.image_limit))
                draft.source_version = board["version"]
                _set_draft(draft)
        with starter:
            starters = samples(settings.catalog_dir)
            chosen = st.selectbox(
                "Szkic startowy",
                range(len(starters)),
                index=None,
                format_func=lambda index: starters[index]["name"],
                key="sample_board",
            )
            if st.button(
                "Wczytaj szkic Beastmakera", disabled=chosen is None, use_container_width=True
            ):
                _set_draft(
                    sample_draft(
                        settings.catalog_dir, starters[chosen if chosen is not None else 0]
                    )
                )
            if st.button("Nowa tablica", use_container_width=True):
                _set_draft(BoardDraft())
        saved = st.file_uploader(
            "Wczytaj zapisany szkic JSON", type=["json"], key="saved_board_json"
        )
        if st.button("Otwórz plik szkicu", disabled=saved is None) and saved is not None:
            if saved.size > 200_000:
                raise DraftError("Szkic JSON jest za duży.")
            _set_draft(imported_draft(json.loads(saved.getvalue())))


def _delete_board(api: AdminApi, boards: list[Json]) -> None:
    if not boards:
        return
    with st.expander("Usuń tablicę"):
        st.caption(
            "Usuwa wszystkie wersje, chwyty i zdjęcia. Tego nie da się cofnąć. Tablicy używanej "
            "przez jakikolwiek trening, także prywatny trening użytkownika, nie można usunąć."
        )
        options = {board["id"]: board for board in boards}
        selected = st.selectbox(
            "Tablica do usunięcia",
            list(options),
            index=None,
            format_func=lambda value: f"{options[value]['name']} · {value}",
            key=f"delete_board_id_{state.revision('boards')}",
        )
        confirmed = st.checkbox(
            "Rozumiem, że usunięcie jest nieodwracalne",
            key=f"delete_board_confirm_{selected}",
            disabled=selected is None,
        )
        if st.button("Usuń tablicę na stałe", disabled=selected is None or not confirmed):
            api.delete_board(str(selected))
            draft = state.board_draft()
            stale = [state.BOARD_DRAFT, state.BOARD_UNDO] if draft and draft.id == selected else []
            state.finish(
                f"Usunięto tablicę {options[str(selected)]['name']}.",
                "boards",
                state.PREVIEW_IMAGES,
                *stale,
            )


def _hold_fields(draft: BoardDraft) -> None:
    ids = [hold["id"] for hold in draft.holds]
    if not ids:
        st.info("Narysuj pierwszy chwyt na zdjęciu.")
        return
    selected = st.selectbox(
        "Wybrany chwyt",
        ids,
        index=ids.index(draft.selected) if draft.selected in ids else 0,
        format_func=lambda hold_id: str(
            next(hold["name"] for hold in draft.holds if hold["id"] == hold_id)
        ),
        key=f"hold_select_{draft.uid}_{draft.revision}",
    )
    draft.selected = selected
    hold = draft.select(selected or "")
    if hold is None:
        return
    with st.form(f"hold_form_{draft.uid}_{draft.revision}_{selected}"):
        name = st.text_input("Nazwa chwytu", value=hold["name"], max_chars=160)
        hold_id = st.text_input(
            "ID chwytu",
            value=hold["id"],
            max_chars=80,
            help=(
                "Unikalny identyfikator w tej wersji tablicy. Małe litery, cyfry, "
                "myślnik lub podkreślenie."
            ),
        )
        kind = st.selectbox(
            "Typ chwytu",
            [None, *HOLD_TYPES],
            index=HOLD_TYPES.index(hold["type"]) + 1 if hold["type"] in HOLD_TYPES else 0,
            format_func=lambda value: value or "Wybierz typ",
        )
        depth = st.number_input(
            "Głębokość [mm]",
            min_value=0.1,
            max_value=1000.0,
            value=float(hold["depth_mm"]) if hold["depth_mm"] is not None else None,
            step=0.5,
            placeholder="Opcjonalnie",
        )
        a, b = st.columns(2)
        position: Json = {}
        for column, fields in ((a, ("x", "width")), (b, ("y", "height"))):
            with column:
                for field in fields:
                    position[field] = st.number_input(
                        field,
                        min_value=0.0,
                        max_value=1.0,
                        value=float(hold["position"][field]),
                        step=0.001,
                        format="%.6f",
                    )
        if st.form_submit_button("Zastosuj dane chwytu", type="primary"):
            position = Position.model_validate(position).model_dump()
            if any(other["id"] == hold_id and other is not hold for other in draft.holds):
                raise DraftError("ID chwytu musi być unikalny.")
            hold.update(id=hold_id, name=name, type=kind, depth_mm=depth, position=position)
            draft.selected = hold_id
            draft.revision += 1
            st.rerun()
    if st.button("Usuń chwyt ze szkicu", key=f"remove_hold_{draft.uid}_{selected}"):
        st.session_state[state.BOARD_UNDO] = list(draft.holds)
        draft.holds = [item for item in draft.holds if item["id"] != selected]
        draft.selected = None
        draft.revision += 1
        st.rerun()


def page(api: AdminApi, settings: Settings) -> None:
    """Edit only session-local drafts; publish a complete immutable version on explicit submit."""
    st.header("Katalog tablic")
    st.caption("Zaznacz obszary na zdjęciu, opisz chwyty i opublikuj nową wersję.")
    boards = api.boards()
    _sources(api, boards, settings)
    _delete_board(api, boards)
    draft = state.board_draft()
    if draft is None:
        return
    st.divider()
    name, slug = st.columns(2)
    with name:
        draft.name = st.text_input(
            "Nazwa tablicy", value=draft.name, max_chars=160, key=f"board_name_{draft.uid}"
        )
    with slug:
        draft.id = st.text_input(
            "ID tablicy",
            value=draft.id,
            max_chars=80,
            disabled=draft.source_version is not None,
            key=f"board_slug_{draft.uid}",
        )
    uploaded = st.file_uploader(
        "Zdjęcie PNG lub JPEG", type=["png", "jpg", "jpeg"], key=f"photo_{draft.uid}"
    )
    if uploaded is not None and uploaded.getvalue() != draft.image:
        draft.image = checked_image(uploaded.getvalue(), settings.image_limit)
        draft.revision += 1
    if draft.source_version is not None:
        st.info(
            f"Edytujesz szkic na podstawie v{draft.source_version}. "
            "Publikacja utworzy kolejną wersję; historia pozostanie bez zmian."
        )
    if not draft.image:
        st.info("Dodaj zdjęcie, aby zaznaczyć chwyty.")
        return
    st.caption(
        f"{len(draft.holds)} chwytów · {len(draft.image) / 1024:.0f} KB · "
        "współrzędne względem całego zdjęcia"
    )
    canvas_column, details = st.columns([3, 1], gap="large")
    with details:
        _hold_fields(draft)
    with canvas_column:
        mode = st.radio(
            "Narzędzie",
            ["Wybieraj i poprawiaj", "Rysuj nowy chwyt"],
            horizontal=True,
            key=f"tool_{draft.uid}",
        )
        event = holds_canvas(
            draft.image,
            draft.holds,
            key=f"board_canvas_{draft.uid}",
            selected=draft.selected,
            mode="draw" if mode == "Rysuj nowy chwyt" else "edit",
            title=draft.name,
        )
        if event:
            if event.get("type") == "add":
                draft.add_region(event["position"])
            elif event.get("type") == "select" and draft.select(event.get("id", "")):
                draft.selected = event["id"]
                draft.revision += 1
            elif event.get("type") == "update":
                hold = draft.select(event.get("id", ""))
                if hold is not None:
                    hold["position"] = Position.model_validate(event["position"]).model_dump()
                    draft.revision += 1
            st.rerun()
        st.caption(
            "Zmiany dotyczą szkicu. Zastosuj dane formularza chwytu przed "
            "publikacją. Po wymianie zdjęcia sprawdź wszystkie obszary."
        )
        undo: list[Json] | None = st.session_state.get(state.BOARD_UNDO)
        if undo is not None and st.button("Cofnij usunięcie chwytu"):
            draft.holds = undo
            st.session_state.pop(state.BOARD_UNDO, None)
            draft.revision += 1
            st.rerun()
        with st.expander("Typy nieopisanych chwytów"):
            pending = sum(hold["type"] is None for hold in draft.holds)
            st.write(f"Bez typu: {pending}. Przejrzyj szkic przed publikacją.")
            kind = st.selectbox("Typ do przypisania", HOLD_TYPES, key="bulk_hold_type")
            if st.button("Przypisz do chwytów bez typu", disabled=pending == 0):
                for hold in draft.holds:
                    if hold["type"] is None:
                        hold["type"] = kind
                draft.revision += 1
                st.rerun()
    st.divider()
    download, publish = st.columns([1, 2])
    with download:
        st.download_button(
            "Pobierz szkic JSON",
            draft.export(),
            file_name=f"{draft.id or 'tablica'}.draft.json",
            mime="application/json",
        )
    with publish:
        confirmed = st.checkbox(
            "Sprawdziłem zdjęcie, typy i pozycje chwytów",
            key=f"board_confirm_{draft.uid}_{draft.revision}",
        )
        if st.button("Opublikuj nową wersję tablicy", type="primary", disabled=not confirmed):
            result = api.publish(
                draft.id, draft.definition(), checked_image(draft.image, settings.image_limit)
            )
            state.finish(
                f"Opublikowano {result['name']} · v{result['version']}.",
                "boards",
                state.BOARD_DRAFT,
                state.BOARD_UNDO,
            )
