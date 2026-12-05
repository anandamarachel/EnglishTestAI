"""Classes, registration with a class, and the web admin API (_test database, fake AI)."""

import asyncio
import os
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text
from test_auth_integration import PASSWORD, bearer, login, make_settings, register
from test_database_integration import alembic
from test_listening_integration import submitted as listening_submitted
from test_reading_integration import answer, correct_option, finish, ready
from test_speaking_integration import finished_attempt
from test_writing_integration import ESSAY, FAST, drain, get, start, submitted_attempt

from app.main import create_app
from app.modules.admin.create_admin import CliError, create_or_reset
from app.modules.catalog.seed import seed

pytestmark = [
    pytest.mark.integration,
    pytest.mark.skipif(os.getenv("RUN_DB_TESTS") != "1", reason="Set RUN_DB_TESTS=1 to opt in"),
]


@pytest.fixture(scope="module", autouse=True)
def media_dir(tmp_path_factory):
    path = tmp_path_factory.mktemp("media")
    previous = os.environ.get("MEDIA_STORAGE_DIR")
    os.environ["MEDIA_STORAGE_DIR"] = str(path)
    yield path
    if previous is None:
        os.environ.pop("MEDIA_STORAGE_DIR", None)
    else:
        os.environ["MEDIA_STORAGE_DIR"] = previous


@pytest.fixture(scope="module")
def engine(media_dir):
    settings = make_settings()
    alembic("upgrade", "head")
    asyncio.run(seed(settings))
    db = create_engine(settings.database_url, hide_parameters=True)
    yield db
    db.dispose()


@pytest.fixture
def client(engine):
    with TestClient(create_app(make_settings(**FAST))) as test_client:
        yield test_client


def new_class(engine, grade: int = 11, homeroom: str | None = None) -> str:
    name = f"T{grade}-{uuid4().hex[:8]}"
    with engine.begin() as connection:
        return str(
            connection.execute(
                text(
                    "INSERT INTO school_classes (name, grade, homeroom)"
                    " VALUES (:name, :grade, :homeroom) RETURNING class_id"
                ),
                {"name": name, "grade": grade, "homeroom": homeroom},
            ).scalar_one()
        )


def student(client, class_id: str, name: str = "Rina Amelia") -> tuple[str, dict]:
    response = register(client, display_name=name, class_id=class_id)
    assert response.status_code == 201, response.text
    email = response.json()["email"]
    return email, login(client, email).json()


def admin(client) -> dict:
    email = f"admin.{uuid4()}@example.test"
    asyncio.run(create_or_reset(make_settings(), email, "Admin Sekolah", False, PASSWORD))
    return login(client, email).json()


def admin_get(client, tokens, path, **params):
    return client.get(f"/api/v1/admin{path}", headers=bearer(tokens), params=params)


def admin_patch(client, tokens, path, json):
    return client.patch(f"/api/v1/admin{path}", headers=bearer(tokens), json=json)


def reading_done(client, tokens) -> str:
    """A Reading quiz with every answer right (score 100 of 100)."""
    exercise = ready(client, tokens)
    attempt_id = start(client, tokens, exercise["exercise_id"])["attempt_id"]
    for question in exercise["questions"]:
        option = correct_option(question)
        response = answer(
            client, tokens, attempt_id, question["question_id"], selected_option_id=option
        )
        assert response.status_code == 200, response.text
    assert finish(client, tokens, attempt_id).status_code == 200
    return attempt_id


# --- Registration and classes ----------------------------------------------------------


def test_students_register_into_a_class(client, engine) -> None:
    class_id = new_class(engine, grade=12, homeroom="Ibu Sari")
    listed = client.get("/api/v1/classes")  # public: the register screen needs it
    assert listed.status_code == 200
    item = next(c for c in listed.json()["items"] if c["class_id"] == class_id)
    assert item["grade"] == 12 and set(item) == {"class_id", "name", "grade"}

    def field_error(response) -> str:
        assert response.status_code == 422, response.text
        return response.json()["details"][0]["field"]

    assert field_error(register(client, class_id=None)) == "class_id"
    assert field_error(register(client, class_id=str(uuid4()))) == "class_id"
    assert field_error(register(client, user_role="teacher", class_id=class_id)) == "class_id"
    assert register(client, user_role="admin", class_id=class_id).status_code == 422

    created = register(client, class_id=class_id)
    assert created.status_code == 201
    school_class = created.json()["school_class"]
    assert school_class["class_id"] == class_id and school_class["grade"] == 12
    tokens = login(client, created.json()["email"]).json()
    assert tokens["user"]["school_class"] == school_class
    teacher = register(client, user_role="teacher")
    assert teacher.status_code == 201 and teacher.json()["school_class"] is None


