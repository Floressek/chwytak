from collections.abc import Callable

from fastapi.testclient import TestClient

from app.api.v1 import API_V1_PREFIX
from tests.unit.conftest import FakeSession

ClientFactory = Callable[[FakeSession], TestClient]


def test_openapi_docs_are_served(client_with_session: ClientFactory) -> None:
    client = client_with_session(FakeSession())

    assert client.get("/docs").status_code == 200
    schema = client.get("/openapi.json").json()
    assert "/health" in schema["paths"]


def test_api_v1_prefix_is_mounted_without_routes_yet(client_with_session: ClientFactory) -> None:
    client = client_with_session(FakeSession())

    assert API_V1_PREFIX == "/api/v1"
    assert client.get(f"{API_V1_PREFIX}/anything").status_code == 404
