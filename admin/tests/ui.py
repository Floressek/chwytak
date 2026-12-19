"""Shared AppTest data and helpers; fixtures live in conftest.py."""

from pathlib import Path
from unittest.mock import Mock

from panel.drafts.workouts import new_set

MP4 = b"\x00\x00\x00\x18ftypisom\x00\x00\x00\x00isommp42"

ROOT = Path(__file__).resolve().parents[1]
PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDRtest"
HOLD = {
    "id": "left",
    "name": "Pocket",
    "type": "POCKET",
    "depth_mm": None,
    "position": {"x": 0.1, "y": 0.2, "width": 0.2, "height": 0.1},
}
BOARD = {
    "id": "board",
    "name": "Board",
    "version": 2,
    "holds": [HOLD],
    "image_url": "https://media.example/signed",
    "image_url_expires_at": "2026-12-06T12:00:00Z",
}
SET = new_set() | {"grips": [{"hand": "LEFT", "hold_id": "left", "fingers": ["RING"]}]}
WORKOUT = {
    "id": "workout",
    "name": "Workout",
    "version": 2,
    "active_version": 2,
    "owner_id": None,
    "created_at": "2026-12-06T12:00:00Z",
    "description": "",
    "level": None,
    "warmup_seconds": 0,
    "hangboard_id": "board",
    "hangboard_version": 1,
    "sets": [SET],
    "has_video": False,
}


def button(at, label):
    return next(value for value in at.button if value.label == label)


def widget(values, label):
    return next(value for value in values if value.label == label)


def video_uploader(monkeypatch, content):
    """AppTest cannot drive st.file_uploader, so the video field returns a fixed upload."""
    import streamlit

    original = streamlit.file_uploader

    def uploader(label, *args, key=None, **kwargs):
        if key is not None and key.startswith("video_"):
            return Mock(getvalue=Mock(return_value=content))
        return original(label, *args, key=key, **kwargs)

    monkeypatch.setattr(streamlit, "file_uploader", uploader)
