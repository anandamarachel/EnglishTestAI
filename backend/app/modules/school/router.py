from fastapi import APIRouter
from sqlalchemy import select

from app.modules.auth.dependencies import Session
from app.modules.school.models import SchoolClass
from app.modules.school.schemas import ClassList, ClassOut

router = APIRouter(tags=["School"])

ERRORS = {code: {"description": "Error envelope"} for code in (429, 503)}


@router.get("/classes", response_model=ClassList, responses=ERRORS, summary="List classes")
async def list_classes(session: Session) -> ClassList:
    """Public (no login): the registration screen offers these classes to students."""
    rows = await session.scalars(select(SchoolClass).order_by(SchoolClass.grade, SchoolClass.name))
    return ClassList(
        items=[ClassOut(class_id=c.class_id, name=c.name, grade=c.grade) for c in rows]
    )
