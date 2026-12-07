"""A dependency-free Streamlit component for normalized hold rectangles."""

import base64
from pathlib import Path
from typing import Any, Literal

import streamlit as st

from panel.drafts import Json

_HTML = (
    '<div class="stage"><img/><svg aria-label="Obszary chwytów"></svg></div><p class="status"></p>'
)
_CSS = """
.stage {position:relative;width:100%;line-height:0;
border-radius:12px;overflow:hidden;background:#fff;}
img {width:100%;height:auto;display:block;}
svg {position:absolute;inset:0;width:100%;height:100%;touch-action:none;}
.region {fill:rgba(40,100,77,.18);stroke:#28644d;stroke-width:2px;cursor:pointer;}
.region:hover,.region:focus {fill:rgba(216,135,49,.35);outline:none;stroke:#9f5d16;}
.selected {fill:rgba(216,135,49,.3);stroke:#b46011;stroke-width:3px;}
.left {fill:rgba(35,111,190,.25);stroke:#236fbe;}
.right {fill:rgba(210,119,20,.25);stroke:#d27714;}
.both {fill:rgba(131,68,167,.25);stroke:#8344a7;}
.handle {fill:#b46011;cursor:nwse-resize;}
.status {font-size:.85rem;line-height:1.5;color:var(--st-secondary-color,#606862);margin:8px 0;}
"""
_component = st.components.v2.component(
    "chwytak.holds",
    html=_HTML,
    css=_CSS,
    js=(Path(__file__).with_name("holds.js")).read_text(encoding="utf-8"),
)


def holds_canvas(
    image: bytes,
    holds: list[Json],
    *,
    key: str,
    selected: str | None = None,
    mode: Literal["draw", "edit", "pick"] = "pick",
    title: str = "Tablica",
    highlights: dict[str, str] | None = None,
) -> Json | None:
    """Return one completed gesture, with geometry relative to the complete image."""
    mime = "image/png" if image.startswith(b"\x89PNG") else "image/jpeg"
    result = _component(
        key=key,
        data={
            "image": f"data:{mime};base64,{base64.b64encode(image).decode()}",
            "holds": holds,
            "highlights": highlights or {},
            "selected": selected,
            "mode": mode,
            "title": title,
        },
        on_event_change=lambda: None,
    )
    event: Any = result.event
    return event if isinstance(event, dict) else None
