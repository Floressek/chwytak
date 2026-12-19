import hashlib
import json

import pytest
from pydantic import ValidationError

from panel.config import Settings
from panel.drafts import DraftError
from panel.drafts.boards import (
    BoardDraft,
    Position,
    checked_image,
    imported_draft,
    sample_draft,
    samples,
)
from panel.drafts.workouts import WorkoutDraft, checked_video, new_set, workout_draft
from panel.launch import auth_toml

PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDRtest"
HOLD = {
    "id": "left",
    "name": "Pocket",
    "type": "POCKET",
    "depth_mm": None,
    "position": {"x": 0.1, "y": 0.2, "width": 0.2, "height": 0.1},
}


@pytest.mark.parametrize(
    "position",
    [
        {"x": 0.9, "y": 0, "width": 0.2, "height": 0.1},
        {"x": 0, "y": 0.9, "width": 0.1, "height": 0.2},
    ],
)
def test_geometry_never_extends_beyond_the_photo(position):
    with pytest.raises(ValidationError):
        Position.model_validate(position)


def test_draft_regions_start_unclassified_and_export_has_no_tokens():
    draft = BoardDraft(id="board", name="Board", image=PNG)
    draft.add_region(HOLD["position"])
    assert draft.holds[0]["type"] is None
    assert draft.select("missing") is None
    assert draft.selected == draft.holds[0]["id"]
    exported = json.loads(draft.export())
    assert set(exported) == {"id", "name", "holds"}
    with pytest.raises(ValueError, match="typ"):
        draft.definition()
    draft.holds[0]["type"] = "POCKET"
    saved = draft.definition()
    saved["holds"][0]["name"] = "Changed"
    assert draft.holds[0]["name"] != "Changed"


@pytest.mark.parametrize(
    "patch",
    [
        {"id": "Wrong ID"},
        {"name": " "},
        {"holds": []},
        {"holds": [HOLD, HOLD]},
        {"holds": [HOLD | {"name": ""}]},
        {"holds": [HOLD | {"depth_mm": -1}]},
        {"holds": [HOLD | {"id": 5}]},
    ],
)
def test_invalid_drafts_are_rejected_before_publication(patch):
    draft = BoardDraft(id="board", name="Board", holds=[HOLD])
    for key, value in patch.items():
        setattr(draft, key, value)
    with pytest.raises(ValueError):
        draft.definition()


@pytest.mark.parametrize("image,limit", [(b"invalid", 100), (PNG, 1), (b"", 10)])
def test_image_signature_and_actual_size_are_checked(image, limit):
    with pytest.raises(ValueError):
        checked_image(image, limit)
    assert checked_image(PNG, len(PNG)) == PNG
    assert checked_image(b"\xff\xd8\xffimage", 100).startswith(b"\xff")


def test_imported_geometry_discards_paths_and_allows_unclassified_holds():
    draft = imported_draft(
        {
            "id": "board",
            "name": "Board",
            "image_file": "/etc/passwd",
            "holds": [HOLD | {"type": None, "hangboard_id": "unused"}],
        }
    )
    assert draft.image == b""
    assert "hangboard_id" not in draft.holds[0]
    for invalid in ([], {"holds": 1}, {"holds": [None]}):
        with pytest.raises(ValueError):
            imported_draft(invalid)


def test_samples_preserve_the_original_image_and_check_paths_and_hashes(tmp_path):
    assert samples(tmp_path) == []
    image = tmp_path / "board.png"
    image.write_bytes(PNG)
    value = {
        "id": "board",
        "name": "Board",
        "holds": [HOLD],
        "image_file": "board.png",
        "image_sha256": hashlib.sha256(PNG).hexdigest(),
    }
    (tmp_path / "catalog.draft.json").write_text(json.dumps({"hangboards": [value]}))
    assert sample_draft(tmp_path, samples(tmp_path)[0]).image == PNG
    with pytest.raises(ValueError, match="ścieżka"):
        sample_draft(tmp_path, value | {"image_file": "../other.png"})
    with pytest.raises(ValueError, match="Zdjęcie"):
        sample_draft(tmp_path, value | {"image_sha256": "incorrect"})


