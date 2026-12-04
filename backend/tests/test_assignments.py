"""Assignments: creation, submission, late flags, grading, access control and export."""

from __future__ import annotations

import base64
import io
from collections.abc import Callable
from datetime import timedelta
from typing import Any

import psycopg
from openpyxl import load_workbook

from app.uploads import MAX_FILE_BYTES
from tests.conftest import User, World
from tests.test_rls import as_user

PDF = b"%PDF-1.4 pretend"


def _file(name: str = "work.pdf", data: bytes = PDF) -> dict[str, str]:
    return {"filename": name, "data_base64": base64.b64encode(data).decode()}


def _create(world: World, **overrides: Any) -> Any:
    body: dict[str, Any] = {
        "title": "Lab 1",
        "description": "Draw the use case diagram.",
        "due_at": (world.clock.now + timedelta(days=1)).isoformat(),
        "max_marks": 20,
    }
    body.update(overrides)
    return world.client.post(
        f"/v1/classrooms/{world.classroom['id']}/assignments",
        json=body,
        headers=world.teacher.headers,
    )


def _assignment(world: World, **overrides: Any) -> dict[str, Any]:
    resp = _create(world, **overrides)
    assert resp.status_code == 201, resp.text
    return dict(resp.json())


def _submit(world: World, assignment_id: str, user: User | None = None, **overrides: Any) -> Any:
    body: dict[str, Any] = {"note": "done", "file": _file()}
    body.update(overrides)
    return world.client.put(
        f"/v1/assignments/{assignment_id}/submission",
        json=body,
        headers=(user or world.student).headers,
    )


def _mine(world: World, user: User | None = None) -> Any:
    return world.client.get(
        f"/v1/classrooms/{world.classroom['id']}/my-assignments",
        headers=(user or world.student).headers,
    )


def _rows(world: World, assignment_id: str) -> list[dict[str, Any]]:
    resp = world.client.get(
        f"/v1/assignments/{assignment_id}/submissions", headers=world.teacher.headers
    )
    assert resp.status_code == 200, resp.text
    return list(resp.json())


def _grade(world: World, submission: dict[str, Any], marks: float, **overrides: Any) -> Any:
    body: dict[str, Any] = {
        "marks": marks,
        "feedback": "Good",
        "submitted_at": submission["submitted_at"],
    }
    body.update(overrides)
    return world.client.put(
        f"/v1/submissions/{submission['id']}/grade", json=body, headers=world.teacher.headers
    )


def test_teacher_creates_and_lists_with_counts(world: World) -> None:
    created = _assignment(world)
    assert created["title"] == "Lab 1"
    assert created["attachment"] is None
    assert _submit(world, created["id"]).status_code == 200

    resp = world.client.get(
        f"/v1/classrooms/{world.classroom['id']}/assignments", headers=world.teacher.headers
    )
    (row,) = resp.json()
    assert (row["enrolled"], row["submitted"], row["graded"]) == (1, 1, 0)


def test_due_date_must_be_in_the_future(world: World) -> None:
    resp = _create(world, due_at=(world.clock.now - timedelta(minutes=1)).isoformat())
    assert resp.status_code == 422
    assert resp.json()["detail"] == "due_date_in_past"


def test_attachment_downloads_for_teacher_and_enrolled_student(world: World) -> None:
    created = _assignment(world, attachment=_file("question.pdf", b"question"))
    assert created["attachment"] == {"filename": "question.pdf", "size_bytes": 8}
    for user in (world.teacher, world.student):
        resp = world.client.get(f"/v1/assignments/{created['id']}/file", headers=user.headers)
        assert resp.status_code == 200
        assert resp.content == b"question"
        assert resp.headers["content-disposition"].startswith("attachment;")
        assert resp.headers["x-content-type-options"] == "nosniff"


def test_missing_attachment_is_not_found(world: World) -> None:
    created = _assignment(world)
    resp = world.client.get(f"/v1/assignments/{created['id']}/file", headers=world.student.headers)
    assert resp.status_code == 404


def test_submission_on_time_then_late(world: World) -> None:
    created = _assignment(world)
    first = _submit(world, created["id"])
    assert first.status_code == 200, first.text
    assert first.json()["late"] is False

    world.clock.advance(2 * 24 * 3600)
    again = _submit(world, created["id"], file=_file("v2.pdf", b"second"))
    assert again.json()["late"] is True
    assert again.json()["id"] == first.json()["id"]
    (item,) = _mine(world).json()
    assert item["submission"]["file"] == {"filename": "v2.pdf", "size_bytes": 6}


def test_teacher_sees_every_enrolled_student(world: World, new_user: Callable[..., User]) -> None:
    world.enroll(new_user, "bob@example.edu", "Bob", "1024160002")
    created = _assignment(world)
    assert _submit(world, created["id"]).status_code == 200
    rows = _rows(world, created["id"])
    assert len(rows) == 2
    assert sum(r["submission"] is None for r in rows) == 1


