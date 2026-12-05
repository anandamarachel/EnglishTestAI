"""Read models for the web admin. Everything is computed from attempts and evaluations;
the admin role only reads, except moving a student to another class or deactivating them.

Definitions (also documented in docs/backend-design.md):
- score: an evaluation's overall score as a percentage of its maximum. Speaking usually has
  no overall band (audio criteria are not assessed), so it falls back to the average of the
  assessed criteria, each as a percentage of its maximum.
- completed exercise: an attempt with status completed.
- active student: any exercise activity in the last ACTIVE_DAYS days.
- learning time: per attempt, from start to submission (or last activity), at most
  MAX_ATTEMPT_SECONDS, so a draft left open for days does not count as days.
"""

from collections import defaultdict
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from uuid import UUID

from sqlalchemy import Select, and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.errors import ApiError, validation_error
from app.modules.admin.schemas import (
    AdminDashboard,
    AdminExerciseDetail,
    ClassSummary,
    ExerciseRecord,
    GradePerformance,
    ModuleScore,
    RecentActivity,
    StudentDetail,
    StudentPage,
    StudentSummary,
    UpdateStudentRequest,
)
from app.modules.assessment.models import CriterionResult, Evaluation
from app.modules.catalog.models import Topic
from app.modules.exercises.models import Exercise
from app.modules.listening import service as listening
from app.modules.practice import attempts
from app.modules.practice.models import Attempt
from app.modules.practice.schemas import Score
from app.modules.quiz import service as quiz
from app.modules.school.models import GRADES, SchoolClass
from app.modules.speaking import service as speaking
from app.modules.speaking.models import ConversationMessage
from app.modules.users.models import User

SKILLS = ("writing", "reading", "listening", "speaking")
ACTIVE_DAYS = 7
MAX_ATTEMPT_SECONDS = 3600
HISTORY_LIMIT = 500
RECENT_LIMIT = 10


def _not_found() -> ApiError:
    return ApiError(404, "NOT_FOUND", "Resource not found.")


def _pct(value: Decimal | float | None) -> float | None:
    return None if value is None else round(min(max(float(value), 0.0), 100.0), 1)


def _cutoff() -> datetime:
    return datetime.now(UTC) - timedelta(days=ACTIVE_DAYS)


# --- Building blocks -------------------------------------------------------------------

_assessed = (
    select(
        CriterionResult.evaluation_id,
        func.avg(CriterionResult.score / CriterionResult.max_score).label("ratio"),
    )
    .where(
        CriterionResult.assessment_status == "assessed",
        CriterionResult.score.is_not(None),
        CriterionResult.max_score > 0,
    )
    .group_by(CriterionResult.evaluation_id)
    .subquery("assessed")
)

_score = (
    func.coalesce(Evaluation.overall_score / Evaluation.max_score, _assessed.c.ratio) * 100
).label("score")


def _completed() -> Select:
    """One row per completed attempt of a student, with its 0-100 score (or null)."""
    return (
        select(
            Attempt.attempt_id,
            Attempt.user_id,
            Attempt.exercise_id,
            Exercise.skill,
            func.coalesce(Exercise.title, "").label("title"),
            func.coalesce(Topic.name, Exercise.custom_topic).label("topic"),
            Attempt.completed_at,
            Evaluation.overall_score,
            Evaluation.max_score,
            _score,
        )
        .join(User, User.user_id == Attempt.user_id)
        .join(Exercise, Exercise.exercise_id == Attempt.exercise_id)
        .outerjoin(Topic, Topic.topic_id == Exercise.topic_id)
        .outerjoin(
            Evaluation,
            and_(Evaluation.attempt_id == Attempt.attempt_id, Evaluation.status == "completed"),
        )
        .outerjoin(_assessed, _assessed.c.evaluation_id == Evaluation.evaluation_id)
        .where(Attempt.status == "completed", User.user_role == "student")
    )


def _record(row) -> ExerciseRecord:
    raw = None
    if row.overall_score is not None:
        raw = Score(value=float(row.overall_score), max=float(row.max_score))
    return ExerciseRecord(
        attempt_id=row.attempt_id,
        exercise_id=row.exercise_id,
        skill=row.skill,
        title=row.title,
        topic=row.topic,
        completed_at=row.completed_at,
        score=_pct(row.score),
        raw_score=raw,
    )


