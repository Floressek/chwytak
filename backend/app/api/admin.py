"""Web panel routes; a mobile access token never grants access here."""

from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends
from pydantic import BaseModel

from app.api import catalog, workouts
from app.api.deps import require_admin
from app.domain.auth import Role, User

router = APIRouter(prefix="/admin", tags=["admin"], dependencies=[Depends(require_admin)])

router.include_router(catalog.admin_router)
router.include_router(workouts.admin_router)


class AdminResponse(BaseModel):
    """Report the API's authorization decision to the panel."""

    id: UUID
    role: Role


@router.get("/me")
async def me(user: Annotated[User, Depends(require_admin)]) -> AdminResponse:
    """Confirm the current user still has panel access."""
    return AdminResponse(id=user.id, role=user.role)