def test_grading_shows_to_student_and_locks_resubmission(world: World) -> None:
    created = _assignment(world)
    submission = _submit(world, created["id"]).json()
    graded = _grade(world, submission, 17.5)
    assert graded.status_code == 200, graded.text

    (item,) = _mine(world).json()
    assert item["submission"]["marks"] == 17.5
    assert item["submission"]["feedback"] == "Good"
    locked = _submit(world, created["id"])
    assert locked.status_code == 409
    assert locked.json()["detail"] == "already_graded"
    assert _grade(world, submission, 18).status_code == 200  # a teacher can revise


def test_marks_cannot_exceed_the_maximum(world: World) -> None:
    created = _assignment(world)
    submission = _submit(world, created["id"]).json()
    resp = _grade(world, submission, 21)
    assert resp.status_code == 422
    assert resp.json()["detail"] == "marks_above_maximum"


def test_grading_a_replaced_file_is_refused(world: World) -> None:
    created = _assignment(world)
    old = _submit(world, created["id"]).json()
    world.clock.advance(60)
    assert _submit(world, created["id"], file=_file("v2.pdf")).status_code == 200
    resp = _grade(world, old, 10)
    assert resp.status_code == 409
    assert resp.json()["detail"] == "submission_changed"


def test_bad_uploads_are_refused(world: World) -> None:
    created = _assignment(world)
    cases = {
        "file_type_not_allowed": _file("virus.exe"),
        "file_empty": _file(data=b""),
        "file_too_large": _file(data=b"x" * (MAX_FILE_BYTES + 1)),
        "file_not_base64": {"filename": "a.pdf", "data_base64": "***"},
    }
    for reason, payload in cases.items():
        resp = _submit(world, created["id"], file=payload)
        assert resp.status_code == 422, reason
        assert resp.json()["detail"] == reason


def test_path_parts_are_stripped_from_file_names(world: World) -> None:
    created = _assignment(world)
    resp = _submit(world, created["id"], file=_file('../../etc/na"me.pdf'))
    assert resp.json()["file"]["filename"] == "name.pdf"


def test_oversized_request_body_is_refused(world: World) -> None:
    created = _assignment(world)
    resp = world.client.put(
        f"/v1/assignments/{created['id']}/submission",
        content=b"x" * (9 * 1024 * 1024),
        headers={**world.student.headers, "Content-Type": "application/json"},
    )
    assert resp.status_code == 413


def test_outsiders_get_nothing(world: World, new_user: Callable[..., User]) -> None:
    created = _assignment(world, attachment=_file())
    submission = _submit(world, created["id"]).json()
    stranger = new_user("eve@example.edu", "Eve", "1024160999")
    other_teacher = new_user("other@example.edu", "Other Teacher")
    get = world.client.get

    assert _mine(world, stranger).status_code == 404
    assert _submit(world, created["id"], user=stranger).status_code == 404
    for user in (stranger, other_teacher):
        for path in (
            f"/v1/assignments/{created['id']}/file",
            f"/v1/submissions/{submission['id']}/file",
        ):
            assert get(path, headers=user.headers).status_code == 404, path
    for path in (
        f"/v1/classrooms/{world.classroom['id']}/assignments",
        f"/v1/assignments/{created['id']}/submissions",
        f"/v1/assignments/{created['id']}/export.xlsx",
    ):
        assert get(path, headers=other_teacher.headers).status_code == 404, path
        assert get(path, headers=world.student.headers).status_code == 403, path


def test_a_classmate_cannot_download_my_submission(
    world: World, new_user: Callable[..., User]
) -> None:
    bob = world.enroll(new_user, "bob@example.edu", "Bob", "1024160002")
    created = _assignment(world)
    submission = _submit(world, created["id"]).json()
    path = f"/v1/submissions/{submission['id']}/file"
    assert world.client.get(path, headers=bob.user.headers).status_code == 404
    for user in (world.student, world.teacher):
        assert world.client.get(path, headers=user.headers).content == PDF


def test_export_lists_status_and_marks(world: World, new_user: Callable[..., User]) -> None:
    world.enroll(new_user, "bob@example.edu", "=Bob", "1024160002")
    created = _assignment(world)
    submission = _submit(world, created["id"]).json()
    assert _grade(world, submission, 15).status_code == 200

    resp = world.client.get(
        f"/v1/assignments/{created['id']}/export.xlsx", headers=world.teacher.headers
    )
    assert resp.status_code == 200
    sheet = load_workbook(io.BytesIO(resp.content)).active
    assert sheet is not None
    rows = {r[0]: r for r in sheet.iter_rows(min_row=2, values_only=True)}
    assert rows["1024160002"][1] == "'=Bob"
    assert rows["1024160002"][2] == "Not submitted"
    graded = next(r for roll, r in rows.items() if roll != "1024160002")
    assert graded[2] == "On time"
    assert graded[5] == 15


def test_clients_cannot_read_assignment_tables_directly(world: World, migrated_url: str) -> None:
    created = _assignment(world, attachment=_file())
    assert _submit(world, created["id"]).status_code == 200
    with as_user(migrated_url, world.student.id) as me:
        for table in ("assignments", "assignment_files", "submissions"):
            try:
                me.execute(f"select * from {table}")
            except psycopg.errors.InsufficientPrivilege:
                continue
            raise AssertionError(f"{table} is readable by clients")