def _modules(rows) -> list[ModuleScore]:
    """rows: (skill, completed, average). Always returns the four skills in a fixed order."""
    found = {skill: (completed, average) for skill, completed, average in rows}
    return [
        ModuleScore(
            skill=skill,
            completed_exercises=found.get(skill, (0, None))[0],
            average_score=_pct(found.get(skill, (0, None))[1]),
        )
        for skill in SKILLS
    ]


def _learning_seconds(user_or_attempt_filter) -> Select:
    end = func.coalesce(Attempt.submitted_at, Attempt.last_activity_at)
    seconds = func.extract("epoch", end - Attempt.started_at)
    capped = func.least(func.greatest(seconds, 0), MAX_ATTEMPT_SECONDS)
    return select(func.coalesce(func.sum(capped), 0)).where(user_or_attempt_filter)


# --- Students ----------------------------------------------------------------------------


def _students_query() -> Select:
    scored = _completed().subquery("scored")
    stats = (
        select(
            scored.c.user_id,
            func.count().label("completed"),
            func.avg(scored.c.score).label("average"),
        )
        .group_by(scored.c.user_id)
        .subquery("stats")
    )
    activity = (
        select(Attempt.user_id, func.max(Attempt.last_activity_at).label("last_active_at"))
        .group_by(Attempt.user_id)
        .subquery("activity")
    )
    return (
        select(
            User,
            func.coalesce(stats.c.completed, 0).label("completed"),
            stats.c.average,
            activity.c.last_active_at,
        )
        .outerjoin(SchoolClass, SchoolClass.class_id == User.class_id)
        .outerjoin(stats, stats.c.user_id == User.user_id)
        .outerjoin(activity, activity.c.user_id == User.user_id)
        .where(User.user_role == "student")
    )


def _student(row, cutoff: datetime) -> StudentSummary:
    user = row.User
    return StudentSummary(
        student_id=user.user_id,
        name=user.display_name,
        email=user.email,
        grade=user.class_grade,
        class_id=user.class_id,
        class_name=user.class_name,
        average_score=_pct(row.average),
        completed_exercises=row.completed,
        active=row.last_active_at is not None and row.last_active_at >= cutoff,
        last_active_at=row.last_active_at,
        account_status="active" if user.is_active else "deactivated",
    )


def _escape_like(text: str) -> str:
    return text.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")


async def list_students(
    db: AsyncSession,
    *,
    query: str,
    grade: int | None,
    class_id: UUID | None,
    page: int,
    page_size: int,
) -> StudentPage:
    statement = _students_query()
    if query:
        pattern = f"%{_escape_like(query)}%"
        statement = statement.where(
            or_(
                User.display_name.ilike(pattern, escape="\\"),
                User.email.ilike(pattern, escape="\\"),
            )
        )
    if grade is not None:
        statement = statement.where(SchoolClass.grade == grade)
    if class_id is not None:
        statement = statement.where(User.class_id == class_id)
    total = await db.scalar(select(func.count()).select_from(statement.subquery()))
    rows = (
        await db.execute(
            statement.order_by(func.lower(User.display_name), User.user_id)
            .offset((page - 1) * page_size)
            .limit(page_size)
        )
    ).all()
    cutoff = _cutoff()
    return StudentPage(
        items=[_student(row, cutoff) for row in rows],
        page=page,
        page_size=page_size,
        total=total,
    )


async def _student_by_id(db: AsyncSession, student_id: UUID) -> StudentSummary:
    row = (await db.execute(_students_query().where(User.user_id == student_id))).first()
    if row is None:
        raise _not_found()
    return _student(row, _cutoff())


async def _students_by_ids(db: AsyncSession, ids: set[UUID]) -> dict[UUID, StudentSummary]:
    if not ids:
        return {}
    rows = (await db.execute(_students_query().where(User.user_id.in_(ids)))).all()
    cutoff = _cutoff()
    return {row.User.user_id: _student(row, cutoff) for row in rows}


