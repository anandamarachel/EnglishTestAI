from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, StringConstraints

UserRole = Literal["student", "teacher", "admin"]
# Roles anyone may pick at registration. Admins are created only by the create_admin command.
RegisterRole = Literal["student", "teacher"]
# Trimmed before length checks, so whitespace-only names are rejected.
DisplayName = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class ClassRef(BaseModel):
    class_id: UUID
    name: str
    grade: int


class UserOut(BaseModel):
    """Public profile. Built field by field; never includes hashes or tokens."""

    user_id: UUID
    email: str
    display_name: str
    user_role: UserRole
    # Students' class (null for teachers, admins and students registered before classes).
    school_class: ClassRef | None
    created_at: datetime


class UpdateProfileRequest(StrictModel):
    display_name: DisplayName = Field(description="Only the display name can change.")
