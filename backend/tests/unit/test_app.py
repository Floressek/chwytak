from collections.abc import Callable

from fastapi.testclient import TestClient
from pydantic import BaseModel, Field

from app.api.v1 import API_V1_PREFIX
from tests.unit.conftest import FakeSession

ClientFactory = Callable[[FakeSession], TestClient]


def test_openapi_docs_are_served(client_with_session: ClientFactory) -> None:
    client = client_with_session(FakeSession())

    assert client.get("/docs").status_code == 200
    schema = client.get("/openapi.json").json()
    assert "/health" in schema["paths"]


def test_feature_routes_use_the_api_v1_prefix(client_with_session: ClientFactory) -> None:
    client = client_with_session(FakeSession())

    assert API_V1_PREFIX == "/api/v1"
    assert f"{API_V1_PREFIX}/auth/google" in client.get("/openapi.json").json()["paths"]
    assert client.get(f"{API_V1_PREFIX}/anything").status_code == 404


def test_validation_errors_outside_auth_routes_do_not_echo_request_values(
    client_with_session: ClientFactory,
) -> None:
    client = client_with_session(FakeSession())

    class Payload(BaseModel):
        value: str = Field(max_length=3)

    @client.app.post("/validation-test")
    async def validate(payload: Payload) -> dict[str, str]:
        return {"value": payload.value}

    response = client.post("/validation-test", json={"value": "sensitive-request-value"})
    assert response.status_code == 422
    assert "sensitive-request-value" not in response.text
    error = response.json()["detail"][0]
    assert set(error) == {"loc", "msg", "type"}
    assert error["loc"] == ["body", "value"]
