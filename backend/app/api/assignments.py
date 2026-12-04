"""Assignments: teachers set and mark work, enrolled students hand it in.

Anyone without a right to a classroom gets 404, so ids do not leak.
"""

from __future__ import annotations

from datetime import datetime
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Response, status

from app import xlsx
from app.assignment_schemas import (
    AssignmentIn,
    AssignmentOut,
    AssignmentSummaryOut,
    FileIn,
    GradeIn,
    MyAssignmentOut,
    SubmissionIn,
    SubmissionOut,
    SubmissionRowOut,
    assignment_out,
    my_assignment_out,
    submission_out,
    submission_row_out,
    summary_out,
)
from app.db import Database
from app.db_assignments import SubmissionLocked
from app.domain import Assignment, Classroom, Profile, Role, Submission
from app.security import current_profile, get_db, get_now, require_student, require_teacher
from app.uploads import Upload, UploadRejected, decode_upload, download_headers

router = APIRouter(prefix="/v1", tags=["assignments"])

Db = Annotated[Database, Depends(get_db)]
Teacher = Annotated[Profile, Depends(require_teacher)]
Student = Annotated[Profile, Depends(require_student)]
Member = Annotated[Profile, Depends(current_profile)]
Now = Annotated[datetime, Depends(get_now)]


def _not_found(what: str) -> HTTPException:
    return HTTPException(status.HTTP_404_NOT_FOUND, detail=f"{what}_not_found")


def _invalid(reason: str) -> HTTPException:
    return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, detail=reason)


def _owned_classroom(classroom_id: UUID, teacher: Profile, db: Database) -> Classroom:
    classroom = db.get_classroom(classroom_id)
    if classroom is None or classroom.teacher_id != teacher.id:
        raise _not_found("classroom")
    return classroom


def _can_see(assignment: Assignment, who: Profile, db: Database) -> bool:
    if who.role is Role.TEACHER:
        classroom = db.get_classroom(assignment.classroom_id)
        return classroom is not None and classroom.teacher_id == who.id
    return who.role is Role.STUDENT and db.is_enrolled(assignment.classroom_id, who.id)


def _visible_assignment(assignment_id: UUID, who: Profile, db: Database) -> Assignment:
    assignment = db.get_assignment(assignment_id)
    if assignment is None or not _can_see(assignment, who, db):
        raise _not_found("assignment")
    return assignment


def _visible_submission(
    submission_id: UUID, who: Profile, db: Database
) -> tuple[Submission, Assignment]:
    """The classroom's teacher, or the student who handed it in."""
    submission = db.get_submission(submission_id)
    assignment = db.get_assignment(submission.assignment_id) if submission else None
    if submission is None or assignment is None or not _can_see(assignment, who, db):
        raise _not_found("submission")
    if who.role is Role.STUDENT and submission.student_id != who.id:
        raise _not_found("submission")
    return submission, assignment


def _decode(file: FileIn) -> Upload:
    try:
        return decode_upload(file.filename, file.data_base64)
    except UploadRejected as exc:
        raise _invalid(exc.reason) from None


def _download(upload: Upload | None) -> Response:
    if upload is None:
        raise _not_found("file")
    return Response(
        upload.data,
        media_type="application/octet-stream",
        headers=download_headers(upload.filename),
    )


@router.post(
    "/classrooms/{classroom_id}/assignments",
    response_model=AssignmentOut,
    status_code=status.HTTP_201_CREATED,
)
def create_assignment(
    classroom_id: UUID, body: AssignmentIn, teacher: Teacher, db: Db, now: Now
) -> AssignmentOut:
    classroom = _owned_classroom(classroom_id, teacher, db)
    if body.due_at <= now:
        raise _invalid("due_date_in_past")
    created = db.create_assignment(
        classroom.id,
        teacher.id,
        title=body.title,
        description=body.description,
        due_at=body.due_at,
        max_marks=body.max_marks,
        attachment=_decode(body.attachment) if body.attachment else None,
    )
    return assignment_out(created)


@router.get("/classrooms/{classroom_id}/assignments", response_model=list[AssignmentSummaryOut])
def list_assignments(classroom_id: UUID, teacher: Teacher, db: Db) -> list[AssignmentSummaryOut]:
    classroom = _owned_classroom(classroom_id, teacher, db)
    return [summary_out(c) for c in db.assignment_counts(classroom.id)]


@router.get("/classrooms/{classroom_id}/my-assignments", response_model=list[MyAssignmentOut])
def my_assignments(classroom_id: UUID, student: Student, db: Db) -> list[MyAssignmentOut]:
    if not db.is_enrolled(classroom_id, student.id):
        raise _not_found("classroom")
    mine = db.student_submissions(classroom_id, student.id)
    return [my_assignment_out(a, mine.get(a.id)) for a in db.classroom_assignments(classroom_id)]


@router.get("/assignments/{assignment_id}/file")
def assignment_file(assignment_id: UUID, who: Member, db: Db) -> Response:
    assignment = _visible_assignment(assignment_id, who, db)
    return _download(db.assignment_file(assignment.id))


@router.put("/assignments/{assignment_id}/submission", response_model=SubmissionOut)
def submit(
    assignment_id: UUID, body: SubmissionIn, student: Student, db: Db, now: Now
) -> SubmissionOut:
    """Hand in, or replace an unmarked submission. Late work is accepted and flagged."""
    assignment = _visible_assignment(assignment_id, student, db)
    try:
        saved = db.save_submission(
            assignment.id, student.id, note=body.note.strip(), upload=_decode(body.file),
            submitted_at=now,
        )  # fmt: skip
    except SubmissionLocked:
        raise HTTPException(status.HTTP_409_CONFLICT, detail="already_graded") from None
    return submission_out(saved, assignment)


@router.get("/assignments/{assignment_id}/submissions", response_model=list[SubmissionRowOut])
def list_submissions(assignment_id: UUID, teacher: Teacher, db: Db) -> list[SubmissionRowOut]:
    assignment = _visible_assignment(assignment_id, teacher, db)
    return [submission_row_out(r, assignment) for r in db.submission_rows(assignment)]


@router.get("/submissions/{submission_id}/file")
def submission_file(submission_id: UUID, who: Member, db: Db) -> Response:
    submission, _ = _visible_submission(submission_id, who, db)
    return _download(db.submission_file(submission.id))


@router.put("/submissions/{submission_id}/grade", response_model=SubmissionOut)
def grade(submission_id: UUID, body: GradeIn, teacher: Teacher, db: Db, now: Now) -> SubmissionOut:
    submission, assignment = _visible_submission(submission_id, teacher, db)
    if body.marks > assignment.max_marks:
        raise _invalid("marks_above_maximum")
    graded = db.grade_submission(
        submission.id, teacher.id, marks=body.marks, feedback=body.feedback.strip(),
        seen_submitted_at=body.submitted_at, graded_at=now,
    )  # fmt: skip
    if graded is None:
        raise HTTPException(status.HTTP_409_CONFLICT, detail="submission_changed")
    return submission_out(graded, assignment)


@router.get("/assignments/{assignment_id}/export.xlsx")
def export_assignment(assignment_id: UUID, teacher: Teacher, db: Db) -> Response:
    assignment = _visible_assignment(assignment_id, teacher, db)
    content = xlsx.assignment_workbook(assignment, db.submission_rows(assignment))
    db.audit("export_downloaded", teacher.id, "assignment", assignment.id, {"format": "xlsx"})
    return Response(
        content,
        media_type=xlsx.XLSX_MEDIA_TYPE,
        headers=download_headers(f"assignment_{assignment.due_at:%Y-%m-%d}.xlsx"),
    )
