from types import SimpleNamespace
from unittest.mock import Mock

from panel.components import holds


def test_canvas_bridge_passes_data_as_json_and_returns_completed_events(monkeypatch):
    render = Mock(return_value=SimpleNamespace(event={"type": "select", "id": "hold"}))
    monkeypatch.setattr(holds, "_component", render)
    event = holds.holds_canvas(b"\x89PNGimage", [], key="canvas", highlights={"hold": "LEFT"})
    assert event == {"type": "select", "id": "hold"}
    assert render.call_args.kwargs["data"]["image"].startswith("data:image/png;base64,")
    render.return_value = SimpleNamespace(event=None)
    assert holds.holds_canvas(b"\xff\xd8image", [], key="other") is None
