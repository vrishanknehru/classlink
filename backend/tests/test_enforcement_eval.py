"""Enforcement evaluation: duplicate, expired-token, expired-challenge and
unbound-device attempts sent through the real API against a real Postgres.

Runs with the normal suite as a check. With CLASSLINK_EVAL_OUT set to a
directory, it also writes one timestamped CSV row per attempt there
(see backend/scripts/enforcement_eval.py).
"""

from __future__ import annotations

import csv
import os
import time
from collections.abc import Callable
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

from app.domain import Reason
from tests.conftest import DeviceKey, User, World

ATTEMPTS = int(os.environ.get("CLASSLINK_EVAL_ATTEMPTS", "20"))
COLUMNS = [
    "run_id", "timestamp_utc", "scenario", "expected", "result", "http_status",
    "latency_ms", "correct", "notes",
]  # fmt: skip


def _result(resp: Any) -> str:
    if resp.status_code == 200:
        return "duplicate_retry" if resp.json().get("duplicate_retry") else "accepted"
    detail = resp.json().get("detail")
    return str(detail.get("reason") if isinstance(detail, dict) else detail)


def _timed(call: Callable[[], Any]) -> tuple[Any, int]:
    start = time.perf_counter()
    resp = call()
    return resp, round((time.perf_counter() - start) * 1000)


def test_enforcement_evaluation(world: World, new_user: Callable[..., User]) -> None:
    rows: list[dict[str, Any]] = []

    def record(scenario: str, expected: str, resp: Any, ms: int, notes: str = "") -> None:
        result = _result(resp)
        rows.append({
            "run_id": len(rows) + 1,
            "timestamp_utc": datetime.now(UTC).isoformat(),
            "scenario": scenario,
            "expected": expected,
            "result": result,
            "http_status": resp.status_code,
            "latency_ms": ms,
            "correct": "true" if result == expected else "false",
            "notes": notes,
        })  # fmt: skip

    assert world.check_in().status_code == 200

    # A student who is already present checks in again with a fresh challenge.
    for _ in range(ATTEMPTS):
        token = world.token()
        ch = world.challenge(token).json()
        body = world.claim_body(ch, token)
        resp, ms = _timed(lambda body=body: world.claim(body))
        record("duplicate", Reason.DUPLICATE.value, resp, ms)

    # A token observed three rotation periods ago.
    for _ in range(ATTEMPTS):
        token = world.token()
        world.clock.advance(45)
        resp, ms = _timed(lambda token=token: world.challenge(token))
        record("expired_token", Reason.TOKEN_EXPIRED.value, resp, ms, "token 45 s old")

    # A challenge used after its 120 s lifetime.
    bob = world.enroll(new_user, "bob@example.edu", "Bob", "1024160002")
    for _ in range(ATTEMPTS):
        token = world.token()
        ch = world.challenge(token, user=bob.user).json()
        body = world.claim_body(ch, token, key=bob.key)
        world.clock.advance(121)
        body["observed_at"] = world.clock.now.isoformat()
        resp, ms = _timed(lambda body=body: world.claim(body, user=bob.user))
        record("expired_challenge", Reason.CHALLENGE_EXPIRED.value, resp, ms, "challenge 121 s old")

    # A claim signed by a key that is not the student's bound device.
    for _ in range(ATTEMPTS):
        token = world.token()
        ch = world.challenge(token, user=bob.user).json()
        body = world.claim_body(ch, token, key=DeviceKey())
        resp, ms = _timed(lambda body=body: world.claim(body, user=bob.user))
        record("unbound_device", Reason.BAD_SIGNATURE.value, resp, ms, "fresh unregistered key")

    wrong = [r for r in rows if r["correct"] != "true"]
    assert not wrong, wrong

    out = os.environ.get("CLASSLINK_EVAL_OUT")
    if out:
        stamp = datetime.now(UTC).strftime("%Y-%m-%dT%H%M%SZ")
        path = Path(out) / f"enforcement-{stamp}.csv"
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("w", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=COLUMNS)
            writer.writeheader()
            writer.writerows(rows)
