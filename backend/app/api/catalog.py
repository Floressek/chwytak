"""Authenticated board reads and multipart administrator publications."""

from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, Depends, Form, Query, Response, UploadFile
from fastapi.exceptions import RequestValidationError
from pydantic import BaseModel, ValidationError

from app.api.deps import Limit, Offset, get_catalog_service, require_admin, require_mobile
from app.domain.training import BoardDefinition, Hold, Slug
from app.services.catalog import CatalogService, PublishedBoard

router = APIRouter(prefix="/hangboards", tags=["catalog"], dependencies=[Depends(require_mobile)])
admin_router = APIRouter(
    prefix="/hangboards", tags=["admin catalog"], dependencies=[Depends(require_admin)]
)
Service = Annotated[CatalogService, Depends(get_catalog_service)]


class BoardResponse(BaseModel):
    """Image URLs expire; geometry always refers to this exact published version."""

    id: str
    version: int
    name: str
    holds: tuple[Hold, ...]
    image_url: str
    image_url_expires_at: datetime
    created_at: datetime


def _response(published: PublishedBoard) -> BoardResponse:
    board = published.board
    return BoardResponse(
        id=board.id,
        version=board.version,
        name=board.definition.name,
        holds=board.definition.holds,
        image_url=published.image.url,
        image_url_expires_at=published.image.expires_at,
        created_at=board.created_at,
    )


@router.get("")
@admin_router.get("")
async def boards(
    service: Service, response: Response, limit: Limit = 50, offset: Offset = 0
) -> list[BoardResponse]:
    """List the latest version of each board with a short-lived image URL."""
    response.headers["Cache-Control"] = "no-store"
    return [_response(item) for item in await service.boards(limit, offset)]


@router.get("/{board_id}")
@admin_router.get("/{board_id}")
async def board(
    board_id: Slug,
    service: Service,
    response: Response,
    version: Annotated[int | None, Query(gt=0, le=2_147_483_647)] = None,
) -> BoardResponse:
    """Return one board version, the latest by default, with a short-lived image URL."""
    response.headers["Cache-Control"] = "no-store"
    return _response(await service.board(board_id, version))


@admin_router.post("/{board_id}/versions", status_code=201)
async def publish(
    board_id: Slug,
    image: UploadFile,
    service: Service,
    response: Response,
    definition: Annotated[str, Form(max_length=100_000)],
) -> BoardResponse:
    """Publish a JPEG/PNG and its JSON definition together as the board's next version."""
    try:
        parsed = BoardDefinition.model_validate_json(definition)
    except ValidationError as exc:
        raise RequestValidationError(exc.errors()) from None
    response.headers["Cache-Control"] = "no-store"
    return _response(await service.publish(board_id, parsed, image.file))
