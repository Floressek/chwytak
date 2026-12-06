"""Add catalog, workout versions and executions.

Revision ID: 263494198aef
Revises: cf6d60a9d644
Create Date: 2026-12-06 18:29:14.401286

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = "263494198aef"
down_revision: str | Sequence[str] | None = "cf6d60a9d644"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Upgrade schema."""
    op.create_table(
        "media_assets",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("object_key", sa.String(length=100), nullable=False),
        sa.Column("content_type", sa.String(length=20), nullable=False),
        sa.Column("size_bytes", sa.BigInteger(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "content_type IN ('image/jpeg','image/png','video/mp4')",
            name=op.f("ck_media_assets_valid_type"),
        ),
        sa.CheckConstraint("size_bytes > 0", name=op.f("ck_media_assets_positive_size")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_media_assets")),
        sa.UniqueConstraint("object_key", name=op.f("uq_media_assets_object_key")),
    )
    op.create_table(
        "hangboards",
        sa.Column("id", sa.String(length=80), nullable=False),
        sa.Column("version", sa.Integer(), nullable=False),
        sa.Column("name", sa.String(length=160), nullable=False),
        sa.Column("image_id", sa.Uuid(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("version > 0", name=op.f("ck_hangboards_positive_version")),
        sa.ForeignKeyConstraint(
            ["image_id"],
            ["media_assets.id"],
            name=op.f("fk_hangboards_image_id_media_assets"),
            initially="DEFERRED",
            deferrable=True,
        ),
        sa.PrimaryKeyConstraint("id", "version", name=op.f("pk_hangboards")),
    )
    op.create_table(
        "workouts",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("owner_id", sa.Uuid(), nullable=True),
        sa.Column("active_version", sa.Integer(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["owner_id"], ["users.id"], name=op.f("fk_workouts_owner_id_users")
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_workouts")),
    )
    op.create_index(op.f("ix_workouts_owner_id"), "workouts", ["owner_id"], unique=False)
    op.create_table(
        "holds",
        sa.Column("hangboard_id", sa.String(length=80), nullable=False),
        sa.Column("hangboard_version", sa.Integer(), nullable=False),
        sa.Column("id", sa.String(length=80), nullable=False),
        sa.Column("name", sa.String(length=160), nullable=False),
        sa.Column("type", sa.String(length=10), nullable=False),
        sa.Column("depth_mm", sa.Float(), nullable=True),
        sa.Column("x", sa.Float(), nullable=False),
        sa.Column("y", sa.Float(), nullable=False),
        sa.Column("width", sa.Float(), nullable=False),
        sa.Column("height", sa.Float(), nullable=False),
        sa.CheckConstraint(
            "type IN ('EDGE','POCKET','JUG','SLOPER','PINCH')", name=op.f("ck_holds_valid_type")
        ),
        sa.CheckConstraint(
            "depth_mm IS NULL OR (depth_mm > 0 AND depth_mm <= 1000)",
            name=op.f("ck_holds_valid_depth"),
        ),
        sa.CheckConstraint(
            "x >= 0 AND y >= 0 AND width > 0 AND height > 0 AND x + width <= 1 AND y + height <= 1",
            name=op.f("ck_holds_inside_image"),
        ),
        sa.ForeignKeyConstraint(
            ["hangboard_id", "hangboard_version"],
            ["hangboards.id", "hangboards.version"],
            name=op.f("fk_holds_hangboard_id_hangboards"),
        ),
        sa.PrimaryKeyConstraint("hangboard_id", "hangboard_version", "id", name=op.f("pk_holds")),
    )
    op.create_table(
        "workout_versions",
        sa.Column("workout_id", sa.Uuid(), nullable=False),
        sa.Column("version", sa.Integer(), nullable=False),
        sa.Column("name", sa.String(length=160), nullable=False),
        sa.Column("hangboard_id", sa.String(length=80), nullable=False),
        sa.Column("hangboard_version", sa.Integer(), nullable=False),
        sa.Column("sets", postgresql.JSONB(astext_type=sa.Text()), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "CASE WHEN jsonb_typeof(sets) = 'array' "
            "THEN jsonb_array_length(sets) BETWEEN 1 AND 100 ELSE false END",
            name=op.f("ck_workout_versions_valid_sets"),
        ),
        sa.CheckConstraint("version > 0", name=op.f("ck_workout_versions_positive_version")),
        sa.ForeignKeyConstraint(
            ["hangboard_id", "hangboard_version"],
            ["hangboards.id", "hangboards.version"],
            name=op.f("fk_workout_versions_hangboard_id_hangboards"),
        ),
        sa.ForeignKeyConstraint(
            ["workout_id"],
            ["workouts.id"],
            name=op.f("fk_workout_versions_workout_id_workouts"),
            initially="DEFERRED",
            deferrable=True,
        ),
        sa.PrimaryKeyConstraint("workout_id", "version", name=op.f("pk_workout_versions")),
    )
    op.create_table(
        "workout_executions",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("workout_id", sa.Uuid(), nullable=False),
        sa.Column("workout_version", sa.Integer(), nullable=False),
        sa.Column("performed_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("recording_id", sa.Uuid(), nullable=True),
        sa.ForeignKeyConstraint(
            ["recording_id"],
            ["media_assets.id"],
            name=op.f("fk_workout_executions_recording_id_media_assets"),
            initially="DEFERRED",
            deferrable=True,
        ),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("fk_workout_executions_user_id_users")
        ),
        sa.ForeignKeyConstraint(
            ["workout_id", "workout_version"],
            ["workout_versions.workout_id", "workout_versions.version"],
            name=op.f("fk_workout_executions_workout_id_workout_versions"),
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_workout_executions")),
        sa.UniqueConstraint("recording_id", name=op.f("uq_workout_executions_recording_id")),
    )
    op.create_index(
        "ix_workout_executions_user_id_performed_at",
        "workout_executions",
        ["user_id", "performed_at"],
        unique=False,
    )
    # Create the deferred back-reference only after both sides of the cycle exist.
    op.create_foreign_key(
        "fk_workouts_active_version",
        "workouts",
        "workout_versions",
        ["id", "active_version"],
        ["workout_id", "version"],
        deferrable=True,
        initially="DEFERRED",
    )


def downgrade() -> None:
    """Downgrade schema."""
    op.drop_constraint("fk_workouts_active_version", "workouts", type_="foreignkey")
    op.drop_index("ix_workout_executions_user_id_performed_at", table_name="workout_executions")
    op.drop_table("workout_executions")
    op.drop_table("workout_versions")
    op.drop_table("holds")
    op.drop_index(op.f("ix_workouts_owner_id"), table_name="workouts")
    op.drop_table("workouts")
    op.drop_table("hangboards")
    op.drop_table("media_assets")
