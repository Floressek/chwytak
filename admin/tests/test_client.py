import json
from unittest.mock import Mock
from urllib.parse import parse_qs

import httpx
import pytest

from panel.client import AdminApi, ApiError, image_bytes


def test_admin_requests_use_panel_routes_and_never_put_credentials_in_payload():
    seen = []

    def respond(request):
        seen.append(request)
        return httpx.Response(200, json={} if request.url.path.endswith("/me") else [])

    api = AdminApi("https://api.example/", "fixture-token", httpx.MockTransport(respond))
    assert api.me() == {}
    assert api.boards() == []
    assert api.workouts() == []
    api.board("board", 2)
    api.versions("workout")
    api.restore("workout", 1)
    api.publish("board", {"name": "Board", "holds": []}, b"image")
    api.save_workout({"name": "Workout"})
    api.save_workout({"name": "Edited"}, "workout")
    api.close()
    assert all(request.headers["authorization"] == "Bearer fixture-token" for request in seen)
    assert all(request.url.path.startswith("/api/v1/admin/") for request in seen)
    assert seen[3].url.params["version"] == "2"
    assert b"fixture-token" not in seen[6].content
    assert b'"name": "Board"' in seen[6].content
    assert json.loads(parse_qs(seen[7].content.decode())["definition"][0]) == {"name": "Workout"}
    assert str(seen[8].url).endswith("/workouts/workout/versions")


def test_catalog_pagination_reads_all_rows():
    offsets = []

    def respond(request):
        offset = int(request.url.params["offset"])
        offsets.append(offset)
        return httpx.Response(
            200, json=[{"id": str(index)} for index in range(offset, min(offset + 100, 103))]
        )

    api = AdminApi("https://api.example", "fixture-token", httpx.MockTransport(respond))
    assert len(api.boards()) == 103
    assert offsets == [0, 100]
    api.close()


@pytest.mark.parametrize("status", [301, 401, 403, 404, 409, 413, 415, 422, 500, 503])
def test_api_errors_never_expose_provider_or_database_diagnostics(status, caplog):
    api = AdminApi(
        "https://api.example",
        "fixture-token",
        httpx.MockTransport(
            lambda request: httpx.Response(
                status, json={"detail": "sensitive-provider-diagnostics"}
            )
        ),
    )
    with pytest.raises(ApiError) as error:
        api.me()
    assert error.value.status == status
    assert "sensitive" not in str(error.value)
    assert "fixture-token" not in caplog.text
    api.close()


@pytest.mark.parametrize(
    ("detail", "expected"),
    [
        ("A hold does not belong to the selected hangboard version", "nie należy do wybranej"),
        ("Hangboard version not found", "wersja tablicy nie istnieje"),
        ("Invalid definition", "Sprawdź wymagane pola"),
        ([{"loc": ["body", "name"], "msg": "sensitive", "type": "missing"}], "Sprawdź wymagane"),
    ],
)
def test_known_definition_errors_are_translated_and_others_stay_generic(detail, expected):
    api = AdminApi(
        "https://api.example",
        "fixture-token",
        httpx.MockTransport(lambda request: httpx.Response(422, json={"detail": detail})),
    )
    with pytest.raises(ApiError, match=expected) as error:
        api.save_workout({})
    assert error.value.status == 422
    assert "sensitive" not in str(error.value)
    api.close()


def test_non_json_validation_error_stays_generic():
    api = AdminApi(
        "https://api.example",
        "fixture-token",
        httpx.MockTransport(lambda request: httpx.Response(422, text="sensitive")),
    )
    with pytest.raises(ApiError, match="Sprawdź wymagane pola"):
        api.save_workout({})
    api.close()


