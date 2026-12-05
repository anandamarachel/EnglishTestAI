from uuid import UUID

from pydantic import BaseModel


class ClassOut(BaseModel):
    class_id: UUID
    name: str
    grade: int


class ClassList(BaseModel):
    items: list[ClassOut]
