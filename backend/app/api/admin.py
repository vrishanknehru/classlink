"""Admin: assign the teacher and student roles, and read the audit log."""

from __future__ import annotations

from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, status
from psycopg import errors

from app.db import Database
from app.domain import Profile, Role
from app.schemas import AuditEventOut, ProfileOut, RoleIn
from app.security import get_db, require_admin

router = APIRouter(prefix="/v1/admin", tags=["admin"])

Db = Annotated[Database, Depends(get_db)]
Admin = Annotated[Profile, Depends(require_admin)]


def _out(p: Profile) -> ProfileOut:
    return ProfileOut(
        id=p.id, role=p.role, full_name=p.full_name, roll_number=p.roll_number, email=p.email
    )


@router.get("/users", response_model=list[ProfileOut])
def search_users(
    admin: Admin, db: Db, q: Annotated[str | None, Query(max_length=100)] = None
) -> list[ProfileOut]:
    """Up to 50 accounts whose name, email or roll number contains `q`."""
    return [_out(p) for p in db.search_profiles(q)]


@router.put("/users/{user_id}/role", response_model=ProfileOut)
def set_role(user_id: UUID, body: RoleIn, admin: Admin, db: Db) -> ProfileOut:
    """Make an account a teacher or a student. Every change is audited.

    A student needs a roll number, given here or already on the profile.
    Admin accounts come from the server allowlist and cannot be changed here.
    """
    if user_id == admin.id:
        raise HTTPException(status.HTTP_409_CONFLICT, detail="cannot_change_own_role")
    target = db.get_profile(user_id)
    if target is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, detail="user_not_found")
    if target.role is Role.ADMIN:
        # Admins come from CLASSLINK_ADMIN_EMAILS, not from this screen.
        raise HTTPException(status.HTTP_409_CONFLICT, detail="cannot_change_admin")
    try:
        profile = db.set_role(user_id, body.role, body.roll_number, actor_id=admin.id)
    except errors.CheckViolation:
        raise HTTPException(422, detail="roll_number_required") from None
    if profile is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, detail="user_not_found")
    return _out(profile)


@router.get("/audit", response_model=list[AuditEventOut])
def audit(
    admin: Admin, db: Db, limit: Annotated[int, Query(ge=1, le=500)] = 100
) -> list[AuditEventOut]:
    """The newest audit events across the whole system."""
    return [
        AuditEventOut(
            id=r["id"],
            action=r["action"],
            actor_id=r["actor_id"],
            actor_name=r["actor_name"],
            subject_type=r["subject_type"],
            subject_id=str(r["subject_id"]),
            details=r["details"],
            created_at=r["created_at"],
        )
        for r in db.recent_audit(limit)
    ]