@pytest.mark.parametrize("write", [False, True])
def test_lost_write_response_asks_to_refresh_before_retry(write):
    def fail(request):
        raise httpx.ReadTimeout("sensitive-diagnostics", request=request)

    api = AdminApi("https://api.example", "fixture-token", httpx.MockTransport(fail))
    with pytest.raises(ApiError) as error:
        api.save_workout({}) if write else api.me()
    assert ("potwierdzić zapisu" in str(error.value)) is write
    assert "sensitive" not in str(error.value)
    api.close()


def test_invalid_json_is_reported_as_a_safe_api_error():
    api = AdminApi(
        "https://api.example",
        "fixture-token",
        httpx.MockTransport(lambda request: httpx.Response(200, text="invalid")),
    )
    with pytest.raises(ApiError):
        api.me()
    api.close()


def test_media_download_never_sends_panel_credentials_and_bounds_real_size():
    seen = []

    def respond(request):
        seen.append(request)
        return httpx.Response(200, content=b"image")

    transport = httpx.MockTransport(respond)
    assert image_bytes("https://media.example/signed", 5, transport) == b"image"
    assert "authorization" not in seen[0].headers
    with pytest.raises(ApiError, match="limit"):
        image_bytes("https://media.example/signed", 4, transport)


@pytest.mark.parametrize(
    "url", ["file:///etc/passwd", "https://user:password@media.example/picture", "invalid"]
)
def test_media_download_rejects_non_http_or_credential_urls(url):
    with pytest.raises(ApiError, match="adres"):
        image_bytes(url, 100)


def test_expired_image_links_and_network_failures_are_safe():
    with pytest.raises(ApiError, match="wygasł"):
        image_bytes(
            "https://media.example/signed",
            100,
            httpx.MockTransport(lambda request: httpx.Response(403)),
        )
    with pytest.raises(ApiError, match="pobrać"):
        image_bytes(
            "https://media.example/signed",
            100,
            httpx.MockTransport(Mock(side_effect=httpx.ConnectError("sensitive"))),
        )


def test_deletes_and_video_links_use_admin_routes():
    seen = []

    def respond(request):
        seen.append(request)
        if request.method == "DELETE":
            return httpx.Response(204)
        return httpx.Response(200, json={"url": "https://media.example/video"})

    api = AdminApi("https://api.example", "fixture-token", httpx.MockTransport(respond))
    assert api.delete_board("board") is None
    assert api.delete_workout("workout") is None
    assert api.video("workout", 2)["url"] == "https://media.example/video"
    api.video("workout")
    api.close()
    assert [(r.method, r.url.path) for r in seen] == [
        ("DELETE", "/api/v1/admin/hangboards/board"),
        ("DELETE", "/api/v1/admin/workouts/workout"),
        ("GET", "/api/v1/admin/workouts/workout/video"),
        ("GET", "/api/v1/admin/workouts/workout/video"),
    ]
    assert seen[2].url.params["version"] == "2"
    assert "version" not in seen[3].url.params


def test_resource_in_use_conflict_explains_why_deletion_failed():
    api = AdminApi(
        "https://api.example",
        "fixture-token",
        httpx.MockTransport(
            lambda request: httpx.Response(409, json={"detail": "Resource is still in use"})
        ),
    )
    with pytest.raises(ApiError, match="Nie można usunąć") as error:
        api.delete_board("board")
    assert error.value.status == 409
    api.close()


def test_workout_video_and_removal_flag_are_multipart_fields():
    seen = []

    def respond(request):
        seen.append(request)
        return httpx.Response(201, json={})

    api = AdminApi("https://api.example", "fixture-token", httpx.MockTransport(respond))
    api.save_workout({"name": "Workout"}, "workout", b"video-bytes")
    api.save_workout({"name": "Workout"}, "workout", remove_video=True)
    api.close()
    assert seen[0].headers["content-type"].startswith("multipart/form-data")
    assert b"video-bytes" in seen[0].content
    assert b"remove_video" not in seen[0].content
    assert parse_qs(seen[1].content.decode())["remove_video"] == ["true"]
