"""Persistent domain models; business operations are implemented in services."""

from datetime import datetime
from uuid import UUID, uuid4

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    DateTime,
    ForeignKey,
    Index,
    String,
    Text,
    Uuid,
    func,
    select,
    text,
)
from sqlalchemy.orm import Mapped, column_property, mapped_column

from app.db.base import Base
from app.modules.school.models import SchoolClass


class User(Base):
    __tablename__ = "users"

    __table_args__ = (
        CheckConstraint("user_role IN ('student', 'teacher', 'admin')", name="user_role_values"),
        # Only students belong to a class; students from before classes existed have none.
        CheckConstraint(
            "class_id IS NULL OR user_role = 'student'", name="class_only_for_students"
        ),
        CheckConstraint(
            "email = lower(btrim(email)) AND length(email) > 0", name="normalized_email"
        ),
        CheckConstraint("length(btrim(display_name)) > 0", name="display_name_not_blank"),
        CheckConstraint("length(btrim(password_hash)) > 0", name="password_hash_not_blank"),
        Index("ix_users_class_id", "class_id"),
        Index("ix_users_role_display_name", "user_role", "display_name"),
    )

    user_id: Mapped[UUID] = mapped_column(
        Uuid,
        primary_key=True,
        nullable=False,
        default=uuid4,
        server_default=text("gen_random_uuid()"),
    )
    email: Mapped[str] = mapped_column(String(254), unique=True, nullable=False)
    password_hash: Mapped[str] = mapped_column(Text, nullable=False)
    display_name: Mapped[str] = mapped_column(String(100), nullable=False)
    user_role: Mapped[str] = mapped_column(
        String(16), nullable=False, server_default=text("'student'")
    )
    class_id: Mapped[UUID | None] = mapped_column(
        Uuid, ForeignKey("school_classes.class_id", ondelete="RESTRICT"), nullable=True
    )
    # Read-only, loaded with every user row (async code cannot lazy load), so profiles and
    # admin lists can show the class without a second query.
    class_name: Mapped[str | None] = column_property(
        select(SchoolClass.name)
        .where(SchoolClass.class_id == class_id)
        .correlate_except(SchoolClass)
        .scalar_subquery()
    )
    class_grade: Mapped[int | None] = column_property(
        select(SchoolClass.grade)
        .where(SchoolClass.class_id == class_id)
        .correlate_except(SchoolClass)
        .scalar_subquery()
    )
    is_active: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text("true"))
    password_changed_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=text("now()")
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=text("now()"), onupdate=func.now()
    )
