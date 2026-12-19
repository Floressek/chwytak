"""Relational board publications and immutable hold geometry."""

from __future__ import annotations

from collections.abc import Sequence
from datetime import datetime
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    DateTime,
    Float,
    ForeignKey,
    ForeignKeyConstraint,
    String,
    delete,
    func,
    select,
)
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Mapped, mapped_column, relationship, selectinload

from app.domain.media import MediaAsset
from app.domain.training import Board, BoardDefinition, Hold, HoldType, Position
from app.infra.db import Base
from app.infra.repositories.media import MediaRow, SqlMediaRepository
from app.services.errors import ResourceInUse


class BoardRow(Base):
    """One immutable board image and hold layout."""

    __tablename__ = "hangboards"
    __table_args__ = (CheckConstraint("version > 0", name="positive_version"),)

    id: Mapped[str] = mapped_column(String(80), primary_key=True)
    version: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(160))
    image_id: Mapped[UUID] = mapped_column(
        ForeignKey("media_assets.id", deferrable=True, initially="DEFERRED")
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    holds: Mapped[list[HoldRow]] = relationship(cascade="all, delete-orphan", order_by="HoldRow.id")

    def to_board(self) -> Board:
        """Map to the domain value; holds must already be eagerly loaded."""
        return Board(
            id=self.id,
            version=self.version,
            image_id=self.image_id,
            created_at=self.created_at,
            definition=BoardDefinition(
                name=self.name, holds=tuple(hold.to_hold() for hold in self.holds)
            ),
        )


class HoldRow(Base):
    """Geometry is scoped to the exact board version, not its latest image."""

    __tablename__ = "holds"
    __table_args__ = (
        ForeignKeyConstraint(
            ["hangboard_id", "hangboard_version"], ["hangboards.id", "hangboards.version"]
        ),
        CheckConstraint("type IN ('EDGE','POCKET','JUG','SLOPER','PINCH')", name="valid_type"),
        CheckConstraint(
            "depth_mm IS NULL OR (depth_mm > 0 AND depth_mm <= 1000)", name="valid_depth"
        ),
        CheckConstraint(
            "x >= 0 AND y >= 0 AND width > 0 AND height > 0 AND x + width <= 1 AND y + height <= 1",
            name="inside_image",
        ),
    )

    hangboard_id: Mapped[str] = mapped_column(String(80), primary_key=True)
    hangboard_version: Mapped[int] = mapped_column(primary_key=True)
    id: Mapped[str] = mapped_column(String(80), primary_key=True)
    name: Mapped[str] = mapped_column(String(160))
    type: Mapped[str] = mapped_column(String(10))
    depth_mm: Mapped[float | None] = mapped_column(Float)
    x: Mapped[float] = mapped_column(Float)
    y: Mapped[float] = mapped_column(Float)
    width: Mapped[float] = mapped_column(Float)
    height: Mapped[float] = mapped_column(Float)

    def to_hold(self) -> Hold:
        """Map flat columns back to a hold with a nested position."""
        return Hold(
            id=self.id,
            name=self.name,
            type=HoldType(self.type),
            depth_mm=self.depth_mm,
            position=Position(x=self.x, y=self.y, width=self.width, height=self.height),
        )


class SqlCatalogRepository(SqlMediaRepository):
    """Use eager loading so converting domain values never performs implicit I/O."""

    async def lock_board(self, board_id: str) -> None:
        """Take a transaction-scoped advisory lock on the slug, released at commit."""
        await self._session.execute(select(func.pg_advisory_xact_lock(func.hashtext(board_id))))

    async def list_boards(self, limit: int, offset: int) -> list[Board]:
        """Latest version of each board, ordered by slug, with holds loaded."""
        latest = (
            select(BoardRow.id, func.max(BoardRow.version).label("version"))
            .group_by(BoardRow.id)
            .subquery()
        )
        rows = await self._session.scalars(
            select(BoardRow)
            .join(latest, (BoardRow.id == latest.c.id) & (BoardRow.version == latest.c.version))
            .options(selectinload(BoardRow.holds))
            .order_by(BoardRow.id)
            .limit(limit)
            .offset(offset)
        )
        return [row.to_board() for row in rows]

    async def board(self, board_id: str, version: int | None = None) -> Board | None:
        """An exact version, or the latest one when version is None."""
        query = (
            select(BoardRow).where(BoardRow.id == board_id).options(selectinload(BoardRow.holds))
        )
        if version is not None:
            query = query.where(BoardRow.version == version)
        row = await self._session.scalar(query.order_by(BoardRow.version.desc()).limit(1))
        return None if row is None else row.to_board()

    def add_board(self, board: Board) -> None:
        """Stage the board and its holds; nothing is written before commit."""
        self._session.add(
            BoardRow(
                id=board.id,
                version=board.version,
                name=board.definition.name,
                image_id=board.image_id,
                created_at=board.created_at,
                holds=[
                    HoldRow(
                        hangboard_id=board.id,
                        hangboard_version=board.version,
                        id=hold.id,
                        name=hold.name,
                        type=hold.type.value,
                        depth_mm=hold.depth_mm,
                        **hold.position.model_dump(),
                    )
                    for hold in board.definition.holds
                ],
            )
        )

    async def images(self, ids: Sequence[UUID]) -> dict[UUID, MediaAsset]:
        """Load several media rows in one query, keyed by ID; unknown IDs are omitted."""
        if not ids:
            return {}
        rows = await self._session.scalars(select(MediaRow).where(MediaRow.id.in_(ids)))
        return {row.id: row.to_asset() for row in rows}

    async def delete_board(self, board_id: str) -> list[str]:
        """Delete holds, versions, then image rows; a referencing workout fails the first DELETE.

        The workout_versions foreign key is not deferrable, so the violation is raised at once.
        """
        try:
            await self._session.execute(
                delete(HoldRow)
                .where(HoldRow.hangboard_id == board_id)
                .execution_options(synchronize_session=False)
            )
            image_ids = list(
                await self._session.scalars(
                    delete(BoardRow)
                    .where(BoardRow.id == board_id)
                    .returning(BoardRow.image_id)
                    .execution_options(synchronize_session=False)
                )
            )
        except IntegrityError:
            # A DELETE can only violate a foreign key: a workout version uses this board.
            raise ResourceInUse from None
        if not image_ids:
            return []
        keys = await self._session.scalars(
            delete(MediaRow)
            .where(MediaRow.id.in_(image_ids))
            .returning(MediaRow.object_key)
            .execution_options(synchronize_session=False)
        )
        return list(keys)
