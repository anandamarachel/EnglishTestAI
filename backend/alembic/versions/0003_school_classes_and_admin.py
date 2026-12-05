"""school_classes_and_admin

Adds the school structure the web admin needs: classes (e.g. X-A, grade 10), each student's
class, and the admin role (created only with the create_admin command, never by register).

Revision ID: 0003
Revises: 0002
Create Date: 2026-12-05 16:00:00
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0003"
down_revision: str | Sequence[str] | None = "0002"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "school_classes",
        sa.Column(
            "class_id", sa.Uuid(), server_default=sa.text("gen_random_uuid()"), nullable=False
        ),
        sa.Column("name", sa.String(length=20), nullable=False),
        sa.Column("grade", sa.SmallInteger(), nullable=False),
        sa.Column("homeroom", sa.String(length=100), nullable=True),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.CheckConstraint("grade BETWEEN 10 AND 12", name=op.f("ck_school_classes_grade_range")),
        sa.CheckConstraint(
            "length(btrim(name)) > 0 AND name = btrim(name)",
            name=op.f("ck_school_classes_name_trimmed"),
        ),
        sa.CheckConstraint(
            "homeroom IS NULL OR length(btrim(homeroom)) > 0",
            name=op.f("ck_school_classes_homeroom_not_blank"),
        ),
        sa.PrimaryKeyConstraint("class_id", name=op.f("pk_school_classes")),
        sa.UniqueConstraint("name", name=op.f("uq_school_classes_name")),
    )

    op.add_column("users", sa.Column("class_id", sa.Uuid(), nullable=True))
    op.create_foreign_key(
        op.f("fk_users_class_id_school_classes"),
        "users",
        "school_classes",
        ["class_id"],
        ["class_id"],
        ondelete="RESTRICT",
    )
    op.create_index("ix_users_class_id", "users", ["class_id"])
    # Only students belong to a class. Students registered before this migration have none.
    op.create_check_constraint(
        op.f("ck_users_class_only_for_students"),
        "users",
        "class_id IS NULL OR user_role = 'student'",
    )
    op.drop_constraint(op.f("ck_users_user_role_values"), "users", type_="check")
    op.create_check_constraint(
        op.f("ck_users_user_role_values"), "users", "user_role IN ('student', 'teacher', 'admin')"
    )
    # Admin lists filter students and order by name.
    op.create_index("ix_users_role_display_name", "users", ["user_role", "display_name"])


def downgrade() -> None:
    op.drop_index("ix_users_role_display_name", table_name="users")
    # Keep the accounts (they may own sessions or practice); teachers have no extra access.
    op.execute("UPDATE users SET user_role = 'teacher' WHERE user_role = 'admin'")
    # Run the deferred integrity triggers now; ALTER TABLE refuses pending trigger events.
    op.execute("SET CONSTRAINTS ALL IMMEDIATE")
    op.drop_constraint(op.f("ck_users_user_role_values"), "users", type_="check")
    op.create_check_constraint(
        op.f("ck_users_user_role_values"), "users", "user_role IN ('student', 'teacher')"
    )
    op.drop_constraint(op.f("ck_users_class_only_for_students"), "users", type_="check")
    op.drop_index("ix_users_class_id", table_name="users")
    op.drop_constraint(op.f("fk_users_class_id_school_classes"), "users", type_="foreignkey")
    op.drop_column("users", "class_id")
    op.drop_table("school_classes")
