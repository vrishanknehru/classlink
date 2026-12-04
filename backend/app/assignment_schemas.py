"""Request and response bodies for assignments."""

from __future__ import annotations

from uuid import UUID

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field

from app.domain import Assignment, AssignmentCounts, FileInfo, Submission, SubmissionRow

_MAX_BASE64 = 8_000_000  # a little over the file limit, so the size error is a clear one


class FileIn(BaseModel):
    filename: str = Field(min_length=1, max_length=255)
    data_base64: str = Field(max_length=_MAX_BASE64)


class AssignmentIn(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    title: str = Field(min_length=1, max_length=150)
    description: str = Field(default="", max_length=4000)
    due_at: AwareDatetime
    max_marks: int = Field(ge=1, le=1000)
    attachment: FileIn | None = None


class SubmissionIn(BaseModel):
    note: str = Field(default="", max_length=1000)
    file: FileIn


class GradeIn(BaseModel):
    marks: float = Field(ge=0, le=1000, allow_inf_nan=False)
    feedback: str = Field(default="", max_length=2000)
    # The version the teacher looked at, so a replaced file is not marked blind.
    submitted_at: AwareDatetime


class FileOut(BaseModel):
    filename: str
    size_bytes: int


class AssignmentOut(BaseModel):
    id: UUID
    classroom_id: UUID
    title: str
    description: str
    due_at: AwareDatetime
    max_marks: int
    attachment: FileOut | None


class AssignmentSummaryOut(AssignmentOut):
    enrolled: int
    submitted: int
    graded: int


class SubmissionOut(BaseModel):
    id: UUID
    note: str
    file: FileOut
    submitted_at: AwareDatetime
    late: bool
    marks: float | None
    feedback: str
    graded_at: AwareDatetime | None


class MyAssignmentOut(AssignmentOut):
    submission: SubmissionOut | None


class SubmissionRowOut(BaseModel):
    student_id: UUID
    full_name: str
    roll_number: str | None
    submission: SubmissionOut | None


def file_out(f: FileInfo) -> FileOut:
    return FileOut(filename=f.filename, size_bytes=f.size_bytes)


def assignment_out(a: Assignment) -> AssignmentOut:
    return AssignmentOut(
        id=a.id,
        classroom_id=a.classroom_id,
        title=a.title,
        description=a.description,
        due_at=a.due_at,
        max_marks=a.max_marks,
        attachment=file_out(a.attachment) if a.attachment else None,
    )


def summary_out(c: AssignmentCounts) -> AssignmentSummaryOut:
    return AssignmentSummaryOut(
        **assignment_out(c.assignment).model_dump(),
        enrolled=c.enrolled,
        submitted=c.submitted,
        graded=c.graded,
    )


def submission_out(s: Submission, assignment: Assignment) -> SubmissionOut:
    return SubmissionOut(
        id=s.id,
        note=s.note,
        file=file_out(s.file),
        submitted_at=s.submitted_at,
        late=s.submitted_at > assignment.due_at,
        marks=s.marks,
        feedback=s.feedback,
        graded_at=s.graded_at,
    )


def my_assignment_out(a: Assignment, s: Submission | None) -> MyAssignmentOut:
    return MyAssignmentOut(
        **assignment_out(a).model_dump(), submission=submission_out(s, a) if s else None
    )


def submission_row_out(r: SubmissionRow, assignment: Assignment) -> SubmissionRowOut:
    return SubmissionRowOut(
        student_id=r.student_id,
        full_name=r.full_name,
        roll_number=r.roll_number,
        submission=submission_out(r.submission, assignment) if r.submission else None,
    )
