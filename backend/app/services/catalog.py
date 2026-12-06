"""Authenticated catalog reads and atomic administrator publications."""

import logging
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from datetime import datetime
from typing import BinaryIO, Protocol
from uuid import UUID

from app.domain.media import MediaAsset, MediaKind, MediaLink
from app.domain.training import Board, BoardDefinition
from app.services.errors import NotFound
from app.services.media import MediaService

logger = logging.getLogger(__name__)


class CatalogRepository(Protocol):
    """Persist immutable publications in the media service's transaction."""

    async def list_boards(self, limit: int, offset: int) -> list[Board]:
        """Latest version of each board."""

    async def board(self, board_id: str, version: int | None = None) -> Board | None:
        """An exact version, or the latest when version is None; None if absent."""

    async def lock_board(self, board_id: str) -> None:
        """Serialize publications of one slug until the transaction ends."""

    def add_board(self, board: Board) -> None:
        """Stage a board version without I/O; the media service commits it."""

    async def images(self, ids: Sequence[UUID]) -> dict[UUID, MediaAsset]:
        """Media metadata for many IDs in one query."""

    async def delete_board(self, board_id: str) -> list[str]:
        """Delete every version, its holds and image rows in the current transaction.

        Returns the image object keys, empty for an unknown board. Raises ResourceInUse when
        any workout version references the board.
        """

    async def commit(self) -> None:
        """Commit the current transaction; raise MediaWriteRejected if the database rejects it."""

    async def rollback(self) -> None:
        """End the current transaction, releasing its connection."""


@dataclass(frozen=True, slots=True)
class PublishedBoard:
    """A board version with a temporary image link issued after authorization."""

    board: Board
    image: MediaLink


@dataclass(slots=True)
class CatalogService:
    """Publish the image, metadata and holds with one commit."""

    repository: CatalogRepository
    media: MediaService
    clock: Callable[[], datetime]

    async def boards(self, limit: int, offset: int) -> list[PublishedBoard]:
        """Latest board versions with fresh signed image URLs."""
        return await self._published(await self.repository.list_boards(limit, offset))

    async def board(self, board_id: str, version: int | None = None) -> PublishedBoard:
        """One board version with a fresh signed image URL; NotFound if absent."""
        board = await self.repository.board(board_id, version)
        if board is None:
            raise NotFound
        return (await self._published([board]))[0]

    async def publish(
        self, board_id: str, definition: BoardDefinition, source: BinaryIO
    ) -> PublishedBoard:
        """Upload the image, then commit it with the definition as the board's next version."""
        created_at = self.clock()
        published: list[Board] = []  # filled by attach inside the metadata transaction
        await self.repository.rollback()

        async def attach(asset: MediaAsset) -> None:
            await self.repository.lock_board(board_id)
            previous = await self.repository.board(board_id)
            board = Board(
                id=board_id,
                version=1 if previous is None else previous.version + 1,
                definition=definition,
                image_id=asset.id,
                created_at=created_at,
            )
            self.repository.add_board(board)
            published.append(board)

        asset = await self.media.save(MediaKind.IMAGE, source, attach)
        board = published[0]
        logger.info("Board published board_id=%s version=%s", board_id, board.version)
        return PublishedBoard(board, await self.media.read_link(asset))

    async def delete(self, board_id: str) -> None:
        """Delete every version with one commit, then remove the images from storage.

        Raises NotFound for an unknown board and ResourceInUse while any workout uses it.
        """
        await self.repository.lock_board(board_id)
        keys = await self.repository.delete_board(board_id)
        if not keys:
            raise NotFound
        await self.repository.commit()
        logger.info("Board deleted board_id=%s versions=%s", board_id, len(keys))
        await self.media.remove(keys)

    async def _published(self, boards: list[Board]) -> list[PublishedBoard]:
        images = await self.repository.images([board.image_id for board in boards])
        return [
            PublishedBoard(board, await self.media.read_link(images[board.image_id]))
            for board in boards
        ]
