"""Attendance percentages, history, and the Excel exports."""

from __future__ import annotations

import io
from collections.abc import Callable
from typing import Any

from openpyxl import load_workbook

from app import xlsx
from tests.conftest import Student, User, World


def _new_session(world: World) -> None:
    resp = world.client.post(
        "/v1/sessions", json={"classroom_id": world.classroom["id"]}, headers=world.teacher.headers
    )
    assert resp.status_code == 201, resp.text
    world.session = resp.json()


def _students(world: World) -> list[dict[str, Any]]:
    resp = world.client.get(
        f"/v1/classrooms/{world.classroom['id']}/students", headers=world.teacher.headers
    )
    assert resp.status_code == 200, resp.text
    return list(resp.json())


def _four_sessions_bob_misses_three(world: World, bob: Student) -> None:
    """Ada attends all four ended sessions; Bob attends only the first."""
    for i in range(4):
        if i > 0:
            _new_session(world)
        assert world.check_in().status_code == 200
        if i == 0:
            assert world.check_in_as(bob).status_code == 200
        world.end_session()


def _bob(world: World, new_user: Callable[..., User]) -> Student:
    return world.enroll(new_user, "bob@example.edu", "Bob", "1024160002")


def test_percent_counts_ended_sessions_only(world: World) -> None:
    assert world.check_in().status_code == 200
    (row,) = _students(world)
    assert (row["held"], row["attended"], row["pct"]) == (0, 0, None)  # still running

    world.end_session()
    (row,) = _students(world)
    assert (row["held"], row["attended"], row["pct"]) == (1, 1, 100.0)

    _new_session(world)
    world.end_session()
    (row,) = _students(world)
    assert (row["held"], row["attended"], row["pct"]) == (2, 1, 50.0)


def test_sessions_before_joining_do_not_count(world: World, new_user: Callable[..., User]) -> None:
    world.end_session()  # held before Bob joins
    bob = _bob(world, new_user)
    _new_session(world)
    assert world.check_in_as(bob).status_code == 200
    world.end_session()
    by_name = {r["full_name"]: r for r in _students(world)}
    assert (by_name["Bob"]["held"], by_name["Bob"]["attended"]) == (1, 1)
    assert by_name["Ada Lovelace"]["held"] == 2


def test_manual_present_counts_and_shows_in_history(world: World) -> None:
    world.end_session()
    corrected = world.client.post(
        f"/v1/sessions/{world.session['id']}/corrections",
        json={"student_id": str(world.student.id), "status": "present", "reason": "phone died"},
        headers=world.teacher.headers,
    )
    assert corrected.status_code == 200, corrected.text
    report = world.client.get(
        f"/v1/classrooms/{world.classroom['id']}/students/{world.student.id}",
        headers=world.teacher.headers,
    ).json()
    assert report["student"]["pct"] == 100.0
    (h,) = report["history"]
    assert (h["status"], h["source"], h["correction_reason"]) == (
        "present",
        "manual_correction",
        "phone died",
    )


def test_students_sorted_lowest_first_and_roster_carries_pct(
    world: World, new_user: Callable[..., User]
) -> None:
    bob = _bob(world, new_user)
    _four_sessions_bob_misses_three(world, bob)
    rows = _students(world)
    assert [(r["full_name"], r["pct"]) for r in rows] == [("Bob", 25.0), ("Ada Lovelace", 100.0)]

    roster = world.client.get(
        f"/v1/sessions/{world.session['id']}/roster", headers=world.teacher.headers
    ).json()
    assert {r["full_name"]: r["pct"] for r in roster} == {"Ada Lovelace": 100.0, "Bob": 25.0}


def test_past_sessions_list(world: World) -> None:
    assert world.check_in().status_code == 200
    world.end_session()
    _new_session(world)  # still running, not listed
    resp = world.client.get(
        f"/v1/classrooms/{world.classroom['id']}/sessions", headers=world.teacher.headers
    )
    (s,) = resp.json()
    assert (s["present"], s["enrolled"]) == (1, 1)


def test_other_teacher_gets_404(world: World, new_user: Callable[..., User]) -> None:
    other = new_user("other@example.edu", "Dr. Other")
    cid = world.classroom["id"]
    for path in (
        f"/v1/classrooms/{cid}/students",
        f"/v1/classrooms/{cid}/students/{world.student.id}",
        f"/v1/classrooms/{cid}/sessions",
        f"/v1/classrooms/{cid}/export.xlsx",
        f"/v1/sessions/{world.session['id']}/export.xlsx",
    ):
        assert world.client.get(path, headers=other.headers).status_code == 404, path