def test_workout_drafts_require_grips_and_do_not_mutate_published_versions():
    with pytest.raises(ValueError):
        WorkoutDraft().definition()
    draft = WorkoutDraft(name="Workout", board_id="board")
    with pytest.raises(ValueError):
        draft.definition()
    draft.sets[0]["grips"] = [{"hand": "LEFT", "hold_id": "left", "fingers": ["RING"]}]
    definition = draft.definition()
    original = definition | {"id": "workout"}
    copied = workout_draft(original)
    copied.sets[0]["grips"][0]["fingers"].append("INDEX")
    assert definition["sets"][0]["grips"][0]["fingers"] == ["RING"]
    assert new_set()["rest_between_repetitions_seconds"] == 3


def test_workout_drafts_carry_plan_details_through_a_new_version():
    published = {
        "id": "workout",
        "name": "Workout",
        "description": "Short block",
        "level": "ADVANCED",
        "warmup_seconds": 300,
        "hangboard_id": "board",
        "hangboard_version": 1,
        "sets": [
            new_set()
            | {
                "grips": [{"hand": "LEFT", "hold_id": "left", "fingers": ["RING"]}],
                "exercise": {"name": "Pockets", "description": ""},
                "technique": "HALF_CRIMP",
                "added_load_kg": 2.5,
            }
        ],
    }
    definition = workout_draft(published).definition()
    assert definition == {key: value for key, value in published.items() if key != "id"}
    unrated = WorkoutDraft(name="Workout", board_id="board")
    unrated.sets[0]["grips"] = [{"hand": "LEFT", "hold_id": "left", "fingers": ["RING"]}]
    assert unrated.definition()["level"] is None


@pytest.mark.parametrize(
    "patch", [{"level": "EXPERT"}, {"warmup_seconds": -1}, {"description": "x" * 2001}]
)
def test_invalid_plan_details_are_rejected_before_publication(patch):
    draft = WorkoutDraft(name="Workout", board_id="board")
    draft.sets[0]["grips"] = [{"hand": "LEFT", "hold_id": "left", "fingers": ["RING"]}]
    for field, value in patch.items():
        setattr(draft, field, value)
    with pytest.raises(ValueError):
        draft.definition()


def test_auth_config_uses_secrets_from_settings_only_and_exposes_only_id_token():
    import tomllib

    settings = Settings(
        _env_file=None,
        GOOGLE_ADMIN_CLIENT_ID="test-client",
        GOOGLE_ADMIN_CLIENT_SECRET="fixture-secret",  # noqa: S106 - test-only OIDC configuration
        ADMIN_COOKIE_SECRET="fixture-cookie-" * 4,
    )
    config = tomllib.loads(auth_toml(settings))["auth"]
    assert config["expose_tokens"] == ["id"]
    assert config["client_id"] == "test-client"
    assert "fixture-secret" not in repr(settings)
    assert auth_toml(Settings(_env_file=None)) == ""


@pytest.mark.parametrize(
    "patch",
    [
        {"ADMIN_API_URL": "https://user:password@api.example"},
        {"ADMIN_API_URL": "file:///etc/passwd"},
        {"ADMIN_REDIRECT_URI": "https://panel.example/callback?token=secret"},
        {"ADMIN_COOKIE_SECRET": "short"},
    ],
)
def test_bad_configuration_does_not_expose_input_values(patch):
    with pytest.raises(ValidationError) as error:
        Settings(_env_file=None, **patch)
    assert "input_value" not in str(error.value)


def test_video_draft_accepts_only_bounded_mp4_containers():
    mp4 = b"\x00\x00\x00\x18ftypisom\x00\x00\x00\x00isommp42"
    assert checked_video(mp4, len(mp4)) == mp4
    for content, limit in ((b"", 10), (mp4, len(mp4) - 1), (b"\x00" * 24, 100)):
        with pytest.raises(DraftError):
            checked_video(content, limit)
