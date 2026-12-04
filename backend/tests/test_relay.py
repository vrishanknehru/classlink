"""One hop relay: a directly verified student's phone lets a classmate further back check in."""

from __future__ import annotations

from collections.abc import Callable
from typing import Any

import pytest

from app.domain import Reason
from tests.conftest import Student, User, World
from tests.test_attendance_flow import reason


@pytest.fixture
def bob(world: World, new_user: Callable[..., User]) -> Student:
    return world.enroll(new_user, "bob@example.edu", "Bob Back-Row", "1024160002")


def _relay_hex(world: World, user: User | None = None) -> str:
    resp = world.relay_token(user)
    assert resp.status_code == 200, resp.text
    return str(resp.json()["token_hex"])


def test_direct_checkin_can_relay_and_relayed_claim_is_flagged(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    relay_hex = _relay_hex(world)
    assert len(bytes.fromhex(relay_hex)) == 21

    resp = world.check_in_as(bob, relay_hex, rssi=-70)
    assert resp.status_code == 200, resp.text
    attendance = resp.json()["attendance"]
    assert attendance["status"] == "present"
    assert attendance["relay_hop"] == 1
    assert attendance["relayed_by_name"] == "Ada Lovelace"

    roster = world.client.get(
        f"/v1/sessions/{world.session['id']}/roster", headers=world.teacher.headers
    ).json()
    by_name = {r["full_name"]: r for r in roster}
    assert by_name["Ada Lovelace"]["relay_hop"] == 0
    assert by_name["Bob Back-Row"]["relay_hop"] == 1
    assert by_name["Bob Back-Row"]["relayed_by_name"] == "Ada Lovelace"


def test_relayed_student_cannot_relay_further(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    assert world.check_in_as(bob, _relay_hex(world)).status_code == 200
    resp = world.relay_token(bob.user)
    assert resp.status_code == 409
    assert resp.json()["detail"] == "relay_not_allowed"


def test_student_without_a_record_gets_no_relay_token(world: World) -> None:
    resp = world.relay_token()
    assert resp.status_code == 409
    assert resp.json()["detail"] == "relay_not_allowed"


def test_relay_token_needs_the_proximity_policy(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    resp = world.check_in_as(bob, _relay_hex(world), rssi=-110)
    assert reason(resp) == Reason.RSSI_BELOW_THRESHOLD


def test_forged_relay_ref_is_rejected(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    raw = bytearray(bytes.fromhex(_relay_hex(world)))
    raw[9] ^= 0xFF  # change the relay ref; the tag no longer matches
    assert reason(world.challenge(raw.hex(), user=bob.user)) == Reason.INVALID_TOKEN


def test_relaying_to_yourself_is_rejected(world: World) -> None:
    assert world.check_in().status_code == 200
    assert reason(world.challenge(_relay_hex(world))) == Reason.RELAY_NOT_ALLOWED


def test_relayer_marked_absent_switches_the_relay_off(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    relay_hex = _relay_hex(world)
    corrected = world.client.post(
        f"/v1/sessions/{world.session['id']}/corrections",
        json={"student_id": str(world.student.id), "status": "absent", "reason": "left early"},
        headers=world.teacher.headers,
    )
    assert corrected.status_code == 200, corrected.text
    assert reason(world.challenge(relay_hex, user=bob.user)) == Reason.RELAY_NOT_ALLOWED
    assert world.relay_token().status_code == 409


def test_relayer_corrected_between_challenge_and_claim(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    relay_hex = _relay_hex(world)
    ch = world.challenge(relay_hex, user=bob.user)
    assert ch.status_code == 200, ch.text
    world.client.post(
        f"/v1/sessions/{world.session['id']}/corrections",
        json={"student_id": str(world.student.id), "status": "absent", "reason": "left early"},
        headers=world.teacher.headers,
    )
    body = world.claim_body(ch.json(), relay_hex, key=bob.key)
    assert reason(world.claim(body, user=bob.user)) == Reason.RELAY_NOT_ALLOWED


def test_relay_token_stops_when_session_ends(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    relay_hex = _relay_hex(world)
    world.end_session()
    resp = world.relay_token()
    assert resp.status_code == 409
    assert resp.json()["detail"] == "session_not_active"
    assert reason(world.challenge(relay_hex, user=bob.user)) == Reason.SESSION_NOT_ACTIVE


def test_relay_token_expires_like_a_teacher_token(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    relay_hex = _relay_hex(world)
    world.clock.advance(15 * 5)
    assert reason(world.challenge(relay_hex, user=bob.user)) == Reason.TOKEN_EXPIRED


def test_outsider_cannot_fetch_a_relay_token(world: World, new_user: Callable[..., User]) -> None:
    outsider = new_user("eve@example.edu", "Eve", "1024169999")
    assert world.relay_token(outsider).status_code == 404


def _grant_token(world: World, grant: str) -> Any:
    return world.client.get(f"/v1/attendance/relay/{grant}")


def test_relay_grant_keeps_working_without_a_sign_in(world: World, bob: Student) -> None:
    assert world.check_in().status_code == 200
    grant = world.relay_token().json()["relay_grant"]
    resp = _grant_token(world, grant)
    assert resp.status_code == 200, resp.text
    assert resp.json()["token_hex"] == _relay_hex(world)
    assert world.check_in_as(bob, resp.json()["token_hex"]).status_code == 200


def test_forged_relay_grant_is_refused(world: World) -> None:
    assert world.check_in().status_code == 200
    grant = world.relay_token().json()["relay_grant"]
    forged = grant[:-2] + ("AA" if grant[-2:] != "AA" else "BB")
    assert _grant_token(world, forged).status_code == 404
    assert _grant_token(world, "not-a-grant").status_code == 404


def test_relay_grant_stops_when_session_ends_or_relayer_marked_absent(world: World) -> None:
    assert world.check_in().status_code == 200
    grant = world.relay_token().json()["relay_grant"]
    world.client.post(
        f"/v1/sessions/{world.session['id']}/corrections",
        json={"student_id": str(world.student.id), "status": "absent", "reason": "left early"},
        headers=world.teacher.headers,
    )
    assert _grant_token(world, grant).json()["detail"] == "relay_not_allowed"
    world.end_session()
    assert _grant_token(world, grant).json()["detail"] == "session_not_active"
