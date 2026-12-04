"""Request and response bodies for the HTTP API."""

from __future__ import annotations

from typing import Literal
from uuid import UUID

from pydantic import AwareDatetime, BaseModel, Field

from app.domain import (
    Attendance,
    AttendanceSource,
    AttendanceStats,
    AttendanceStatus,
    AuthMethod,
    HistoryRow,
    PastSession,
    Reason,
    Role,
    RosterRow,
    StudentStats,
)


class ProfileIn(BaseModel):
    full_name: str = Field(min_length=1, max_length=100)
    roll_number: str | None = Field(default=None, min_length=1, max_length=32)


class ProfileOut(BaseModel):
    id: UUID
    role: Role
    full_name: str
    roll_number: str | None
    email: str | None


class ClassroomIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)


class ClassroomOut(BaseModel):
    id: UUID
    name: str
    join_code: str


class JoinIn(BaseModel):
    join_code: str = Field(min_length=4, max_length=12)


class DeviceIn(BaseModel):
    """Public key is base64 SubjectPublicKeyInfo DER for an ECDSA P-256 key."""

    public_key: str = Field(min_length=1, max_length=512)
    label: str | None = Field(default=None, max_length=100)


class DeviceOut(BaseModel):
    id: UUID
    label: str | None


class SessionIn(BaseModel):
    classroom_id: UUID
    rssi_threshold_dbm: int = Field(default=-100, ge=-100, le=-30)
    sample_window_seconds: int = Field(default=4, ge=1, le=30)
    min_samples: int = Field(default=3, ge=1, le=50)


class SessionOut(BaseModel):
    id: UUID
    classroom_id: UUID
    alias: str
    rssi_threshold_dbm: int
    sample_window_seconds: int
    min_samples: int
    started_at: AwareDatetime
    ended_at: AwareDatetime | None


class TokenOut(BaseModel):
    token_hex: str
    epoch: int
    period_seconds: int
    expires_at: AwareDatetime


class RelayTokenOut(TokenOut):
    # Lets the phone keep relaying after the student leaves the app or signs
    # out. Valid only while the session runs and the student stays present.
    relay_grant: str


class ChallengeIn(BaseModel):
    token_hex: str = Field(min_length=2, max_length=64)


class ChallengeOut(BaseModel):
    nonce: UUID
    session_id: UUID
    rssi_threshold_dbm: int
    sample_window_seconds: int
    min_samples: int
    expires_at: AwareDatetime


class ClaimIn(BaseModel):
    nonce: UUID
    token_hex: str = Field(min_length=2, max_length=64)
    median_rssi: int = Field(ge=-127, le=0)
    sample_count: int = Field(ge=1, le=500)
    observed_at: AwareDatetime
    signature: str = Field(min_length=1, max_length=256)
    # Not part of the signed message: older app builds do not send it.
    auth_method: AuthMethod | None = None


class AttendanceOut(BaseModel):
    session_id: UUID
    student_id: UUID
    status: AttendanceStatus
    source: AttendanceSource
    median_rssi: int | None
    recorded_at: AwareDatetime
    relay_hop: int = 0
    relayed_by_name: str | None = None
    correction_reason: str | None = None
    auth_method: str | None = None


class ClaimOut(BaseModel):
    status: Literal["accepted"] = "accepted"
    duplicate_retry: bool = False
    attendance: AttendanceOut


class RejectionDetail(BaseModel):
    status: Literal["rejected"] = "rejected"
    reason: Reason


class StatsFields(BaseModel):
    """Ended sessions held since the student joined, how many they attended, and the
    percentage (null until a session has been held)."""

    held: int
    attended: int
    pct: float | None


class RosterRowOut(StatsFields):
    student_id: UUID
    full_name: str
    roll_number: str | None
    status: AttendanceStatus | None
    source: AttendanceSource | None
    median_rssi: int | None
    recorded_at: AwareDatetime | None
    relay_hop: int
    relayed_by_name: str | None
    correction_reason: str | None
    auth_method: str | None = None


class StudentStatsOut(StatsFields):
    student_id: UUID
    full_name: str
    roll_number: str | None


class HistoryRowOut(BaseModel):
    session_id: UUID
    started_at: AwareDatetime
    ended_at: AwareDatetime | None
    status: AttendanceStatus
    source: AttendanceSource | None
    median_rssi: int | None
    relay_hop: int
    relayed_by_name: str | None
    correction_reason: str | None
    auth_method: str | None = None


class StudentReportOut(BaseModel):
    student: StudentStatsOut
    history: list[HistoryRowOut]


