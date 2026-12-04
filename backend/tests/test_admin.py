"""Admin role assignment and auth_method on claims."""

from __future__ import annotations

import csv
import io

import psycopg

from tests.conftest import World


# --- admin --------------------------------------------------------------------
def test_admin_role_comes_only_from_the_allowlist(client, new_user) -> None:  # type: ignore[no-untyped-def]
    admin = new_user("admin@example.edu", "Admin")
    assert client.get("/v1/me", headers=admin.headers).json()["role"] == "admin"


def test_allowlisted_account_is_promoted_on_next_request(  # type: ignore[no-untyped-def]
    client, new_user, settings, migrated_url: str
) -> None:
    user = new_user("late@example.edu", "Late Admin", "77")
    assert client.get("/v1/me", headers=user.headers).json()["role"] == "student"
    settings.admin_emails.append("late@example.edu")
    assert client.get("/v1/me", headers=user.headers).json()["role"] == "admin"
    with psycopg.connect(migrated_url) as conn:
        row = conn.execute(
            "select actor_id, details from audit_events where action = 'role_changed'"
        ).fetchone()
    assert row is not None
    assert row[0] is None and row[1] == {"from": "student", "to": "admin"}


def test_only_admins_reach_admin_endpoints(client, world: World) -> None:  # type: ignore[no-untyped-def]
    for user in (world.teacher, world.student):
        assert client.get("/v1/admin/users", headers=user.headers).status_code == 403
        assert client.get("/v1/admin/audit", headers=user.headers).status_code == 403
        resp = client.put(
            f"/v1/admin/users/{world.student.id}/role",
            json={"role": "teacher"},
            headers=user.headers,
        )
        assert resp.status_code == 403
    assert client.get("/v1/admin/users").status_code == 401


def test_admin_searches_users(client, world: World, new_user) -> None:  # type: ignore[no-untyped-def]
    admin = new_user("admin@example.edu", "Admin")
    found = client.get("/v1/admin/users", params={"q": "ada"}, headers=admin.headers).json()
    assert [u["email"] for u in found] == ["ada@example.edu"]
    by_roll = client.get(
        "/v1/admin/users", params={"q": "1024160001"}, headers=admin.headers
    ).json()
    assert [u["full_name"] for u in by_roll] == ["Ada Lovelace"]
    everyone = client.get("/v1/admin/users", headers=admin.headers).json()
    assert {u["role"] for u in everyone} == {"admin", "teacher", "student"}


def test_admin_promotes_and_demotes_with_an_audit_trail(  # type: ignore[no-untyped-def]
    client, world: World, new_user, migrated_url: str
) -> None:
    admin = new_user("admin@example.edu", "Admin")
    url = f"/v1/admin/users/{world.student.id}/role"
    promoted = client.put(url, json={"role": "teacher"}, headers=admin.headers)
    assert promoted.status_code == 200, promoted.text
    assert promoted.json()["role"] == "teacher"
    # The new teacher can create a classroom; student endpoints now refuse them.
    made = client.post("/v1/classrooms", json={"name": "New"}, headers=world.student.headers)
    assert made.status_code == 201
    assert world.challenge(user=world.student).status_code == 403

    demoted = client.put(url, json={"role": "student"}, headers=admin.headers)
    assert demoted.status_code == 200
    assert demoted.json()["roll_number"] == "1024160001"  # kept from before

    with psycopg.connect(migrated_url) as conn:
        rows = conn.execute(
            "select actor_id, subject_id, details from audit_events "
            "where action = 'role_changed' order by id"
        ).fetchall()
    assert [r[2] for r in rows] == [
        {"from": "student", "to": "teacher"},
        {"from": "teacher", "to": "student"},
    ]
    assert all(r[0] == admin.id and r[1] == str(world.student.id) for r in rows)


def test_a_demoted_teacher_loses_teacher_endpoints(client, world: World, new_user) -> None:  # type: ignore[no-untyped-def]
    admin = new_user("admin@example.edu", "Admin")
    resp = client.put(
        f"/v1/admin/users/{world.teacher.id}/role",
        json={"role": "student", "roll_number": "T-1"},
        headers=admin.headers,
    )
    assert resp.status_code == 200, resp.text
    roster = client.get(f"/v1/sessions/{world.session['id']}/roster", headers=world.teacher.headers)
    assert roster.status_code == 403


