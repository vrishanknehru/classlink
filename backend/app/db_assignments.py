"""Assignment and submission queries, mixed into `Database`.

List queries never select file bytes.
"""

from __future__ import annotations

from contextlib import AbstractContextManager
from datetime import datetime
from typing import Any
from uuid import UUID

import psycopg

from app.db_audit import write_audit
from app.domain import Assignment, AssignmentCounts, FileInfo, Submission, SubmissionRow
from app.uploads import Upload

Row = dict[str, Any]

_ASSIGNMENTS = (
    "select a.*, f.filename as attachment_name, f.size_bytes as attachment_size "
    "from assignments a left join assignment_files f on f.assignment_id = a.id "
)

_SUBMISSION_COLUMNS = (
    "id, assignment_id, student_id, note, filename, size_bytes, submitted_at, "
    "marks, feedback, graded_at"
)


class SubmissionLocked(Exception):
    """The submission has been marked, so it can no longer be replaced."""


def _assignment(r: Row) -> Assignment:
    attachment = (
        FileInfo(r["attachment_name"], r["attachment_size"]) if r["attachment_name"] else None
    )
    return Assignment(
        r["id"], r["classroom_id"], r["title"], r["description"], r["due_at"],
        r["max_marks"], r["created_at"], attachment,
    )  # fmt: skip


def _submission(r: Row) -> Submission:
    return Submission(
        r["id"], r["assignment_id"], r["student_id"], r["note"],
        FileInfo(r["filename"], r["size_bytes"]), r["submitted_at"],
        float(r["marks"]) if r["marks"] is not None else None,
        r["feedback"], r["graded_at"],
    )  # fmt: skip