def test_admin_endpoints_are_admin_only(client, engine) -> None:
    assert client.get("/api/v1/admin/dashboard").status_code == 401
    _, student_tokens = student(client, new_class(engine))
    teacher_email = register(client, user_role="teacher").json()["email"]
    for tokens in (student_tokens, login(client, teacher_email).json()):
        for path in ("/me", "/dashboard", "/students", "/classes"):
            response = admin_get(client, tokens, path)
            assert response.status_code == 403, path
            assert response.json()["code"] == "FORBIDDEN"

    tokens = admin(client)
    me = admin_get(client, tokens, "/me").json()
    assert me["user_role"] == "admin" and me["school_class"] is None
    with pytest.raises(CliError):  # never twice, and never over a student account
        asyncio.run(create_or_reset(make_settings(), me["email"], "Again", False, PASSWORD))
    student_email = admin_get(client, tokens, "/students", page_size=1).json()["items"][0]["email"]
    with pytest.raises(CliError):
        asyncio.run(create_or_reset(make_settings(), student_email, "X", False, PASSWORD))
    with pytest.raises(CliError):
        asyncio.run(create_or_reset(make_settings(), student_email, None, True, PASSWORD))


# --- Monitoring --------------------------------------------------------------------------


def test_students_classes_and_dashboard(client, engine) -> None:
    class_a, class_b = new_class(engine, 11, "Pak Budi"), new_class(engine, 11)
    s1_email, s1 = student(client, class_a, "Andi Pratama")
    s2_email, s2 = student(client, class_a, "Bunga Lestari")
    writing_id, _ = submitted_attempt(client, s1)
    drain()
    reading_id = reading_done(client, s1)
    writing_eval = get(client, s1, f"/attempts/{writing_id}/evaluation").json()
    writing_pct = round(writing_eval["overall_score"] / writing_eval["max_score"] * 100, 1)
    tokens = admin(client)

    page = admin_get(client, tokens, "/students", class_id=class_a).json()
    assert page["total"] == 2 and page["page"] == 1 and page["page_size"] == 10
    andi, bunga = page["items"]  # ordered by name
    assert andi["name"] == "Andi Pratama" and andi["email"] == s1_email
    assert andi["completed_exercises"] == 2 and andi["active"] is True
    assert andi["average_score"] == pytest.approx((writing_pct + 100) / 2, abs=0.1)
    assert andi["grade"] == 11 and andi["account_status"] == "active"
    assert bunga["completed_exercises"] == 0 and bunga["average_score"] is None
    assert bunga["active"] is False and bunga["last_active_at"] is None

    search = admin_get(client, tokens, "/students", query=s2_email[:12].upper()).json()
    assert [s["email"] for s in search["items"]] == [s2_email]
    assert admin_get(client, tokens, "/students", class_id=class_a, query="%").json()["total"] == 0
    second = admin_get(client, tokens, "/students", class_id=class_a, page=2, page_size=1).json()
    assert [s["name"] for s in second["items"]] == ["Bunga Lestari"]
    assert admin_get(client, tokens, "/students", grade=9).status_code == 422
    assert admin_get(client, tokens, "/students", page_size=101).status_code == 422

    summary = admin_get(client, tokens, f"/classes/{class_a}").json()
    assert summary["homeroom"] == "Pak Budi"
    assert (summary["student_count"], summary["active_count"]) == (2, 1)
    assert summary["completed_exercises"] == 2
    modules = {m["skill"]: m for m in summary["modules"]}
    assert [m["skill"] for m in summary["modules"]] == [
        "writing",
        "reading",
        "listening",
        "speaking",
    ]
    assert (
        modules["reading"]["average_score"] == 100
        and modules["reading"]["completed_exercises"] == 1
    )
    assert modules["speaking"] == {
        "skill": "speaking",
        "average_score": None,
        "completed_exercises": 0,
    }
    grade_11 = {
        c["class_id"] for c in admin_get(client, tokens, "/classes", grade=11).json()["items"]
    }
    assert {class_a, class_b} <= grade_11
    assert admin_get(client, tokens, f"/classes/{uuid4()}").status_code == 404

    detail = admin_get(client, tokens, f"/students/{andi['student_id']}").json()
    assert detail["student"] == andi
    assert [r["attempt_id"] for r in detail["history"]] == [reading_id, writing_id]
    reading_record = detail["history"][0]
    assert reading_record["score"] == 100 and reading_record["raw_score"] == {
        "value": 100,
        "max": 100,
    }
    assert reading_record["topic"] == "Budaya"
    assert detail["learning_time_seconds"] >= 0
    assert admin_get(client, tokens, f"/students/{uuid4()}").status_code == 404

    writing = admin_get(client, tokens, f"/students/{andi['student_id']}/attempts/{writing_id}")
    assert writing.status_code == 200
    writing = writing.json()
    assert writing["attempt"]["draft"]["response_text"] == ESSAY
    assert writing["attempt"]["evaluation"]["overall_score"] == writing_eval["overall_score"]
    assert writing["record"]["score"] == pytest.approx(writing_pct, abs=0.1)
    assert writing["answer_feedback"] == [] and writing["messages"] == []
    reading = admin_get(client, tokens, f"/students/{andi['student_id']}/attempts/{reading_id}")
    feedback = reading.json()["answer_feedback"]
    assert len(feedback) == 5 and all(item["is_correct"] for item in feedback)
    # Another student's attempt is not reachable through this student.
    wrong = admin_get(client, tokens, f"/students/{bunga['student_id']}/attempts/{reading_id}")
    assert wrong.status_code == 404

    dashboard = admin_get(client, tokens, "/dashboard").json()
    assert dashboard["total_students"] >= 2 and dashboard["active_students"] >= 1
    assert dashboard["total_classes"] >= 2
    assert [g["grade"] for g in dashboard["grades"]] == [10, 11, 12]
    assert dashboard["recent"][0]["record"]["attempt_id"] == reading_id
    assert dashboard["recent"][0]["student"]["student_id"] == andi["student_id"]
    assert len(dashboard["modules"]) == 4

    # Students only see their own data, never the admin views.
    assert admin_get(client, tokens=s1, path="/students").status_code == 403