def test_students_cannot_use_teacher_reports(world: World) -> None:
    cid = world.classroom["id"]
    for path in (f"/v1/classrooms/{cid}/students", f"/v1/classrooms/{cid}/export.xlsx"):
        assert world.client.get(path, headers=world.student.headers).status_code == 403, path


def test_my_attendance_shows_only_my_records(world: World, new_user: Callable[..., User]) -> None:
    bob = _bob(world, new_user)
    _four_sessions_bob_misses_three(world, bob)
    mine = world.client.get("/v1/me/attendance", headers=bob.user.headers)
    assert mine.status_code == 200, mine.text
    (classroom,) = mine.json()
    assert (classroom["held"], classroom["attended"], classroom["pct"]) == (4, 1, 25.0)
    assert len(classroom["history"]) == 4
    assert {h["status"] for h in classroom["history"]} == {"present", "absent"}
    assert world.client.get("/v1/me/attendance", headers=world.teacher.headers).status_code == 403


def test_session_xlsx_has_both_sheets_and_red_rows(
    world: World, new_user: Callable[..., User]
) -> None:
    bob = _bob(world, new_user)
    _four_sessions_bob_misses_three(world, bob)
    resp = world.client.get(
        f"/v1/sessions/{world.session['id']}/export.xlsx", headers=world.teacher.headers
    )
    assert resp.status_code == 200, resp.text
    assert resp.headers["content-type"] == xlsx.XLSX_MEDIA_TYPE
    wb = load_workbook(io.BytesIO(resp.content))
    assert wb.sheetnames == ["Attendance", "Summary"]

    sheet = wb["Attendance"]
    header = [c.value for c in sheet[1]]
    assert header[:6] == [
        "Classroom",
        "Session Start",
        "Roll Number",
        "Name",
        "Status",
        "Marked Via",
    ]
    rows = {r[3].value: r for r in sheet.iter_rows(min_row=2)}
    assert rows["Ada Lovelace"][5].value == "Direct"
    assert rows["Bob"][4].value == "absent"
    assert rows["Bob"][0].fill.start_color.rgb == "FFF4C7C3"  # red: 25%
    assert rows["Ada Lovelace"][0].fill.fill_type is None

    summary = wb["Summary"]
    assert summary["B2"].value == "Bob"  # lowest first
    assert summary["E2"].value == 25.0


def test_classroom_xlsx_register(world: World, new_user: Callable[..., User]) -> None:
    bob = _bob(world, new_user)
    _four_sessions_bob_misses_three(world, bob)
    resp = world.client.get(
        f"/v1/classrooms/{world.classroom['id']}/export.xlsx", headers=world.teacher.headers
    )
    assert resp.status_code == 200, resp.text
    wb = load_workbook(io.BytesIO(resp.content))
    assert wb.sheetnames == ["Summary", "Register"]
    reg = wb["Register"]
    rows = {r[1].value: [c.value for c in r] for r in reg.iter_rows(min_row=2) if r[1].value}
    assert rows["Ada Lovelace"][2:6] == ["P", "P", "P", "P"]
    assert rows["Bob"][2:6] == ["P", "A", "A", "A"]
    assert rows["Bob"][6] == 25.0


def test_xlsx_cells_are_formula_safe() -> None:
    assert xlsx.safe_cell("=HYPERLINK(1)") == "'=HYPERLINK(1)"
    assert xlsx.safe_cell("Ada") == "Ada"


def test_marked_via_labels() -> None:
    from app.domain import AttendanceSource as Src
    from app.domain import AttendanceStatus as St

    assert xlsx.marked_via(None, None, 0, None, None) == ""
    assert xlsx.marked_via(St.PRESENT, Src.BLE_CLAIM, 0, None, None) == "Direct"
    assert xlsx.marked_via(St.PRESENT, Src.BLE_CLAIM, 1, "Ada", None) == "Relay via Ada"
    assert xlsx.marked_via(St.ABSENT, Src.MANUAL_CORRECTION, 0, None, "left") == "Manual: left"


def test_band_fill_thresholds() -> None:
    assert xlsx.band_fill(None) is None
    assert xlsx.band_fill(74.9) is not None and xlsx.band_fill(74.9) != xlsx.band_fill(75.0)
    assert xlsx.band_fill(79.9) is not None
    assert xlsx.band_fill(80.0) is None
