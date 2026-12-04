"""Excel workbooks for teachers. Pure builders: data in, .xlsx bytes out.

Rows for students below the attendance requirement are filled red, and rows
within a few points of it amber, matching the app's colour bands.
"""

from __future__ import annotations

import io
from collections.abc import Iterable, Sequence
from datetime import datetime
from typing import Any
from uuid import UUID

from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill
from openpyxl.utils import get_column_letter
from openpyxl.worksheet.worksheet import Worksheet

from app.domain import (
    Assignment,
    AttendanceSource,
    AttendanceStatus,
    Classroom,
    PastSession,
    RosterRow,
    Session,
    StudentStats,
    SubmissionRow,
)

REQUIRED_PERCENT = 75.0
WARNING_PERCENT = 80.0

XLSX_MEDIA_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

_RED = PatternFill("solid", start_color="FFF4C7C3")
_AMBER = PatternFill("solid", start_color="FFFFE9B3")
_BOLD = Font(bold=True)


def safe_cell(value: str) -> str:
    """Stop spreadsheet formula injection from names typed by students."""
    return "'" + value if value[:1] in ("=", "+", "-", "@", "\t", "\r") else value


def band_fill(percent: float | None) -> PatternFill | None:
    if percent is None:
        return None
    if percent < REQUIRED_PERCENT:
        return _RED
    if percent < WARNING_PERCENT:
        return _AMBER
    return None


def marked_via(
    status: AttendanceStatus | None,
    source: AttendanceSource | None,
    relay_hop: int,
    relayed_by_name: str | None,
    correction_reason: str | None,
) -> str:
    if status is None or source is None:
        return ""
    if source is AttendanceSource.MANUAL_CORRECTION:
        return f"Manual: {correction_reason}" if correction_reason else "Manual"
    if relay_hop:
        return f"Relay via {relayed_by_name}" if relayed_by_name else "Relay"
    return "Direct"


def auth_label(method: str | None) -> str:
    """How the student unlocked the signing key, in words."""
    return {
        "biometric": "Fingerprint or face",
        "device_credential": "Screen lock",
        "none": "Not verified (dev build)",
    }.get(method or "", "")


def _utc(ts: datetime | None) -> str:
    return ts.strftime("%Y-%m-%d %H:%M UTC") if ts else ""


def _header(ws: Worksheet, titles: Sequence[str]) -> None:
    ws.append(list(titles))
    for cell in ws[1]:
        cell.font = _BOLD
    ws.freeze_panes = "A2"


def _fit_columns(ws: Worksheet) -> None:
    for i, column in enumerate(ws.columns, start=1):
        width = max((len(str(c.value)) for c in column if c.value is not None), default=8)
        ws.column_dimensions[get_column_letter(i)].width = min(max(width + 2, 8), 50)


def _fill_row(ws: Worksheet, fill: PatternFill | None) -> None:
    if fill is None:
        return
    for cell in ws[ws.max_row]:
        cell.fill = fill


def _summary_sheet(ws: Worksheet, students: Iterable[StudentStats]) -> None:
    ws.title = "Summary"
    _header(ws, ["Roll Number", "Name", "Classes Held", "Attended", "Attendance %", "Status"])
    for s in students:
        pct = s.stats.percent
        ws.append([
            safe_cell(s.roll_number or ""),
            safe_cell(s.full_name),
            s.stats.held,
            s.stats.attended,
            pct if pct is not None else "",
            _band_label(pct),
        ])  # fmt: skip
        _fill_row(ws, band_fill(pct))
    _fit_columns(ws)


def _band_label(pct: float | None) -> str:
    if pct is None:
        return "No classes yet"
    if pct < REQUIRED_PERCENT:
        return f"Below {REQUIRED_PERCENT:g}%"
    if pct < WARNING_PERCENT:
        return "Close to limit"
    return "OK"


def _to_bytes(wb: Workbook) -> bytes:
    out = io.BytesIO()
    wb.save(out)
    return out.getvalue()


