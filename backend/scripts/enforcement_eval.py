#!/usr/bin/env python3
"""Run the enforcement evaluation and write a timestamped CSV to docs/evaluation/.

Sends duplicate, expired-token, expired-challenge and unbound-device claims
through the real API against a real Postgres (the same setup as pytest).

    cd backend
    python scripts/enforcement_eval.py            # 20 attempts per scenario
    python scripts/enforcement_eval.py 50         # 50 attempts per scenario
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

BACKEND = Path(__file__).resolve().parent.parent
OUT = BACKEND.parent / "docs" / "evaluation"


def main() -> int:
    attempts = sys.argv[1] if len(sys.argv) > 1 else "20"
    if not attempts.isdigit() or int(attempts) < 1:
        sys.exit("usage: enforcement_eval.py [attempts per scenario]")
    env = {**os.environ, "CLASSLINK_EVAL_OUT": str(OUT), "CLASSLINK_EVAL_ATTEMPTS": attempts}
    cmd = [sys.executable, "-m", "pytest", "-q", "tests/test_enforcement_eval.py"]
    result = subprocess.run(cmd, cwd=BACKEND, env=env, check=False)
    if result.returncode == 0:
        print(f"wrote enforcement CSV to {OUT}")
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
