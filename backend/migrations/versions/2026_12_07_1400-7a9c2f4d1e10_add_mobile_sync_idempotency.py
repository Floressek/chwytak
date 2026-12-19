"""Add idempotency keys to mobile workout writes.

Revision ID: 7a9c2f4d1e10
Revises: 5c89f67e5634
Create Date: 2026-12-07 14:00:00.000000
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "7a9c2f4d1e10"
down_revision: str | Sequence[str] | None = "5c89f67e5634"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Store request keys and fingerprints so a retry cannot create duplicates."""
    op.add_column(
        "workouts", sa.Column("create_idempotency_key", sa.String(length=128), nullable=True)
    )
    op.add_column("workouts", sa.Column("create_payload_hash", sa.String(length=64), nullable=True))
    op.create_unique_constraint(
        op.f("uq_workouts_create_idempotency_key"), "workouts", ["create_idempotency_key"]
    )

    op.add_column(
        "workout_versions",
        sa.Column("operation_idempotency_key", sa.String(length=128), nullable=True),
    )
    op.add_column(
        "workout_versions", sa.Column("operation_payload_hash", sa.String(length=64), nullable=True)
    )
    op.create_unique_constraint(
        op.f("uq_workout_versions_operation_idempotency_key"),
        "workout_versions",
        ["operation_idempotency_key"],
    )

    op.add_column(
        "workout_executions",
        sa.Column("operation_idempotency_key", sa.String(length=128), nullable=True),
    )
    op.add_column(
        "workout_executions",
        sa.Column("operation_payload_hash", sa.String(length=64), nullable=True),
    )
    op.create_unique_constraint(
        op.f("uq_workout_executions_operation_idempotency_key"),
        "workout_executions",
        ["operation_idempotency_key"],
    )


def downgrade() -> None:
    """Drop idempotency metadata without changing existing workouts or history."""
    op.drop_constraint(
        op.f("uq_workout_executions_operation_idempotency_key"),
        "workout_executions",
        type_="unique",
    )
    op.drop_column("workout_executions", "operation_payload_hash")
    op.drop_column("workout_executions", "operation_idempotency_key")

    op.drop_constraint(
        op.f("uq_workout_versions_operation_idempotency_key"), "workout_versions", type_="unique"
    )
    op.drop_column("workout_versions", "operation_payload_hash")
    op.drop_column("workout_versions", "operation_idempotency_key")

    op.drop_constraint(op.f("uq_workouts_create_idempotency_key"), "workouts", type_="unique")
    op.drop_column("workouts", "create_payload_hash")
    op.drop_column("workouts", "create_idempotency_key")
