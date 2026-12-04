"""Evaluation runs: labelled check in attempts measured on real phones.

A student phone with the evaluation switch on posts one row per attempt,
accepted or rejected. Teachers download their classrooms' rows as CSV; admins
download all of them. Nothing here changes attendance.
"""

from __future__ import annotations

import csv
import io
from datetime import datetime
from typing import Annotated, Any

from fastapi import APIRouter, Depends, HTTPException, Response, status

from app.db import Database
from app.domain import Profile, Role
from app.schemas import EvaluationRunIn, EvaluationRunOut
from app.security import get_db, require_student, require_teacher_or_admin
from app.xlsx import safe_cell

router = APIRouter(prefix="/v1/evaluation", tags=["evaluation"])

Db = Annotated[Database, Depends(get_db)]

# The docs/evaluation/TEMPLATE.csv columns first, then the extra measurements.
CSV_COLUMNS = [
    "run_id", "timestamp_utc", "teacher_phone", "student_phone", "android_version",
    "room_label", "position_label", "expected", "median_rssi_dbm", "sample_count", "result",
    "discovery_ms", "completion_ms",
    "scan_to_packet_ms", "challenge_ms", "claim_ms", "via_relay", "auth_method", "app_build",
    "classroom", "session_alias", "rssi_threshold_dbm", "sample_window_seconds", "min_samples",
    "notes",
]  # fmt: skip


@router.post("/runs", response_model=EvaluationRunOut, status_code=status.HTTP_201_CREATED)
def add_run(
    body: EvaluationRunIn, student: Annotated[Profile, Depends(require_student)], db: Db
) -> EvaluationRunOut:
    session = db.get_session(body.session_id)
    if session is None or not db.is_enrolled(session.classroom_id, student.id):
        raise HTTPException(status.HTTP_404_NOT_FOUND, detail="session_not_found")
    run: dict[str, Any] = body.model_dump(exclude={"session_id"})
    if body.auth_method is not None:
        run["auth_method"] = body.auth_method.value
    return EvaluationRunOut(id=db.add_evaluation_run(session.id, student.id, run))


def _ms_between(start: datetime | None, end: datetime | None) -> int | str:
    if start is None or end is None:
        return ""
    return round((end - start).total_seconds() * 1000)


@router.get("/runs.csv")
def runs_csv(profile: Annotated[Profile, Depends(require_teacher_or_admin)], db: Db) -> Response:
    """Every run the caller may see, oldest first.

    discovery_ms spans two phone clocks (teacher advertising start to the
    student's first packet), so it carries their clock difference.
    scan_to_packet_ms is measured on the student phone alone.
    """
    rows = db.evaluation_runs(None if profile.role is Role.ADMIN else profile.id)
    buffer = io.StringIO()
    writer = csv.writer(buffer)
    writer.writerow(CSV_COLUMNS)
    for r in rows:
        writer.writerow([
            r["id"],
            r["created_at"].isoformat(),
            "",  # teacher phone: noted by the tester
            safe_cell(r["phone_model"] or ""),
            safe_cell(r["os_version"] or ""),
            safe_cell(r["room_label"]),
            r["position_label"],
            r["expected"],
            "" if r["median_rssi"] is None else r["median_rssi"],
            "" if r["sample_count"] is None else r["sample_count"],
            safe_cell(r["result"]),
            _ms_between(r["advertising_started_at"], r["first_packet_at"]),
            "" if r["completion_ms"] is None else r["completion_ms"],
            "" if r["scan_to_packet_ms"] is None else r["scan_to_packet_ms"],
            "" if r["challenge_ms"] is None else r["challenge_ms"],
            "" if r["claim_ms"] is None else r["claim_ms"],
            "true" if r["via_relay"] else "false",
            r["auth_method"] or "",
            safe_cell(r["app_build"] or ""),
            safe_cell(r["classroom_name"]),
            r["alias"],
            r["rssi_threshold_dbm"],
            r["sample_window_seconds"],
            r["min_samples"],
            safe_cell(r["notes"] or ""),
        ])  # fmt: skip
    db.audit("evaluation_exported", profile.id, "profile", profile.id, {"rows": len(rows)})
    return Response(
        buffer.getvalue(),
        media_type="text/csv",
        headers={"Content-Disposition": 'attachment; filename="evaluation_runs.csv"'},
    )
