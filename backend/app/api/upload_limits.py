"""Bound multipart request bodies before the parser can spool an unbounded upload."""

from starlette.formparsers import MultiPartException
from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from app.core.config import Settings


class UploadLimitMiddleware:
    """Count actual bytes, including chunked requests; retain the exact per-file service limit."""

    def __init__(self, app: ASGIApp, settings: Settings) -> None:
        self.app = app
        self.settings = settings

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        path = scope.get("path", "")
        if scope["type"] != "http" or scope["method"] != "POST":
            await self.app(scope, receive, send)
            return
        if path.startswith("/api/v1/admin/hangboards/") and path.endswith("/versions"):
            file_limit = self.settings.image_upload_max_bytes
        elif (
            (path.startswith("/api/v1/executions/") and path.endswith("/recording"))
            or path == "/api/v1/admin/workouts"
            or (path.startswith("/api/v1/admin/workouts/") and path.endswith("/versions"))
        ):
            file_limit = self.settings.recording_upload_max_bytes
        else:
            await self.app(scope, receive, send)
            return
        # Allow the bounded JSON definition and multipart envelope in addition to the file.
        request_limit = file_limit + 128 * 1024
        consumed = 0
        replaced = False

        async def limited_receive() -> Message:
            """Pass body chunks through while counting them; abort parsing over the limit."""
            nonlocal consumed
            message = await receive()
            consumed += len(message.get("body", b""))
            if consumed > request_limit:
                # Abort parsing: Starlette closes its temporary files and the app answers 400,
                # which limited_send replaces with 413.
                raise MultiPartException("Upload exceeds request limit")
            return message

        async def limited_send(message: Message) -> None:
            """Forward responses within the limit; otherwise send one 413 instead."""
            nonlocal replaced
            if consumed <= request_limit:
                await send(message)
            elif not replaced:
                replaced = True
                rejection = JSONResponse(
                    {"detail": "Request exceeds the upload limit"}, status_code=413
                )
                await rejection(scope, receive, send)

        await self.app(scope, limited_receive, limited_send)