def test_admin_moves_and_deactivates_students(client, engine) -> None:
    class_a, class_b = new_class(engine), new_class(engine, 10)
    _, s1 = student(client, class_a)
    student_id = s1["user"]["user_id"]
    tokens = admin(client)

    moved = admin_patch(client, tokens, f"/students/{student_id}", {"class_id": class_b})
    assert moved.status_code == 200, moved.text
    assert moved.json()["class_id"] == class_b and moved.json()["grade"] == 10
    assert get(client, s1, "/users/me").json()["school_class"]["class_id"] == class_b

    off = admin_patch(client, tokens, f"/students/{student_id}", {"account_status": "deactivated"})
    assert off.json()["account_status"] == "deactivated"
    assert get(client, s1, "/users/me").status_code == 401  # existing session ends at once
    assert login(client, s1["user"]["email"]).status_code == 401
    on = admin_patch(client, tokens, f"/students/{student_id}", {"account_status": "active"})
    assert on.json()["account_status"] == "active"
    assert login(client, s1["user"]["email"]).status_code == 200

    path = f"/students/{student_id}"
    assert admin_patch(client, tokens, path, {}).status_code == 422
    assert admin_patch(client, tokens, path, {"class_id": str(uuid4())}).status_code == 422
    assert admin_patch(client, tokens, path, {"class_id": None}).status_code == 422
    assert admin_patch(client, tokens, path, {"user_role": "admin"}).status_code == 422
    admin_id = admin_get(client, tokens, "/me").json()["user_id"]
    assert (
        admin_patch(client, tokens, f"/students/{admin_id}", {"class_id": class_a}).status_code
        == 404
    )
    assert admin_patch(client, s1, path, {"class_id": class_a}).status_code == 403


def test_speaking_and_listening_details(client, engine) -> None:
    _, tokens = student(client, new_class(engine))
    student_id = tokens["user"]["user_id"]
    speaking_id, _ = finished_attempt(client, tokens)
    drain()
    _, listening_id, _ = listening_submitted(client, tokens)
    drain()
    staff = admin(client)

    speaking = admin_get(client, staff, f"/students/{student_id}/attempts/{speaking_id}").json()
    assert speaking["messages"] and all(m["audio"] is None for m in speaking["messages"])
    assert any(m["sender"] == "user" and m["transcript"] for m in speaking["messages"])
    # No overall band without audio assessment: the score averages the assessed criteria.
    assert speaking["record"]["raw_score"] is None
    assert speaking["record"]["score"] is not None

    listening = admin_get(client, staff, f"/students/{student_id}/attempts/{listening_id}").json()
    assert listening["transcript"]["transcript"]
    assert listening["answer_feedback"]
    modules = admin_get(client, staff, f"/students/{student_id}").json()["modules"]
    assert {m["skill"]: m["completed_exercises"] for m in modules} == {
        "writing": 0,
        "reading": 0,
        "listening": 1,
        "speaking": 1,
    }
