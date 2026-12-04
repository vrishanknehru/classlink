"""Postgres access for the ClassLink backend (Supabase Postgres in production).

The backend connects with a privileged role, so every authorization decision
is made in the API layer. Row level security (see migrations) protects the
same tables against direct client access.
"""

from __future__ import annotations

import json
import secrets
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import datetime
from typing import Any
from uuid import UUID

import psycopg
from psycopg import errors
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from psycopg_pool import ConnectionPool

from app.domain import (
    Attendance,
    AttendanceSource,
    AttendanceStats,
    AttendanceStatus,
    Challenge,
    Classroom,
    Device,
    HistoryRow,
    PastSession,
    Profile,
    Role,
    RosterRow,
    Session,
    StudentStats,
)

Row = dict[str, Any]

_JOIN_CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no 0/O/1/I


class ActiveSessionExists(Exception):
    """The classroom already has a live session."""


class NonceAlreadyUsed(Exception):
    """The challenge was consumed by a different claim."""


class DuplicateAttendance(Exception):
    """The student already has a record for this session."""


def _profile(r: Row) -> Profile:
    return Profile(r["id"], Role(r["role"]), r["full_name"], r["roll_number"], r["email"])


def _classroom(r: Row) -> Classroom:
    return Classroom(r["id"], r["teacher_id"], r["name"], r["join_code"])


def _session(r: Row) -> Session:
    return Session(
        r["id"],
        r["classroom_id"],
        r["alias"],
        r["rssi_threshold_dbm"],
        r["sample_window_seconds"],
        r["min_samples"],
        r["started_at"],
        r["ended_at"],
    )


def _challenge(r: Row) -> Challenge:
    return Challenge(
        r["id"], r["session_id"], r["student_id"], r["token_hex"],
        r["issued_at"], r["expires_at"], r["used_at"],
    )  # fmt: skip


def _attendance(r: Row) -> Attendance:
    return Attendance(
        r["id"],
        r["session_id"],
        r["student_id"],
        AttendanceStatus(r["status"]),
        AttendanceSource(r["source"]),
        r["median_rssi"],
        r["sample_count"],
        r["observed_at"],
        r["device_id"],
        r["challenge_id"],
        r["created_at"],
        r["corrected_by"],
        r["correction_reason"],
        r["relay_hop"],
        r["relayed_by"],
        r["relay_ref"],
        r.get("auth_method"),
    )


# Per enrolled student: ended sessions held since they joined (plus any earlier
# one they have a record for, such as joining mid session and checking in), and
# how many of those they were present for. Running sessions do not count yet.
_STATS_CTE = (
    "with held as ("
    " select e.student_id, s.id as session_id"
    " from enrollments e join sessions s on s.classroom_id = e.classroom_id"
    " where e.classroom_id = %(classroom_id)s and s.ended_at is not null"
    " and (s.started_at >= e.joined_at or exists (select 1 from attendance x"
    " where x.session_id = s.id and x.student_id = e.student_id))"
    "), stats as ("
    " select h.student_id, count(*) as held,"
    " count(*) filter (where a.status = 'present') as attended"
    " from held h left join attendance a"
    " on a.session_id = h.session_id and a.student_id = h.student_id"
    " group by h.student_id"
    ") "
)


def _stats(r: Row) -> AttendanceStats:
    return AttendanceStats(int(r["held"] or 0), int(r["attended"] or 0))


def _audit(
    conn: psycopg.Connection[Row],
    action: str,
    actor_id: UUID | None,
    subject_type: str,
    subject_id: object,
    details: dict[str, Any] | None = None,
) -> None:
    conn.execute(
        "insert into audit_events (actor_id, action, subject_type, subject_id, details) "
        "values (%s, %s, %s, %s, %s)",
        (actor_id, action, subject_type, str(subject_id), Jsonb(details or {}, dumps=_dumps)),
    )


def _dumps(value: object) -> str:
    return json.dumps(value, default=str)


