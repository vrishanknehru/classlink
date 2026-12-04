"""Writing audit events inside a caller's transaction."""

from __future__ import annotations

import json
from typing import Any
from uuid import UUID

import psycopg
from psycopg.types.json import Jsonb


def write_audit(
    conn: psycopg.Connection[dict[str, Any]],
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