def test_a_student_needs_a_roll_number(client, world: World, new_user) -> None:  # type: ignore[no-untyped-def]
    admin = new_user("admin@example.edu", "Admin")
    resp = client.put(
        f"/v1/admin/users/{world.teacher.id}/role", json={"role": "student"}, headers=admin.headers
    )
    assert resp.status_code == 422
    assert resp.json()["detail"] == "roll_number_required"
    assert client.get("/v1/me", headers=world.teacher.headers).json()["role"] == "teacher"


def test_admin_roles_cannot_be_changed_from_the_app(client, new_user) -> None:  # type: ignore[no-untyped-def]
    admin = new_user("admin@example.edu", "Admin")
    own = client.put(
        f"/v1/admin/users/{admin.id}/role",
        json={"role": "student", "roll_number": "1"},
        headers=admin.headers,
    )
    assert own.status_code == 409
    nobody = client.put(
        "/v1/admin/users/00000000-0000-0000-0000-000000000000/role",
        json={"role": "teacher"},
        headers=admin.headers,
    )
    assert nobody.status_code == 404
    bad = client.put(
        f"/v1/admin/users/{admin.id}/role", json={"role": "admin"}, headers=admin.headers
    )
    assert bad.status_code == 422


def test_admin_reads_the_audit_log_newest_first(client, world: World, new_user) -> None:  # type: ignore[no-untyped-def]
    admin = new_user("admin@example.edu", "Admin")
    world.check_in()
    events = client.get("/v1/admin/audit", params={"limit": 5}, headers=admin.headers).json()
    assert events[0]["action"] == "claim_accepted"
    assert events[0]["actor_name"] == "Ada Lovelace"
    assert [e["id"] for e in events] == sorted((e["id"] for e in events), reverse=True)


# --- auth_method --------------------------------------------------------------
def _check_in_with(world: World, auth_method: str | None):  # type: ignore[no-untyped-def]
    token_hex = world.token()
    challenge = world.challenge(token_hex).json()
    body = world.claim_body(challenge, token_hex)
    if auth_method is not None:
        body["auth_method"] = auth_method
    return world.claim(body)


def test_claim_stores_and_returns_the_auth_method(client, world: World) -> None:  # type: ignore[no-untyped-def]
    resp = _check_in_with(world, "biometric")
    assert resp.status_code == 200, resp.text
    assert resp.json()["attendance"]["auth_method"] == "biometric"
    roster = client.get(
        f"/v1/sessions/{world.session['id']}/roster", headers=world.teacher.headers
    ).json()
    assert roster[0]["auth_method"] == "biometric"
    world.end_session()
    history = client.get(
        f"/v1/classrooms/{world.classroom['id']}/students/{world.student.id}",
        headers=world.teacher.headers,
    )
    assert history.status_code == 200, history.text
    assert history.json()["history"][0]["auth_method"] == "biometric"
    export = client.get(
        f"/v1/sessions/{world.session['id']}/export.csv", headers=world.teacher.headers
    )
    rows = list(csv.DictReader(io.StringIO(export.text)))
    assert rows[0]["Verified With"] == "biometric"


def test_claims_from_older_apps_without_auth_method_still_work(world: World) -> None:
    resp = _check_in_with(world, None)
    assert resp.status_code == 200, resp.text
    assert resp.json()["attendance"]["auth_method"] is None


def test_unknown_auth_method_is_rejected(world: World) -> None:
    assert _check_in_with(world, "retina").status_code == 422


def test_rejected_claims_are_audited_with_their_reason(world: World, migrated_url: str) -> None:
    token_hex = world.token()
    challenge = world.challenge(token_hex).json()
    weak = world.claim(world.claim_body(challenge, token_hex, rssi=-120))
    assert weak.status_code == 409
    with psycopg.connect(migrated_url) as conn:
        row = conn.execute(
            "select actor_id, details from audit_events where action = 'claim_rejected'"
        ).fetchone()
    assert row is not None
    assert row[0] == world.student.id
    assert row[1] == {"reason": "rssi_below_threshold", "stage": "claim"}
