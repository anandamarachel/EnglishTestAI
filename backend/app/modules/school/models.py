"""School structure: the classes students belong to (e.g. X-A in grade 10)."""

from datetime import datetime
from uuid import UUID, uuid4

from sqlalchemy import CheckConstraint, DateTime, SmallInteger, String, Uuid, text
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base

GRADES = (10, 11, 12)


class SchoolClass(Base):
    __tablename__ = "school_classes"

    __table_args__ = (
        CheckConstraint("grade BETWEEN 10 AND 12", name="grade_range"),
        CheckConstraint("length(btrim(name)) > 0 AND name = btrim(name)", name="name_trimmed"),
        CheckConstraint(
            "homeroom IS NULL OR length(btrim(homeroom)) > 0", name="homeroom_not_blank"
        ),
    )

    class_id: Mapped[UUID] = mapped_column(
        Uuid,
        primary_key=True,
        nullable=False,
        default=uuid4,
        server_default=text("gen_random_uuid()"),
    )
    name: Mapped[str] = mapped_column(String(20), unique=True, nullable=False)
    grade: Mapped[int] = mapped_column(SmallInteger, nullable=False)
    # Homeroom teacher's name, shown on the admin class cards. Optional.
    homeroom: Mapped[str | None] = mapped_column(String(100), nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=text("now()")
    )