async def student_detail(db: AsyncSession, student_id: UUID) -> StudentDetail:
    student = await _student_by_id(db, student_id)
    scored = _completed().where(Attempt.user_id == student_id).subquery("scored")
    modules = (
        await db.execute(
            select(scored.c.skill, func.count(), func.avg(scored.c.score)).group_by(scored.c.skill)
        )
    ).all()
    history = (
        await db.execute(
            _completed()
            .where(Attempt.user_id == student_id)
            .order_by(Attempt.completed_at.desc(), Attempt.attempt_id.desc())
            .limit(HISTORY_LIMIT)
        )
    ).all()
    seconds = await db.scalar(_learning_seconds(Attempt.user_id == student_id))
    return StudentDetail(
        student=student,
        learning_time_seconds=int(seconds),
        modules=_modules(modules),
        history=[_record(row) for row in history],
    )


async def update_student(
    db: AsyncSession, student_id: UUID, data: UpdateStudentRequest
) -> StudentSummary:
    user = await db.scalar(
        select(User)
        .where(User.user_id == student_id, User.user_role == "student")
        .with_for_update()
    )
    if user is None:
        raise _not_found()
    changes = data.model_fields_set
    if not changes:
        raise validation_error("body", "Send class_id or account_status.")
    if "class_id" in changes:
        if data.class_id is None or await db.get(SchoolClass, data.class_id) is None:
            raise validation_error("class_id", "This class does not exist.")
        user.class_id = data.class_id
    if "account_status" in changes:
        if data.account_status is None:
            raise validation_error("account_status", "Use active or deactivated.")
        # Inactive users fail authentication on their next request and cannot refresh.
        user.is_active = data.account_status == "active"
    await db.commit()
    return await _student_by_id(db, student_id)


# --- Classes -------------------------------------------------------------------------------


async def list_classes(db: AsyncSession, grade: int | None = None) -> list[ClassSummary]:
    classes = select(SchoolClass).order_by(SchoolClass.grade, SchoolClass.name)
    if grade is not None:
        classes = classes.where(SchoolClass.grade == grade)
    return await _class_summaries(db, list(await db.scalars(classes)))


async def class_detail(db: AsyncSession, class_id: UUID) -> ClassSummary:
    school_class = await db.get(SchoolClass, class_id)
    if school_class is None:
        raise _not_found()
    return (await _class_summaries(db, [school_class]))[0]


async def _class_summaries(db: AsyncSession, classes: list[SchoolClass]) -> list[ClassSummary]:
    ids = [c.class_id for c in classes]
    if not ids:
        return []
    activity = (
        select(Attempt.user_id, func.max(Attempt.last_activity_at).label("last_active_at"))
        .group_by(Attempt.user_id)
        .subquery("activity")
    )
    members = (
        await db.execute(
            select(
                User.class_id,
                func.count(User.user_id),
                func.count(User.user_id).filter(activity.c.last_active_at >= _cutoff()),
            )
            .outerjoin(activity, activity.c.user_id == User.user_id)
            .where(User.user_role == "student", User.class_id.in_(ids))
            .group_by(User.class_id)
        )
    ).all()
    counts = {class_id: (total, active) for class_id, total, active in members}

    scored = _completed().subquery("scored")
    per_skill = (
        await db.execute(
            select(
                User.class_id,
                scored.c.skill,
                func.count(),
                func.avg(scored.c.score),
                func.count(scored.c.score),
                func.sum(scored.c.score),
            )
            .join(User, User.user_id == scored.c.user_id)
            .where(User.class_id.in_(ids))
            .group_by(User.class_id, scored.c.skill)
        )
    ).all()
    skills: dict[UUID, list] = defaultdict(list)
    totals: dict[UUID, list] = defaultdict(lambda: [0, 0, Decimal(0)])
    for class_id, skill, completed, average, scored_count, score_sum in per_skill:
        skills[class_id].append((skill, completed, average))
        total = totals[class_id]
        total[0] += completed
        total[1] += scored_count
        total[2] += score_sum or 0

    result = []
    for c in classes:
        completed, scored_count, score_sum = totals[c.class_id]
        student_count, active_count = counts.get(c.class_id, (0, 0))
        result.append(
            ClassSummary(
                class_id=c.class_id,
                name=c.name,
                grade=c.grade,
                homeroom=c.homeroom,
                student_count=student_count,
                active_count=active_count,
                average_score=_pct(score_sum / scored_count) if scored_count else None,
                completed_exercises=completed,
                modules=_modules(skills[c.class_id]),
            )
        )
    return result