class PastSessionOut(BaseModel):
    id: UUID
    started_at: AwareDatetime
    ended_at: AwareDatetime | None
    present: int
    enrolled: int


class MyClassroomAttendanceOut(StatsFields):
    classroom_id: UUID
    classroom_name: str
    history: list[HistoryRowOut]


class CorrectionIn(BaseModel):
    student_id: UUID
    status: AttendanceStatus
    reason: str = Field(min_length=5, max_length=500)


# --- converters from domain objects -------------------------------------------


def _stats(s: AttendanceStats) -> dict[str, object]:
    return {"held": s.held, "attended": s.attended, "pct": s.percent}


def attendance_out(a: Attendance, relayed_by_name: str | None = None) -> AttendanceOut:
    return AttendanceOut(
        session_id=a.session_id,
        student_id=a.student_id,
        status=a.status,
        source=a.source,
        median_rssi=a.median_rssi,
        recorded_at=a.created_at,
        relay_hop=a.relay_hop,
        relayed_by_name=relayed_by_name,
        correction_reason=a.correction_reason,
        auth_method=a.auth_method,
    )


def roster_row_out(r: RosterRow) -> RosterRowOut:
    return RosterRowOut(
        student_id=r.student_id,
        full_name=r.full_name,
        roll_number=r.roll_number,
        status=r.status,
        source=r.source,
        median_rssi=r.median_rssi,
        recorded_at=r.recorded_at,
        relay_hop=r.relay_hop,
        relayed_by_name=r.relayed_by_name,
        correction_reason=r.correction_reason,
        auth_method=r.auth_method,
        **_stats(r.stats),
    )


def student_stats_out(s: StudentStats) -> StudentStatsOut:
    return StudentStatsOut(
        student_id=s.student_id,
        full_name=s.full_name,
        roll_number=s.roll_number,
        **_stats(s.stats),
    )


def history_row_out(h: HistoryRow) -> HistoryRowOut:
    return HistoryRowOut(
        session_id=h.session_id,
        started_at=h.started_at,
        ended_at=h.ended_at,
        status=h.status,
        source=h.source,
        median_rssi=h.median_rssi,
        relay_hop=h.relay_hop,
        relayed_by_name=h.relayed_by_name,
        correction_reason=h.correction_reason,
        auth_method=h.auth_method,
    )


def past_session_out(p: PastSession) -> PastSessionOut:
    return PastSessionOut(
        id=p.id, started_at=p.started_at, ended_at=p.ended_at, present=p.present,
        enrolled=p.enrolled,
    )  # fmt: skip


# --- admin --------------------------------------------------------------------


class RoleIn(BaseModel):
    role: Literal[Role.TEACHER, Role.STUDENT]
    roll_number: str | None = Field(default=None, min_length=1, max_length=32)


class AuditEventOut(BaseModel):
    id: int
    action: str
    actor_id: UUID | None
    actor_name: str | None
    subject_type: str
    subject_id: str
    details: dict[str, object] | None
    created_at: AwareDatetime


# --- evaluation ---------------------------------------------------------------

Position = Literal["front", "middle", "back", "door", "corridor", "adjacent_room"]


class AdvertisingStartedOut(BaseModel):
    advertising_started_at: AwareDatetime


class EvaluationRunIn(BaseModel):
    """One labelled check in attempt, measured on the student phone."""

    session_id: UUID
    app_build: str | None = Field(default=None, max_length=64)
    phone_model: str | None = Field(default=None, max_length=100)
    os_version: str | None = Field(default=None, max_length=64)
    room_label: str = Field(min_length=1, max_length=64)
    position_label: Position
    expected: Literal["accept", "reject"]
    result: str = Field(min_length=1, max_length=64)
    scan_started_at: AwareDatetime
    first_packet_at: AwareDatetime | None = None
    scan_to_packet_ms: int | None = Field(default=None, ge=0, le=3_600_000)
    challenge_ms: int | None = Field(default=None, ge=0, le=3_600_000)
    claim_ms: int | None = Field(default=None, ge=0, le=3_600_000)
    completion_ms: int | None = Field(default=None, ge=0, le=3_600_000)
    median_rssi: int | None = Field(default=None, ge=-127, le=0)
    sample_count: int | None = Field(default=None, ge=0, le=500)
    via_relay: bool = False
    auth_method: AuthMethod | None = None
    notes: str | None = Field(default=None, max_length=500)


class EvaluationRunOut(BaseModel):
    id: UUID
