"""Add description, level and warm-up to workout versions.

Revision ID: b3e61d8a4f27
Revises: 7a9c2f4d1e10
Create Date: 2026-12-19 12:00:00.000000
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "b3e61d8a4f27"
down_revision: str | Sequence[str] | None = "7a9c2f4d1e10"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Add optional plan details; server defaults keep the previous app version writing rows."""
    op.add_column(
        "workout_versions",
        sa.Column("description", sa.String(length=2000), server_default="", nullable=False),
    )
    op.add_column("workout_versions", sa.Column("level", sa.String(length=12), nullable=True))
    op.add_column(
        "workout_versions",
        sa.Column("warmup_seconds", sa.Integer(), server_default="0", nullable=False),
    )
    op.create_check_constraint(
        op.f("ck_workout_versions_valid_level"),
        "workout_versions",
        "level IS NULL OR level IN ('BEGINNER','INTERMEDIATE','ADVANCED')",
    )
    op.create_check_constraint(
        op.f("ck_workout_versions_valid_warmup"),
        "workout_versions",
        "warmup_seconds BETWEEN 0 AND 86400",
    )


def downgrade() -> None:
    """Drop the plan details.

    Per-set exercise, technique and load stay in the JSONB documents of versions that use them;
    code from before this revision rejects those keys, so such versions must not exist first.
    """
    op.drop_constraint(op.f("ck_workout_versions_valid_warmup"), "workout_versions", type_="check")
    op.drop_constraint(op.f("ck_workout_versions_valid_level"), "workout_versions", type_="check")
    op.drop_column("workout_versions", "warmup_seconds")
    op.drop_column("workout_versions", "level")
    op.drop_column("workout_versions", "description")