def session_workbook(classroom: Classroom, session: Session, roster: Sequence[RosterRow]) -> bytes:
    wb = Workbook()
    ws = wb.active
    assert ws is not None
    ws.title = "Attendance"
    _header(ws, [
        "Classroom", "Session Start", "Roll Number", "Name", "Status", "Marked Via",
        "Median RSSI (dBm)", "Recorded At", "Verified With", "Attendance %",
    ])  # fmt: skip
    for r in roster:
        pct = r.stats.percent
        ws.append([
            safe_cell(classroom.name),
            _utc(session.started_at),
            safe_cell(r.roll_number or ""),
            safe_cell(r.full_name),
            (r.status or AttendanceStatus.ABSENT).value,
            safe_cell(marked_via(r.status, r.source, r.relay_hop, r.relayed_by_name,
                                 r.correction_reason)),
            r.median_rssi if r.median_rssi is not None else "",
            _utc(r.recorded_at),
            auth_label(r.auth_method),
            pct if pct is not None else "",
        ])  # fmt: skip
        _fill_row(ws, band_fill(pct))
    _fit_columns(ws)
    _summary_sheet(
        wb.create_sheet(),
        sorted(
            (StudentStats(r.student_id, r.full_name, r.roll_number, r.stats) for r in roster),
            key=lambda s: (s.stats.percent is None, s.stats.percent or 0.0),
        ),
    )
    return _to_bytes(wb)


def register_code(record: dict[str, Any] | None) -> str:
    """P present, A absent, M manual correction, R present through a relay."""
    if record is None:
        return "A"
    if record["source"] == AttendanceSource.MANUAL_CORRECTION.value:
        return "M"
    if record["status"] != AttendanceStatus.PRESENT.value:
        return "A"
    return "R" if record["relay_hop"] else "P"


def classroom_workbook(
    classroom: Classroom,
    students: Sequence[StudentStats],
    sessions: Sequence[PastSession],
    records: Iterable[dict[str, Any]],
    joined: dict[UUID, datetime],
) -> bytes:
    """Summary sheet plus a register of students by session, oldest session first."""
    wb = Workbook()
    ws = wb.active
    assert ws is not None
    _summary_sheet(ws, students)

    by_key = {(r["session_id"], r["student_id"]): r for r in records}
    ordered = sorted(sessions, key=lambda s: s.started_at)
    reg = wb.create_sheet("Register")
    _header(reg, ["Roll Number", "Name", *(_utc(s.started_at) for s in ordered), "%"])
    for st in sorted(students, key=lambda s: (s.roll_number or "", s.full_name)):
        since = joined.get(st.student_id)
        row: list[Any] = [safe_cell(st.roll_number or ""), safe_cell(st.full_name)]
        for s in ordered:
            record = by_key.get((s.id, st.student_id))
            if record is None and since is not None and s.started_at < since:
                row.append("")  # not enrolled yet, not counted
            else:
                row.append(register_code(record))
        row.append(st.stats.percent if st.stats.percent is not None else "")
        reg.append(row)
        _fill_row(reg, band_fill(st.stats.percent))
    reg.append([])
    reg.append(["P present, A absent, M manual correction, R present through a classmate relay"])
    _fit_columns(reg)
    wb.properties.title = safe_cell(f"{classroom.name} attendance")
    return _to_bytes(wb)


def assignment_workbook(assignment: Assignment, rows: Sequence[SubmissionRow]) -> bytes:
    """Who handed in, when, and their marks. One row per enrolled student."""
    wb = Workbook()
    ws = wb.active
    assert ws is not None
    ws.title = "Submissions"
    _header(ws, [
        "Roll Number", "Name", "Status", "Submitted At", "File", "Marks", "Out Of", "Feedback",
    ])  # fmt: skip
    for r in rows:
        s = r.submission
        late = s is not None and s.submitted_at > assignment.due_at
        ws.append([
            safe_cell(r.roll_number or ""),
            safe_cell(r.full_name),
            "Not submitted" if s is None else ("Late" if late else "On time"),
            _utc(s.submitted_at) if s else "",
            safe_cell(s.file.filename) if s else "",
            s.marks if s and s.marks is not None else "",
            assignment.max_marks,
            safe_cell(s.feedback) if s else "",
        ])  # fmt: skip
        _fill_row(ws, _RED if s is None else (_AMBER if late else None))
    _fit_columns(ws)
    wb.properties.title = safe_cell(assignment.title)
    return _to_bytes(wb)
