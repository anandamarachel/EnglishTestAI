from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Query

from app.modules.admin import service
from app.modules.admin.dependencies import AdminDep
from app.modules.admin.schemas import (
    AdminDashboard,
    AdminExerciseDetail,
    ClassSummary,
    ClassSummaryList,
    StudentDetail,
    StudentPage,
    StudentQuery,
    StudentSummary,
    UpdateStudentRequest,
)
from app.modules.auth.dependencies import Session
from app.modules.users.schemas import UserOut
from app.modules.users.service import to_user_out

router = APIRouter(prefix="/admin", tags=["Admin"])

ERRORS = {code: {"description": "Error envelope"} for code in (401, 403, 404, 422, 429, 503)}
Grade = Annotated[int | None, Query(ge=10, le=12)]


@router.get("/me", response_model=UserOut, responses=ERRORS, summary="Get admin profile")
async def get_me(admin: AdminDep) -> UserOut:
    """Call right after login: 403 means the account is not an admin."""
    return to_user_out(admin.user)


@router.get(
    "/dashboard", response_model=AdminDashboard, responses=ERRORS, summary="Get school dashboard"
)
async def get_dashboard(_: AdminDep, session: Session) -> AdminDashboard:
    return await service.dashboard(session)


@router.get("/students", response_model=StudentPage, responses=ERRORS, summary="List students")
async def list_students(
    _: AdminDep,
    session: Session,
    query: Annotated[StudentQuery, Query(description="Part of the name or email.")] = "",
    grade: Grade = None,
    class_id: UUID | None = None,
    page: Annotated[int, Query(ge=1)] = 1,
    page_size: Annotated[int, Query(ge=1, le=100)] = 10,
) -> StudentPage:
    return await service.list_students(
        session, query=query, grade=grade, class_id=class_id, page=page, page_size=page_size
    )


@router.get(
    "/students/{student_id}",
    response_model=StudentDetail,
    responses=ERRORS,
    summary="Get student detail",
)
async def get_student(student_id: UUID, _: AdminDep, session: Session) -> StudentDetail:
    return await service.student_detail(session, student_id)


@router.patch(
    "/students/{student_id}",
    response_model=StudentSummary,
    responses=ERRORS,
    summary="Move or deactivate a student",
)
async def update_student(
    student_id: UUID, data: UpdateStudentRequest, _: AdminDep, session: Session
) -> StudentSummary:
    return await service.update_student(session, student_id, data)


@router.get(
    "/students/{student_id}/attempts/{attempt_id}",
    response_model=AdminExerciseDetail,
    responses=ERRORS,
    summary="Get a student's completed exercise",
)
async def get_exercise(
    student_id: UUID, attempt_id: UUID, _: AdminDep, session: Session
) -> AdminExerciseDetail:
    return await service.exercise_detail(session, student_id, attempt_id)


@router.get("/classes", response_model=ClassSummaryList, responses=ERRORS, summary="List classes")
async def list_classes(_: AdminDep, session: Session, grade: Grade = None) -> ClassSummaryList:
    return ClassSummaryList(items=await service.list_classes(session, grade))


@router.get(
    "/classes/{class_id}", response_model=ClassSummary, responses=ERRORS, summary="Get class"
)
async def get_class(class_id: UUID, _: AdminDep, session: Session) -> ClassSummary:
    return await service.class_detail(session, class_id)
