"""Attendance statistics and Excel exports.

Percentage policy: the denominator is the classroom's ended sessions that
started on or after the student joined, plus any earlier session the student
has a record for (for example, joining mid session and checking in). A
running session is not counted until it ends. Any present record counts
toward the numerator: direct, relayed through a classmate, or a teacher's
manual correction.
"""

from __future__ import annotations

from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Response, status

from app import xlsx
from app.api.sessions import owned_session
from app.db import Database
from app.domain import AttendanceStats, AttendanceStatus, Classroom, HistoryRow, Profile
from app.schemas import (
    MyClassroomAttendanceOut,
    PastSessionOut,
    StudentReportOut,
    StudentStatsOut,
    history_row_out,
    past_session_out,
    student_stats_out,
)
from app.security import get_db, require_student, require_teacher

router = APIRouter(prefix="/v1", tags=["reports"])

Db = Annotated[Database, Depends(get_db)]
Teacher = Annotated[Profile, Depends(require_teacher)]
Student = Annotated[Profile, Depends(require_student)]


def _owned_classroom(classroom_id: UUID, teacher: Profile, db: Database) -> Classroom:
    classroom = db.get_classroom(classroom_id)
    if classroom is None or classroom.teacher_id != teacher.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, detail="classroom_not_found")
    return classroom


def _stats(history: list[HistoryRow]) -> AttendanceStats:
    return AttendanceStats(
        held=len(history),
        attended=sum(1 for h in history if h.status is AttendanceStatus.PRESENT),
    )


@router.get("/classrooms/{classroom_id}/students", response_model=list[StudentStatsOut])
def classroom_students(classroom_id: UUID, teacher: Teacher, db: Db) -> list[StudentStatsOut]:
    """Every enrolled student's attendance, lowest percentage first."""
    classroom = _owned_classroom(classroom_id, teacher, db)
    return [student_stats_out(s) for s in db.classroom_stats(classroom.id)]


@router.get("/classrooms/{classroom_id}/students/{student_id}", response_model=StudentReportOut)
def classroom_student(
    classroom_id: UUID, student_id: UUID, teacher: Teacher, db: Db
) -> StudentReportOut:
    classroom = _owned_classroom(classroom_id, teacher, db)
    stats = db.classroom_stats(classroom.id)
    student = next((s for s in stats if s.student_id == student_id), None)
    if student is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, detail="student_not_enrolled")
    history = db.student_history(classroom.id, student_id)
    return StudentReportOut(
        student=student_stats_out(student), history=[history_row_out(h) for h in history]
    )


@router.get("/classrooms/{classroom_id}/sessions", response_model=list[PastSessionOut])
def classroom_sessions(classroom_id: UUID, teacher: Teacher, db: Db) -> list[PastSessionOut]:
    """Ended sessions, newest first."""
    classroom = _owned_classroom(classroom_id, teacher, db)
    return [past_session_out(s) for s in db.classroom_sessions(classroom.id)]


@router.get("/me/attendance", response_model=list[MyClassroomAttendanceOut])
def my_attendance(student: Student, db: Db) -> list[MyClassroomAttendanceOut]:
    """The signed in student's attendance in each of their classrooms. Nobody else's."""
    out = []
    for classroom in db.list_classrooms_for_student(student.id):
        history = db.student_history(classroom.id, student.id)
        stats = _stats(history)
        out.append(
            MyClassroomAttendanceOut(
                classroom_id=classroom.id,
                classroom_name=classroom.name,
                held=stats.held,
                attended=stats.attended,
                pct=stats.percent,
                history=[history_row_out(h) for h in history],
            )
        )
    return out


def _xlsx_response(content: bytes, filename: str) -> Response:
    return Response(
        content,
        media_type=xlsx.XLSX_MEDIA_TYPE,
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


@router.get("/sessions/{session_id}/export.xlsx")
def export_session_xlsx(session_id: UUID, teacher: Teacher, db: Db) -> Response:
    session = owned_session(session_id, teacher, db)
    classroom = db.get_classroom(session.classroom_id)
    assert classroom is not None
    content = xlsx.session_workbook(classroom, session, db.roster(session))
    db.audit("export_downloaded", teacher.id, "session", session.id, {"format": "xlsx"})
    return _xlsx_response(content, f"attendance_{session.started_at:%Y-%m-%d}_{session.alias}.xlsx")


@router.get("/classrooms/{classroom_id}/export.xlsx")
def export_classroom_xlsx(classroom_id: UUID, teacher: Teacher, db: Db) -> Response:
    classroom = _owned_classroom(classroom_id, teacher, db)
    content = xlsx.classroom_workbook(
        classroom,
        db.classroom_stats(classroom.id),
        db.classroom_sessions(classroom.id),
        db.attendance_matrix(classroom.id),
        db.enrollment_dates(classroom.id),
    )
    db.audit("export_downloaded", teacher.id, "classroom", classroom.id, {"format": "xlsx"})
    return _xlsx_response(content, f"attendance_{classroom.join_code}.xlsx")
