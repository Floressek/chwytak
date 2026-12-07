"""Session-local drafts: pure validation without HTTP, storage or Streamlit calls."""

from typing import Any

type Json = dict[str, Any]


class DraftError(ValueError):
    """Invalid draft input; the Polish message is written for the administrator and shown as is."""
