"""Session-state keys shared by the views, and the common ending of a successful write."""

from typing import Literal, NoReturn

import streamlit as st

from panel.drafts.boards import BoardDraft
from panel.drafts.workouts import WorkoutDraft

PAGE = "page"
BOARD_DRAFT = "board_draft"
BOARD_UNDO = "board_undo"
WORKOUT_DRAFT = "workout_draft"
PREVIEW_IMAGES = "preview_images"
_FLASH = "flash"
# A new revision gives the section's selectors new widget keys, so they forget stale choices.
_REVISIONS = {"boards": "board_selector_revision", "workouts": "workout_selector_revision"}
type Section = Literal["boards", "workouts"]


def board_draft() -> BoardDraft | None:
    """The board draft open in this session, if any."""
    draft: BoardDraft | None = st.session_state.get(BOARD_DRAFT)
    return draft


def workout_draft() -> WorkoutDraft | None:
    """The workout draft open in this session, if any."""
    draft: WorkoutDraft | None = st.session_state.get(WORKOUT_DRAFT)
    return draft


def revision(section: Section) -> int:
    """The section's selector revision, used as part of widget keys."""
    value: int = st.session_state.get(_REVISIONS[section], 0)
    return value


def finish(message: str, section: Section, *clear: str) -> NoReturn:
    """Show message after the rerun, drop the given keys and reset the section's selectors."""
    st.session_state[_FLASH] = message
    for key in clear:
        st.session_state.pop(key, None)
    st.session_state[_REVISIONS[section]] = revision(section) + 1
    st.rerun()


def take_flash() -> str | None:
    """Return the last write's message once; later reruns get None."""
    message: str | None = st.session_state.pop(_FLASH, None)
    return message
