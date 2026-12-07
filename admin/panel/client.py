"""Bounded HTTP calls to admin routes; credentials never follow media requests."""

import json
import logging
from typing import Any
from urllib.parse import urlsplit

import httpx

from panel.drafts import Json

logger = logging.getLogger(__name__)

# Fixed backend details with a more specific message; any other detail is never shown.
_DETAIL_MESSAGES = {
    (422, "Hangboard version not found"): (
        "Wybrana wersja tablicy nie istnieje. Odśwież listę tablic."
    ),
    (422, "A hold does not belong to the selected hangboard version"): (
        "Chwyt nie należy do wybranej wersji tablicy. Wybierz chwyty ponownie."
    ),
    (409, "Resource is still in use"): (
        "Nie można usunąć: nadal używają tego treningi lub historia wykonań użytkowników."
    ),
}


def _detail(response: httpx.Response) -> str | None:
    try:
        body = response.json()
    except ValueError:
        return None
    detail = body.get("detail") if isinstance(body, dict) else None
    return detail if isinstance(detail, str) else None


class ApiError(Exception):
    """A safe UI message with an optional HTTP status; never includes server diagnostics."""

    def __init__(self, message: str, status: int | None = None) -> None:
        super().__init__(message)
        self.status = status


class AdminApi:
    """One short-lived client per rerun; backend authorization is checked on every call."""

    def __init__(
        self, base_url: str, token: str, transport: httpx.BaseTransport | None = None
    ) -> None:
        self.http = httpx.Client(
            base_url=base_url.rstrip("/") + "/api/v1/admin/",
            headers={"Authorization": f"Bearer {token}"},
            timeout=httpx.Timeout(30, connect=5),
            follow_redirects=False,
            transport=transport,
        )

    def close(self) -> None:
        """Release sockets when a rerun finishes, including after an API error."""
        self.http.close()

    def _request(self, method: str, path: str, **kwargs: Any) -> Any:
        try:
            response = self.http.request(method, path, **kwargs)
        except httpx.HTTPError as exc:
            logger.warning("Admin API unavailable error_type=%s", type(exc).__name__)
            message = "Brak połączenia z API. Spróbuj odświeżyć widok."
            if method != "GET":
                message = "Nie udało się potwierdzić zapisu. Odśwież listę przed ponowieniem."
            raise ApiError(message) from None
        if response.is_error or response.is_redirect:
            logger.info("Admin API rejected request status=%s", response.status_code)
            messages = {
                401: "Sesja wygasła. Zaloguj się ponownie.",
                403: "To konto nie ma uprawnień administratora.",
                404: "Nie znaleziono publikacji lub wersji. Odśwież listę.",
                409: "Zapis koliduje z aktualnym stanem. Odśwież listę przed ponowieniem.",
                413: "Plik jest za duży.",
                415: "Dozwolone są zdjęcia PNG i JPEG.",
                422: "Sprawdź wymagane pola, pozycje chwytów i wybraną wersję tablicy.",
                503: "Usługa jest chwilowo niedostępna. Spróbuj ponownie później.",
            }
            message = messages.get(
                response.status_code, "API nie potwierdziło operacji. Odśwież widok."
            )
            if response.status_code in {409, 422}:
                key = (response.status_code, _detail(response) or "")
                message = _DETAIL_MESSAGES.get(key, message)
            raise ApiError(message, response.status_code)
        if response.status_code == 204:
            return None
        try:
            return response.json()
        except ValueError:
            raise ApiError("API zwróciło nieprawidłową odpowiedź.") from None

    def me(self) -> Json:
        """Verify the current Google token against the configured email allowlist."""
        value: Json = self._request("GET", "me")
        return value

    def _all(self, path: str) -> list[Json]:
        rows: list[Json] = []
        while True:
            page: list[Json] = self._request(
                "GET", path, params={"limit": 100, "offset": len(rows)}
            )
            rows.extend(page)
            if len(page) < 100:
                return rows

    def boards(self) -> list[Json]:
        """Read every latest board publication, following the API pagination."""
        return self._all("hangboards")

    def board(self, board_id: str, version: int | None = None) -> Json:
        """Read an exact publication, or the latest one."""
        value: Json = self._request(
            "GET", f"hangboards/{board_id}", params={} if version is None else {"version": version}
        )
        return value

    def publish(self, board_id: str, definition: Json, image: bytes) -> Json:
        """Send the complete definition and image once; never retry a write automatically."""
        value: Json = self._request(
            "POST",
            f"hangboards/{board_id}/versions",
            data={"definition": json.dumps(definition, ensure_ascii=False)},
            files={"image": ("board", image, "application/octet-stream")},
            timeout=180,
        )
        return value

    def workouts(self) -> list[Json]:
        """List shared definitions only; private workout routes are never used by the panel."""
        return self._all("workouts")

    def versions(self, workout_id: str) -> list[Json]:
        """List immutable versions oldest first."""
        value: list[Json] = self._request("GET", f"workouts/{workout_id}/versions")
        return value

    def delete_board(self, board_id: str) -> None:
        """Delete every version of a board; the API refuses while any workout uses it."""
        self._request("DELETE", f"hangboards/{board_id}")

    def save_workout(
        self,
        definition: Json,
        workout_id: str | None = None,
        video: bytes | None = None,
        *,
        remove_video: bool = False,
    ) -> Json:
        """Create a shared identity or append a new active version, optionally with an MP4.

        Without a video, a new version keeps the active version's video unless remove_video.
        """
        path = "workouts" if workout_id is None else f"workouts/{workout_id}/versions"
        data = {"definition": json.dumps(definition, ensure_ascii=False)}
        if remove_video:
            data["remove_video"] = "true"
        files = None if video is None else {"video": ("video", video, "application/octet-stream")}
        value: Json = self._request("POST", path, data=data, files=files, timeout=300)
        return value

    def delete_workout(self, workout_id: str) -> None:
        """Delete a shared workout; the API refuses once anyone has performed it."""
        self._request("DELETE", f"workouts/{workout_id}")

    def video(self, workout_id: str, version: int | None = None) -> Json:
        """Read a short-lived URL for a version's video, the active one by default."""
        params = {} if version is None else {"version": version}
        value: Json = self._request("GET", f"workouts/{workout_id}/video", params=params)
        return value

    def restore(self, workout_id: str, version: int) -> Json:
        """Select an existing version without overwriting history."""
        value: Json = self._request("PUT", f"workouts/{workout_id}/active-version/{version}")
        return value


def image_bytes(url: str, limit: int, transport: httpx.BaseTransport | None = None) -> bytes:
    """Download only an API-issued media URL, without the Google Authorization header."""
    parsed = urlsplit(url)
    if (
        parsed.scheme not in {"http", "https"}
        or not parsed.hostname
        or parsed.username
        or parsed.password
    ):
        raise ApiError("Nieprawidłowy adres zdjęcia.")
    try:
        with (
            httpx.Client(timeout=30, follow_redirects=False, transport=transport) as client,
            client.stream("GET", url) as response,
        ):
            if response.status_code != 200:
                raise ApiError("Link zdjęcia wygasł lub zdjęcie jest niedostępne. Odśwież widok.")
            data = bytearray()
            for chunk in response.iter_bytes():
                data.extend(chunk)
                if len(data) > limit:
                    raise ApiError("Zdjęcie przekracza limit rozmiaru.")
            return bytes(data)
    except httpx.HTTPError as exc:
        logger.warning("Board image unavailable error_type=%s", type(exc).__name__)
        raise ApiError("Nie udało się pobrać zdjęcia. Odśwież widok.") from None
