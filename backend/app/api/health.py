"""Readiness probe for the Railway healthcheck and the post-deploy smoke test."""

import asyncio
import logging
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, Response, status
from pydantic import BaseModel
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_session

logger = logging.getLogger(__name__)

router = APIRouter(tags=["health"])

DB_CHECK_TIMEOUT_S = 3.0


class HealthStatus(BaseModel):
    """Health response body; the HTTP status code carries the verdict."""

    status: Literal["ok", "unavailable"]


@router.get(
    "/health",
    response_model=HealthStatus,
    responses={status.HTTP_503_SERVICE_UNAVAILABLE: {"model": HealthStatus}},
)
async def health(
    response: Response,
    session: Annotated[AsyncSession, Depends(get_session)],
) -> HealthStatus:
    """200 only after a successful ``SELECT 1``, otherwise 503."""
    try:
        # Timeout so a hanging database fails the probe fast instead of blocking it.
        async with asyncio.timeout(DB_CHECK_TIMEOUT_S):
            await session.execute(text("SELECT 1"))
    # Any failure (driver, network, timeout) must surface as 503, never as 500.
    except Exception as exc:
        # Log the type only: driver messages can contain connection details.
        logger.warning("Database health check failed: %s", type(exc).__name__)
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
        return HealthStatus(status="unavailable")
    return HealthStatus(status="ok")
