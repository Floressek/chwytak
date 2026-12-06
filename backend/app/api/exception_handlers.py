"""Application-wide HTTP errors and validation responses that omit input values."""

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from app.services.auth import AdminRequired, AuthUnavailable, InvalidCredentials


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
        return JSONResponse(
            {
                "detail": [
                    {key: error[key] for key in ("loc", "msg", "type")} for error in exc.errors()
                ]
            },
            status_code=422,
        )