class Database:
    def __init__(self, database_url: str, *, max_size: int = 10) -> None:
        self._pool: ConnectionPool[psycopg.Connection[Row]] = ConnectionPool(
            database_url,
            min_size=1,
            max_size=max_size,
            kwargs={"row_factory": dict_row, "autocommit": True},
            open=False,
        )

    def open(self) -> None:
        self._pool.open(wait=True, timeout=15)

    def close(self) -> None:
        self._pool.close()

    @contextmanager
    def _conn(self) -> Iterator[psycopg.Connection[Row]]:
        with self._pool.connection() as conn:
            yield conn

    def ping(self) -> bool:
        with self._conn() as conn:
            return conn.execute("select 1 as ok").fetchone() == {"ok": 1}

    # --- profiles -------------------------------------------------------
    def get_profile(self, user_id: UUID) -> Profile | None:
        with self._conn() as conn:
            row = conn.execute("select * from profiles where id = %s", (user_id,)).fetchone()
        return _profile(row) if row else None

    def create_profile(self, profile: Profile) -> Profile:
        with self._conn() as conn:
            conn.execute(
                "insert into profiles (id, role, full_name, roll_number, email) "
                "values (%s, %s, %s, %s, %s) on conflict (id) do nothing",
                (profile.id, profile.role.value, profile.full_name, profile.roll_number,
                 profile.email),
            )  # fmt: skip
        stored = self.get_profile(profile.id)
        assert stored is not None
        return stored

    def search_profiles(self, query: str | None, limit: int = 50) -> list[Profile]:
        """Profiles whose name, email or roll number contains `query`, by name."""
        pattern = f"%{query.strip()}%" if query and query.strip() else "%"
        with self._conn() as conn:
            rows = conn.execute(
                "select * from profiles where full_name ilike %(p)s or email ilike %(p)s "
                "or coalesce(roll_number, '') ilike %(p)s order by full_name limit %(n)s",
                {"p": pattern, "n": limit},
            ).fetchall()
        return [_profile(r) for r in rows]

    def set_role(
        self, user_id: UUID, role: Role, roll_number: str | None, actor_id: UUID | None
    ) -> Profile | None:
        """Change a profile's role and audit it. Returns None if there is no profile.

        The roll number is replaced only when one is given. A student must have
        one; the database check rejects a student without it.
        """
        with self._conn() as conn, conn.transaction():
            before = conn.execute(
                "select role from profiles where id = %s for update", (user_id,)
            ).fetchone()
            if before is None:
                return None
            row = conn.execute(
                "update profiles set role = %s, roll_number = coalesce(%s, roll_number) "
                "where id = %s returning *",
                (role.value, roll_number, user_id),
            ).fetchone()
            assert row is not None
            if before["role"] != role.value:
                _audit(conn, "role_changed", actor_id, "profile", user_id,
                       {"from": before["role"], "to": role.value})  # fmt: skip
        return _profile(row)

    def recent_audit(self, limit: int = 100) -> list[Row]:
        """Newest audit events first, with the actor's name."""
        with self._conn() as conn:
            return conn.execute(
                "select e.id, e.action, e.actor_id, p.full_name as actor_name, "
                "e.subject_type, e.subject_id, e.details, e.created_at "
                "from audit_events e left join profiles p on p.id = e.actor_id "
                "order by e.id desc limit %s",
                (limit,),
            ).fetchall()

    # --- classrooms and enrollment ----------------------------------------
    def create_classroom(self, teacher_id: UUID, name: str) -> Classroom:
        with self._conn() as conn:
            for _ in range(10):
                code = "".join(secrets.choice(_JOIN_CODE_ALPHABET) for _ in range(6))
                try:
                    with conn.transaction():
                        row = conn.execute(
                            "insert into classrooms (teacher_id, name, join_code) "
                            "values (%s, %s, %s) returning *",
                            (teacher_id, name, code),
                        ).fetchone()
                        assert row is not None
                        _audit(conn, "classroom_created", teacher_id, "classroom", row["id"])
                        return _classroom(row)
                except errors.UniqueViolation:
                    continue
        raise RuntimeError("could not allocate a unique join code")

    def get_classroom(self, classroom_id: UUID) -> Classroom | None:
        with self._conn() as conn:
            row = conn.execute("select * from classrooms where id = %s", (classroom_id,)).fetchone()
        return _classroom(row) if row else None

    def classroom_by_join_code(self, code: str) -> Classroom | None:
        with self._conn() as conn:
            row = conn.execute(
                "select * from classrooms where join_code = %s", (code.upper(),)
            ).fetchone()
        return _classroom(row) if row else None

    def list_classrooms_for_teacher(self, teacher_id: UUID) -> list[Classroom]:
        with self._conn() as conn:
            rows = conn.execute(
                "select * from classrooms where teacher_id = %s order by created_at", (teacher_id,)
            ).fetchall()
        return [_classroom(r) for r in rows]

    def list_classrooms_for_student(self, student_id: UUID) -> list[Classroom]:
        with self._conn() as conn:
            rows = conn.execute(
                "select c.* from classrooms c join enrollments e on e.classroom_id = c.id "
                "where e.student_id = %s order by e.joined_at",
                (student_id,),
            ).fetchall()
        return [_classroom(r) for r in rows]

    def enroll(self, classroom_id: UUID, student_id: UUID) -> bool:
        with self._conn() as conn:
            cur = conn.execute(
                "insert into enrollments (classroom_id, student_id) values (%s, %s) "
                "on conflict do nothing",
                (classroom_id, student_id),
            )
            return cur.rowcount == 1

    def is_enrolled(self, classroom_id: UUID, student_id: UUID) -> bool:
        with self._conn() as conn:
            row = conn.execute(
                "select 1 from enrollments where classroom_id = %s and student_id = %s",
                (classroom_id, student_id),
            ).fetchone()
        return row is not None

    # --- devices ----------------------------------------------------------
    def bind_device(self, student_id: UUID, public_key: str, label: str | None) -> Device:
        """Bind a new device key. Any earlier active key is revoked in the same transaction."""
        with self._conn() as conn, conn.transaction():
            revoked = conn.execute(
                "update devices set revoked_at = now() "
                "where student_id = %s and revoked_at is null",
                (student_id,),
            ).rowcount
            row = conn.execute(
                "insert into devices (student_id, public_key, label) values (%s, %s, %s) "
                "returning *",
                (student_id, public_key, label),
            ).fetchone()
            assert row is not None
            _audit(conn, "device_bound", student_id, "device", row["id"],
                   {"replaced_previous": revoked > 0})  # fmt: skip
        return Device(row["id"], row["student_id"], row["public_key"], row["label"])

    def active_device(self, student_id: UUID) -> Device | None:
        with self._conn() as conn:
            row = conn.execute(
                "select * from devices where student_id = %s and revoked_at is null", (student_id,)
            ).fetchone()
        return (
            Device(row["id"], row["student_id"], row["public_key"], row["label"]) if row else None
        )

    # --- sessions ---------------------------------------------------------
    def create_session(
        self,
        classroom_id: UUID,
        actor_id: UUID,
        *,
        rssi_threshold_dbm: int,
        sample_window_seconds: int,
        min_samples: int,
    ) -> Session:
        with self._conn() as conn:
            for _ in range(10):
                alias = secrets.token_hex(4)
                try:
                    with conn.transaction():
                        row = conn.execute(
                            "insert into sessions (classroom_id, alias, rssi_threshold_dbm, "
                            "sample_window_seconds, min_samples) values (%s, %s, %s, %s, %s) "
                            "returning *",
                            (classroom_id, alias, rssi_threshold_dbm, sample_window_seconds,
                             min_samples),
                        ).fetchone()  # fmt: skip
                        assert row is not None
                        _audit(conn, "session_started", actor_id, "session", row["id"],
                               {"rssi_threshold_dbm": rssi_threshold_dbm})  # fmt: skip
                        return _session(row)
                except errors.UniqueViolation as exc:
                    if exc.diag.constraint_name == "sessions_one_active_per_classroom":
                        raise ActiveSessionExists from exc
                    continue  # alias collision, pick another
        raise RuntimeError("could not allocate a unique session alias")

    def get_session(self, session_id: UUID) -> Session | None:
        with self._conn() as conn:
            row = conn.execute("select * from sessions where id = %s", (session_id,)).fetchone()
        return _session(row) if row else None

    def active_session_by_alias(self, alias: str) -> Session | None:
        with self._conn() as conn:
            row = conn.execute(
                "select * from sessions where alias = %s and ended_at is null", (alias,)
            ).fetchone()
        return _session(row) if row else None

    def active_session_for_classroom(self, classroom_id: UUID) -> Session | None:
        with self._conn() as conn:
            row = conn.execute(
                "select * from sessions where classroom_id = %s and ended_at is null",
                (classroom_id,),
            ).fetchone()
        return _session(row) if row else None

    def end_session(self, session_id: UUID, actor_id: UUID) -> Session | None:
        with self._conn() as conn, conn.transaction():
            row = conn.execute(
                "update sessions set ended_at = now() where id = %s and ended_at is null "
                "returning *",
                (session_id,),
            ).fetchone()
            if row is None:
                return None
            _audit(conn, "session_ended", actor_id, "session", session_id)
        return _session(row)

    def mark_advertising_started(self, session_id: UUID, at: datetime) -> datetime:
        """Record the first time the teacher phone advertised. Later reports are ignored."""
        with self._conn() as conn:
            row = conn.execute(
                "update sessions set advertising_started_at = "
                "coalesce(advertising_started_at, %s) where id = %s "
                "returning advertising_started_at",
                (at, session_id),
            ).fetchone()
        assert row is not None
        started: datetime = row["advertising_started_at"]
        return started

    # --- evaluation -------------------------------------------------------
    def add_evaluation_run(self, session_id: UUID, student_id: UUID, run: dict[str, Any]) -> UUID:
        columns = list(run)
        with self._conn() as conn:
            row = conn.execute(
                "insert into evaluation_runs (session_id, student_id, "
                + ", ".join(columns)
                + ") values (%s, %s"
                + ", %s" * len(columns)
                + ") returning id",
                (session_id, student_id, *run.values()),
            ).fetchone()
        assert row is not None
        run_id: UUID = row["id"]
        return run_id

    def evaluation_runs(self, teacher_id: UUID | None) -> list[Row]:
        """Runs with their session's policy, oldest first. Only the teacher's own
        classrooms when `teacher_id` is given (admins pass None for all)."""
        with self._conn() as conn:
            return conn.execute(
                "select r.*, s.alias, s.rssi_threshold_dbm, s.sample_window_seconds, "
                "s.min_samples, s.advertising_started_at, c.name as classroom_name "
                "from evaluation_runs r join sessions s on s.id = r.session_id "
                "join classrooms c on c.id = s.classroom_id "
                "where %(t)s::uuid is null or c.teacher_id = %(t)s::uuid "
                "order by r.created_at, r.id",
                {"t": teacher_id},
            ).fetchall()

    # --- challenges -------------------------------------------------------
    def create_challenge(
        self, session_id: UUID, student_id: UUID, token_hex: str, issued_at: datetime,
        expires_at: datetime,
    ) -> Challenge:  # fmt: skip
        with self._conn() as conn:
            row = conn.execute(
                "insert into challenges (session_id, student_id, token_hex, issued_at, expires_at) "
                "values (%s, %s, %s, %s, %s) returning *",
                (session_id, student_id, token_hex, issued_at, expires_at),
            ).fetchone()
        assert row is not None
        return _challenge(row)

    def get_challenge(self, challenge_id: UUID) -> Challenge | None:
        with self._conn() as conn:
            row = conn.execute("select * from challenges where id = %s", (challenge_id,)).fetchone()
        return _challenge(row) if row else None

    # --- attendance -------------------------------------------------------
    def attendance_for_challenge(self, challenge_id: UUID) -> Attendance | None:
        with self._conn() as conn:
            row = conn.execute(
                "select * from attendance where challenge_id = %s", (challenge_id,)
            ).fetchone()
        return _attendance(row) if row else None

    def accept_claim(
        self,
        challenge: Challenge,
        *,
        device_id: UUID,
        median_rssi: int,
        sample_count: int,
        observed_at: datetime,
        now: datetime,
        relayed_by: UUID | None = None,
        auth_method: str | None = None,
    ) -> tuple[Attendance, bool]:
        """Consume the challenge and record attendance atomically.

        Returns (record, created). A retry of an already accepted claim returns the stored
        record with created=False. Raises NonceAlreadyUsed if another claim consumed the
        challenge, and DuplicateAttendance if the student is already present in this session;
        in both cases nothing is written.

        A direct claim gets a random relay_ref so the student's phone can relay
        for classmates. A relayed claim (relayed_by set) records who relayed it
        and gets no relay_ref, which keeps relaying to one hop.
        """
        with self._conn() as conn:
            try:
                with conn.transaction():
                    consumed = conn.execute(
                        "update challenges set used_at = %s where id = %s and used_at is null "
                        "returning id",
                        (now, challenge.id),
                    ).fetchone()
                    if consumed is None:
                        raise NonceAlreadyUsed
                    hop = 0 if relayed_by is None else 1
                    row = None
                    for _ in range(10):
                        ref = secrets.token_hex(4) if relayed_by is None else None
                        try:
                            with conn.transaction():
                                row = conn.execute(
                                    "insert into attendance (session_id, student_id, status, "
                                    "source, median_rssi, sample_count, observed_at, device_id, "
                                    "challenge_id, relay_hop, relayed_by, relay_ref, "
                                    "auth_method) "
                                    "values (%s, %s, 'present', 'ble_claim', %s, %s, %s, %s, %s, "
                                    "%s, %s, %s, %s) "
                                    "on conflict (session_id, student_id) do nothing returning *",
                                    (challenge.session_id, challenge.student_id, median_rssi,
                                     sample_count, observed_at, device_id, challenge.id, hop,
                                     relayed_by, ref, auth_method),
                                ).fetchone()  # fmt: skip
                            break
                        except errors.UniqueViolation as exc:
                            if exc.diag.constraint_name != "attendance_relay_ref":
                                raise
                            continue  # relay_ref collision, pick another
                    if row is None:
                        raise DuplicateAttendance
                    _audit(conn, "claim_accepted", challenge.student_id, "session",
                           challenge.session_id, {"median_rssi": median_rssi,
                                                  "relay_hop": hop,
                                                  "relayed_by": relayed_by,
                                                  "auth_method": auth_method})  # fmt: skip
                    return _attendance(row), True
            except NonceAlreadyUsed:
                existing = self.attendance_for_challenge(challenge.id)
                if existing is not None:
                    return existing, False
                raise

    def relay_source(self, session_id: UUID, relay_ref: str) -> Attendance | None:
        """The direct, still present record a relay token points at, if any."""
        with self._conn() as conn:
            row = conn.execute(
                "select * from attendance where session_id = %s and relay_ref = %s "
                "and status = 'present' and source = 'ble_claim' and relay_hop = 0",
                (session_id, relay_ref),
            ).fetchone()
        return _attendance(row) if row else None

    def attendance_for(self, session_id: UUID, student_id: UUID) -> Attendance | None:
        with self._conn() as conn:
            row = conn.execute(
                "select * from attendance where session_id = %s and student_id = %s",
                (session_id, student_id),
            ).fetchone()
        return _attendance(row) if row else None

    def profile_name(self, user_id: UUID) -> str | None:
        with self._conn() as conn:
            row = conn.execute(
                "select full_name from profiles where id = %s", (user_id,)
            ).fetchone()
        return row["full_name"] if row else None

    def list_attendance(self, session_id: UUID) -> list[Attendance]:
        with self._conn() as conn:
            rows = conn.execute(
                "select * from attendance where session_id = %s order by created_at", (session_id,)
            ).fetchall()
        return [_attendance(r) for r in rows]

    def roster(self, session: Session) -> list[RosterRow]:
        with self._conn() as conn:
            rows = conn.execute(
                _STATS_CTE
                + "select p.id, p.full_name, p.roll_number, a.status, a.source, a.median_rssi, "
                "a.created_at, coalesce(a.relay_hop, 0) as relay_hop, a.correction_reason, "
                "r.full_name as relayed_by_name, st.held, st.attended, a.auth_method "
                "from enrollments e join profiles p on p.id = e.student_id "
                "left join attendance a on a.student_id = p.id and a.session_id = %(session_id)s "
                "left join profiles r on r.id = a.relayed_by "
                "left join stats st on st.student_id = p.id "
                "where e.classroom_id = %(classroom_id)s order by p.roll_number, p.full_name",
                {"session_id": session.id, "classroom_id": session.classroom_id},
            ).fetchall()
        return [
            RosterRow(
                r["id"],
                r["full_name"],
                r["roll_number"],
                AttendanceStatus(r["status"]) if r["status"] else None,
                AttendanceSource(r["source"]) if r["source"] else None,
                r["median_rssi"],
                r["created_at"],
                r["relay_hop"],
                r["relayed_by_name"],
                r["correction_reason"],
                _stats(r),
                r["auth_method"],
            )  # fmt: skip
            for r in rows
        ]

    # --- reports ----------------------------------------------------------
    def classroom_stats(self, classroom_id: UUID) -> list[StudentStats]:
        """Every enrolled student's attendance, lowest percentage first."""
        with self._conn() as conn:
            rows = conn.execute(
                _STATS_CTE + "select p.id, p.full_name, p.roll_number, st.held, st.attended "
                "from enrollments e join profiles p on p.id = e.student_id "
                "left join stats st on st.student_id = p.id "
                "where e.classroom_id = %(classroom_id)s order by p.roll_number, p.full_name",
                {"classroom_id": classroom_id},
            ).fetchall()
        out = [StudentStats(r["id"], r["full_name"], r["roll_number"], _stats(r)) for r in rows]
        return sorted(out, key=lambda s: (s.stats.percent is None, s.stats.percent or 0.0))

    def student_history(self, classroom_id: UUID, student_id: UUID) -> list[HistoryRow]:
        """Each ended session the student could attend, newest first.

        A session with no record for the student counts as absent.
        """
        with self._conn() as conn:
            rows = conn.execute(
                "select s.id, s.started_at, s.ended_at, coalesce(a.status, 'absent') as status, "
                "a.source, a.median_rssi, coalesce(a.relay_hop, 0) as relay_hop, "
                "r.full_name as relayed_by_name, a.correction_reason, a.auth_method "
                "from enrollments e join sessions s on s.classroom_id = e.classroom_id "
                "left join attendance a on a.session_id = s.id and a.student_id = e.student_id "
                "left join profiles r on r.id = a.relayed_by "
                "where e.classroom_id = %s and e.student_id = %s and s.ended_at is not null "
                "and (s.started_at >= e.joined_at or a.id is not null) "
                "order by s.started_at desc",
                (classroom_id, student_id),
            ).fetchall()
        return [
            HistoryRow(
                r["id"],
                r["started_at"],
                r["ended_at"],
                AttendanceStatus(r["status"]),
                AttendanceSource(r["source"]) if r["source"] else None,
                r["median_rssi"],
                r["relay_hop"],
                r["relayed_by_name"],
                r["correction_reason"],
                r["auth_method"],
            )  # fmt: skip
            for r in rows
        ]

    def classroom_sessions(self, classroom_id: UUID) -> list[PastSession]:
        """Ended sessions, newest first, with present and enrolled counts."""
        with self._conn() as conn:
            rows = conn.execute(
                "select s.id, s.started_at, s.ended_at, "
                "(select count(*) from attendance a where a.session_id = s.id "
                " and a.status = 'present') as present, "
                "(select count(*) from enrollments e where e.classroom_id = s.classroom_id "
                " and e.joined_at <= s.started_at) as enrolled "
                "from sessions s where s.classroom_id = %s and s.ended_at is not null "
                "order by s.started_at desc",
                (classroom_id,),
            ).fetchall()
        return [
            PastSession(r["id"], r["started_at"], r["ended_at"], r["present"], r["enrolled"])
            for r in rows
        ]

    def attendance_matrix(self, classroom_id: UUID) -> list[Row]:
        """Every attendance record of the classroom's ended sessions."""
        with self._conn() as conn:
            return conn.execute(
                "select a.session_id, a.student_id, a.status, a.source, a.relay_hop "
                "from attendance a join sessions s on s.id = a.session_id "
                "where s.classroom_id = %s and s.ended_at is not null",
                (classroom_id,),
            ).fetchall()

    def enrollment_dates(self, classroom_id: UUID) -> dict[UUID, datetime]:
        with self._conn() as conn:
            rows = conn.execute(
                "select student_id, joined_at from enrollments where classroom_id = %s",
                (classroom_id,),
            ).fetchall()
        return {r["student_id"]: r["joined_at"] for r in rows}

    def correct_attendance(
        self,
        session_id: UUID,
        student_id: UUID,
        status: AttendanceStatus,
        reason: str,
        actor_id: UUID,
    ) -> Attendance:
        with self._conn() as conn, conn.transaction():
            previous = conn.execute(
                "select status from attendance where session_id = %s and student_id = %s",
                (session_id, student_id),
            ).fetchone()
            row = conn.execute(
                "insert into attendance (session_id, student_id, status, source, corrected_by, "
                "correction_reason) values (%s, %s, %s, 'manual_correction', %s, %s) "
                "on conflict (session_id, student_id) do update set status = excluded.status, "
                "source = 'manual_correction', corrected_by = excluded.corrected_by, "
                "correction_reason = excluded.correction_reason returning *",
                (session_id, student_id, status.value, actor_id, reason),
            ).fetchone()
            assert row is not None
            _audit(conn, "manual_correction", actor_id, "session", session_id, {
                "student_id": student_id,
                "from": previous["status"] if previous else None,
                "to": status.value,
                "reason": reason,
            })  # fmt: skip
        return _attendance(row)

    # --- audit ------------------------------------------------------------
    def audit(
        self,
        action: str,
        actor_id: UUID | None,
        subject_type: str,
        subject_id: object,
        details: dict[str, Any] | None = None,
    ) -> None:
        with self._conn() as conn:
            _audit(conn, action, actor_id, subject_type, subject_id, details)

    def list_audit(self, subject_type: str, subject_id: object) -> list[Row]:
        with self._conn() as conn:
            return conn.execute(
                "select action, actor_id, details, created_at from audit_events "
                "where subject_type = %s and subject_id = %s order by id",
                (subject_type, str(subject_id)),
            ).fetchall()