class AssignmentQueries:
    def _conn(self) -> AbstractContextManager[psycopg.Connection[Row]]:
        raise NotImplementedError  # provided by Database

    def create_assignment(
        self, classroom_id: UUID, teacher_id: UUID, *, title: str, description: str,
        due_at: datetime, max_marks: int, attachment: Upload | None,
    ) -> Assignment:  # fmt: skip
        with self._conn() as conn, conn.transaction():
            row = conn.execute(
                "insert into assignments (classroom_id, title, description, due_at, max_marks) "
                "values (%s, %s, %s, %s, %s) returning id",
                (classroom_id, title, description, due_at, max_marks),
            ).fetchone()
            assert row is not None
            if attachment is not None:
                conn.execute(
                    "insert into assignment_files (assignment_id, filename, size_bytes, data) "
                    "values (%s, %s, %s, %s)",
                    (row["id"], attachment.filename, len(attachment.data), attachment.data),
                )
            write_audit(conn, "assignment_created", teacher_id, "assignment", row["id"],
                        {"classroom_id": classroom_id, "title": title})  # fmt: skip
        created = self.get_assignment(row["id"])
        assert created is not None
        return created

    def get_assignment(self, assignment_id: UUID) -> Assignment | None:
        with self._conn() as conn:
            row = conn.execute(_ASSIGNMENTS + "where a.id = %s", (assignment_id,)).fetchone()
        return _assignment(row) if row else None

    def classroom_assignments(self, classroom_id: UUID) -> list[Assignment]:
        """Latest deadline first."""
        with self._conn() as conn:
            rows = conn.execute(
                _ASSIGNMENTS + "where a.classroom_id = %s order by a.due_at desc, a.id",
                (classroom_id,),
            ).fetchall()
        return [_assignment(r) for r in rows]

    def assignment_counts(self, classroom_id: UUID) -> list[AssignmentCounts]:
        assignments = self.classroom_assignments(classroom_id)
        with self._conn() as conn:
            enrolled = conn.execute(
                "select count(*) as n from enrollments where classroom_id = %s", (classroom_id,)
            ).fetchone()
            rows = conn.execute(
                "select s.assignment_id, count(*) as submitted, count(s.graded_at) as graded "
                "from submissions s join assignments a on a.id = s.assignment_id "
                "where a.classroom_id = %s group by s.assignment_id",
                (classroom_id,),
            ).fetchall()
        assert enrolled is not None
        by_id = {r["assignment_id"]: r for r in rows}
        return [
            AssignmentCounts(
                a,
                enrolled["n"],
                by_id.get(a.id, {}).get("submitted", 0),
                by_id.get(a.id, {}).get("graded", 0),
            )
            for a in assignments
        ]

    def assignment_file(self, assignment_id: UUID) -> Upload | None:
        with self._conn() as conn:
            row = conn.execute(
                "select filename, data from assignment_files where assignment_id = %s",
                (assignment_id,),
            ).fetchone()
        return Upload(row["filename"], bytes(row["data"])) if row else None

    def save_submission(
        self, assignment_id: UUID, student_id: UUID, *, note: str, upload: Upload,
        submitted_at: datetime,
    ) -> Submission:  # fmt: skip
        """Insert, or replace an unmarked submission, in one statement."""
        with self._conn() as conn, conn.transaction():
            row = conn.execute(
                "insert into submissions "
                "(assignment_id, student_id, note, filename, size_bytes, data, submitted_at) "
                "values (%s, %s, %s, %s, %s, %s, %s) "
                "on conflict (assignment_id, student_id) do update set "
                "note = excluded.note, filename = excluded.filename, "
                "size_bytes = excluded.size_bytes, data = excluded.data, "
                "submitted_at = excluded.submitted_at "
                "where submissions.graded_at is null "
                f"returning {_SUBMISSION_COLUMNS}",
                (assignment_id, student_id, note, upload.filename, len(upload.data),
                 upload.data, submitted_at),
            ).fetchone()  # fmt: skip
            if row is None:
                raise SubmissionLocked
            write_audit(conn, "submission_received", student_id, "assignment", assignment_id,
                        {"submission_id": row["id"], "size_bytes": len(upload.data)})  # fmt: skip
        return _submission(row)

    def get_submission(self, submission_id: UUID) -> Submission | None:
        with self._conn() as conn:
            row = conn.execute(
                f"select {_SUBMISSION_COLUMNS} from submissions where id = %s", (submission_id,)
            ).fetchone()
        return _submission(row) if row else None

    def submission_file(self, submission_id: UUID) -> Upload | None:
        with self._conn() as conn:
            row = conn.execute(
                "select filename, data from submissions where id = %s", (submission_id,)
            ).fetchone()
        return Upload(row["filename"], bytes(row["data"])) if row else None

    def student_submissions(self, classroom_id: UUID, student_id: UUID) -> dict[UUID, Submission]:
        """The student's submissions in one classroom, keyed by assignment."""
        with self._conn() as conn:
            rows = conn.execute(
                f"select {_SUBMISSION_COLUMNS} from submissions where student_id = %s "
                "and assignment_id in (select id from assignments where classroom_id = %s)",
                (student_id, classroom_id),
            ).fetchall()
        return {r["assignment_id"]: _submission(r) for r in rows}

    def submission_rows(self, assignment: Assignment) -> list[SubmissionRow]:
        """Every enrolled student, by roll number, with their submission if any."""
        with self._conn() as conn:
            found = conn.execute(
                "select p.id as pid, p.full_name, p.roll_number, s.id, s.assignment_id, "
                "s.student_id, s.note, s.filename, s.size_bytes, s.submitted_at, s.marks, "
                "s.feedback, s.graded_at "
                "from enrollments e join profiles p on p.id = e.student_id "
                "left join submissions s on s.assignment_id = %s and s.student_id = p.id "
                "where e.classroom_id = %s order by p.roll_number, p.full_name",
                (assignment.id, assignment.classroom_id),
            ).fetchall()
        return [
            SubmissionRow(
                r["pid"], r["full_name"], r["roll_number"], _submission(r) if r["id"] else None
            )
            for r in found
        ]

    def grade_submission(
        self, submission_id: UUID, teacher_id: UUID, *, marks: float, feedback: str,
        seen_submitted_at: datetime, graded_at: datetime,
    ) -> Submission | None:  # fmt: skip
        """None when the student replaced the file after the teacher loaded it."""
        with self._conn() as conn, conn.transaction():
            row = conn.execute(
                "update submissions set marks = %s, feedback = %s, graded_at = %s, "
                "graded_by = %s where id = %s and submitted_at = %s "
                f"returning {_SUBMISSION_COLUMNS}",
                (marks, feedback, graded_at, teacher_id, submission_id, seen_submitted_at),
            ).fetchone()
            if row is None:
                return None
            details = {"submission_id": submission_id, "marks": marks}
            write_audit(conn, "submission_graded", teacher_id, "assignment",
                        row["assignment_id"], details)  # fmt: skip
        return _submission(row)
