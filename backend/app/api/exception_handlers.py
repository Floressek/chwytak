"""Application-wide HTTP errors and validation responses that omit input values."""

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from app.services.errors import (
    AdminRequired,
    AuthUnavailable,
    Conflict,
    InvalidCredentials,
    InvalidDefinition,
    MediaWriteRejected,
    NotFound,
    ResourceInUse,
    StorageUnavailable,
    UnsupportedMedia,
    UploadTooLarge,
)


def install_error_handlers(app: FastAPI) -> None:
    """Register shared HTTP errors while excluding credentials from validation details."""

    @app.exception_handler(InvalidCredentials)
    async def invalid_credentials(_: Request, __: InvalidCredentials) -> JSONResponse:
        return JSONResponse(
            {"detail": "Invalid or expired credentials"},
            status_code=401,
            headers={"WWW-Authenticate": "Bearer"},
        )

    @app.exception_handler(AdminRequired)
    async def admin_required(_: Request, __: AdminRequired) -> JSONResponse:
        return JSONResponse({"detail": "Administrator role required"}, status_code=403)

    @app.exception_handler(AuthUnavailable)
    async def auth_unavailable(_: Request, __: AuthUnavailable) -> JSONResponse:
        return JSONResponse({"detail": "Authentication unavailable"}, status_code=503)

    @app.exception_handler(RequestValidationError)
    async def invalid_request(_: Request, exc: RequestValidationError) -> JSONResponse:
        """Return locations and messages only; input values may hold credentials."""
        return JSONResponse(
            {
                "detail": [
                    {key: error[key] for key in ("loc", "msg", "type")} for error in exc.errors()
                ]
            },
            status_code=422,
        )

    @app.exception_handler(NotFound)
    async def not_found(_: Request, __: NotFound) -> JSONResponse:
        return JSONResponse({"detail": "Resource not found"}, status_code=404)

    @app.exception_handler(Conflict)
    @app.exception_handler(MediaWriteRejected)
    async def conflict(_: Request, __: Exception) -> JSONResponse:
        """Covers concurrent writes and constraints rejected by the database."""
        return JSONResponse(
            {"detail": "Write conflicts with the current resource state"}, status_code=409
        )

    @app.exception_handler(ResourceInUse)
    async def resource_in_use(_: Request, __: ResourceInUse) -> JSONResponse:
        return JSONResponse({"detail": "Resource is still in use"}, status_code=409)

    @app.exception_handler(InvalidDefinition)
    async def invalid_definition(_: Request, exc: InvalidDefinition) -> JSONResponse:
        return JSONResponse({"detail": exc.detail}, status_code=422)

    @app.exception_handler(StorageUnavailable)
    async def storage_unavailable(_: Request, __: StorageUnavailable) -> JSONResponse:
        return JSONResponse({"detail": "Media storage unavailable"}, status_code=503)

    @app.exception_handler(UnsupportedMedia)
    async def unsupported_media(_: Request, __: UnsupportedMedia) -> JSONResponse:
        return JSONResponse({"detail": "Unsupported file format"}, status_code=415)

    @app.exception_handler(UploadTooLarge)
    async def upload_too_large(_: Request, __: UploadTooLarge) -> JSONResponse:
        return JSONResponse({"detail": "File exceeds the upload limit"}, status_code=413)
