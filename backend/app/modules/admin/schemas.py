"""Web admin read models. Scores are percentages (0-100) so the four skills compare:
Writing/Speaking bands (0-9) and Reading/Listening points become score / max x 100."""

from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, StringConstraints

from app.modules.listening.schemas import TranscriptOut
from app.modules.practice.schemas import AttemptDetail, Score, Skill
from app.modules.quiz.schemas import AnswerFeedbackOut
from app.modules.speaking.schemas import MessageOut

Percent = Annotated[float, Field(ge=0, le=100)]
AccountStatus = Literal["active", "deactivated"]
StudentQuery = Annotated[str, StringConstraints(strip_whitespace=True, max_length=100)]


class ModuleScore(BaseModel):
    skill: Skill
    # Null when no exercise of this skill has a score yet.
    average_score: Percent | None
    completed_exercises: int


class StudentSummary(BaseModel):
    student_id: UUID
    name: str
    email: str
    # Null only for students who registered before classes existed.
    grade: int | None
    class_id: UUID | None
    class_name: str | None
    average_score: Percent | None
    completed_exercises: int
    # Practised (any exercise activity) in the last ACTIVE_DAYS days.
    active: bool
    last_active_at: datetime | None
    account_status: AccountStatus


class StudentPage(BaseModel):
    items: list[StudentSummary]
    page: int
    page_size: int
    total: int


class ClassSummary(BaseModel):
    class_id: UUID
    name: str
    grade: int
    homeroom: str | None
    student_count: int
    active_count: int
    average_score: Percent | None
    completed_exercises: int
    modules: list[ModuleScore]


class ClassSummaryList(BaseModel):
    items: list[ClassSummary]


class ExerciseRecord(BaseModel):
    attempt_id: UUID
    exercise_id: UUID
    skill: Skill
    title: str
    topic: str | None
    completed_at: datetime
    score: Percent | None
    # The AI's own scale (e.g. band 6.5 of 9; quizzes are already 0-100).
    # Practice only, not an official score.
    raw_score: Score | None


class StudentDetail(BaseModel):
    student: StudentSummary
    learning_time_seconds: int
    modules: list[ModuleScore]
    # Completed exercises, newest first (at most HISTORY_LIMIT).
    history: list[ExerciseRecord]


class GradePerformance(BaseModel):
    grade: int
    # Average of the students' averages (each student counts once).
    average_score: Percent | None
    student_count: int
    class_count: int


class RecentActivity(BaseModel):
    student: StudentSummary
    record: ExerciseRecord


class AdminDashboard(BaseModel):
    total_students: int
    active_students: int
    total_classes: int
    average_score: Percent | None
    modules: list[ModuleScore]
    grades: list[GradePerformance]
    recent: list[RecentActivity]


class AdminExerciseDetail(BaseModel):
    student: StudentSummary
    record: ExerciseRecord
    time_spent_seconds: int
    # Same content the student sees: exercise, written text, answers, AI evaluation.
    attempt: AttemptDetail
    # Reading/Listening: correct answer and explanation for every graded answer.
    answer_feedback: list[AnswerFeedbackOut]
    # Listening only.
    transcript: TranscriptOut | None
    # Speaking only: the conversation transcript. Voice recordings are not shared.
    messages: list[MessageOut]


class UpdateStudentRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    class_id: UUID | None = Field(default=None, description="Move the student to this class.")
    account_status: AccountStatus | None = Field(
        default=None, description="deactivated blocks login and ends every session at once."
    )