# --- Dashboard -----------------------------------------------------------------------------


async def dashboard(db: AsyncSession) -> AdminDashboard:
    cutoff = _cutoff()
    students = _students_query().subquery("students")
    total_students, active_students = (
        await db.execute(
            select(
                func.count(),
                func.count().filter(students.c.last_active_at >= cutoff),
            ).select_from(students)
        )
    ).one()
    total_classes = await db.scalar(select(func.count()).select_from(SchoolClass))

    scored = _completed().subquery("scored")
    modules = (
        await db.execute(
            select(scored.c.skill, func.count(), func.avg(scored.c.score)).group_by(scored.c.skill)
        )
    ).all()
    overall = await db.scalar(select(func.avg(scored.c.score)))

    per_student = _students_query().subquery("per_student")
    grade_rows = (
        await db.execute(
            select(
                SchoolClass.grade,
                func.avg(per_student.c.average),
                func.count(per_student.c.user_id),
            )
            .join(SchoolClass, SchoolClass.class_id == per_student.c.class_id)
            .group_by(SchoolClass.grade)
        )
    ).all()
    class_counts = dict(
        (
            await db.execute(select(SchoolClass.grade, func.count()).group_by(SchoolClass.grade))
        ).all()
    )
    by_grade = {grade: (average, count) for grade, average, count in grade_rows}
    grades = [
        GradePerformance(
            grade=grade,
            average_score=_pct(by_grade.get(grade, (None, 0))[0]),
            student_count=by_grade.get(grade, (None, 0))[1],
            class_count=class_counts.get(grade, 0),
        )
        for grade in GRADES
    ]

    recent_rows = (
        await db.execute(
            _completed()
            .order_by(Attempt.completed_at.desc(), Attempt.attempt_id.desc())
            .limit(RECENT_LIMIT)
        )
    ).all()
    summaries = await _students_by_ids(db, {row.user_id for row in recent_rows})
    return AdminDashboard(
        total_students=total_students,
        active_students=active_students,
        total_classes=total_classes,
        average_score=_pct(overall),
        modules=_modules(modules),
        grades=grades,
        recent=[
            RecentActivity(student=summaries[row.user_id], record=_record(row))
            for row in recent_rows
        ],
    )


# --- Exercise detail -----------------------------------------------------------------------


async def exercise_detail(
    db: AsyncSession, student_id: UUID, attempt_id: UUID
) -> AdminExerciseDetail:
    """A completed exercise of one student, as the student sees it (minus voice audio)."""
    row = (
        await db.execute(
            _completed().where(Attempt.user_id == student_id, Attempt.attempt_id == attempt_id)
        )
    ).first()
    if row is None:
        raise _not_found()
    detail = await attempts.detail(db, student_id, attempt_id)
    attempt = await db.get(Attempt, attempt_id)
    exercise = await db.get(Exercise, attempt.exercise_id)

    feedback = [
        await quiz.feedback_out(db, answer)
        for answer in await quiz.answers_for_attempt(db, attempt_id)
        if answer.grading_status == "graded"
    ]
    transcript = None
    if exercise.skill == "listening":
        transcript = await listening.transcript_out(db, attempt, exercise)
    messages = []
    session = await speaking.session_for(db, attempt_id)
    if session is not None:
        rows = await db.scalars(
            select(ConversationMessage)
            .where(ConversationMessage.conversation_session_id == session.conversation_session_id)
            .order_by(ConversationMessage.position)
        )
        messages = [
            (await speaking.message_out(db, message)).model_copy(update={"audio": None})
            for message in rows
        ]
    seconds = await db.scalar(_learning_seconds(Attempt.attempt_id == attempt_id))
    return AdminExerciseDetail(
        student=await _student_by_id(db, student_id),
        record=_record(row),
        time_spent_seconds=int(seconds),
        attempt=detail,
        answer_feedback=feedback,
        transcript=transcript,
        messages=messages,
    )
