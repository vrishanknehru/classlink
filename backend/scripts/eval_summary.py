#!/usr/bin/env python3
"""Summarise the raw evaluation CSVs in docs/evaluation/ into summary.md.

Reads two kinds of file and never edits them:
- phone runs (the evaluation CSV exported from the app, any name with a
  `position_label` column)
- enforcement runs (`enforcement-*.csv` from scripts/enforcement_eval.py)

Every number in the output is computed from those rows. Sections with no
rows say so instead of showing a value.

    python backend/scripts/eval_summary.py [docs/evaluation]
"""

from __future__ import annotations

import csv
import math
import sys
from collections import defaultdict
from datetime import UTC, datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
POSITIONS = ["front", "middle", "back", "door", "corridor", "adjacent_room"]
LATENCIES = ["discovery_ms", "scan_to_packet_ms", "completion_ms", "challenge_ms", "claim_ms"]


def read_rows(folder: Path) -> tuple[list[dict[str, str]], list[dict[str, str]], list[str]]:
    phone: list[dict[str, str]] = []
    enforcement: list[dict[str, str]] = []
    sources: list[str] = []
    for path in sorted(folder.glob("*.csv")):
        if path.name == "TEMPLATE.csv":
            continue
        with path.open(newline="") as f:
            reader = csv.DictReader(f)
            rows = list(reader)
            fields = reader.fieldnames or []
        if not rows:
            continue
        if "scenario" in fields:
            enforcement.extend(rows)
        elif "position_label" in fields:
            phone.extend(rows)
        else:
            continue
        sources.append(f"{path.name} ({len(rows)} rows)")
    return phone, enforcement, sources


def percentile(values: list[float], p: float) -> float:
    """Nearest-rank percentile."""
    ordered = sorted(values)
    rank = max(1, math.ceil(p / 100 * len(ordered)))
    return ordered[rank - 1]


def rate(hits: int, total: int) -> str:
    return f"{hits}/{total} ({100 * hits / total:.1f}%)" if total else "no rows"


def detected(row: dict[str, str]) -> bool:
    """A valid packet was seen: the phone recorded when it arrived."""
    return bool(row.get("scan_to_packet_ms") or row.get("median_rssi_dbm"))


def phone_section(rows: list[dict[str, str]]) -> list[str]:
    out = ["## Phone runs", ""]
    if not rows:
        return [
            *out,
            "No phone runs yet. Export the evaluation CSV from the app into this folder.",
            "",
        ]
    phones = sorted({r.get("student_phone", "") for r in rows if r.get("student_phone")})
    rooms = sorted({r.get("room_label", "") for r in rows if r.get("room_label")})
    out += [
        f"Student phones: {', '.join(phones) or 'not recorded'}.",
        f"Rooms: {', '.join(rooms) or 'not recorded'}.",
        "",
    ]

    out += [
        "### Detection by position",
        "",
        "| Position | Attempts | Valid packet seen | Accepted | Median RSSI (dBm) |",
        "|---|---|---|---|---|",
    ]
    by_pos: dict[str, list[dict[str, str]]] = defaultdict(list)
    for r in rows:
        by_pos[r.get("position_label", "")].append(r)
    for pos in [p for p in POSITIONS if p in by_pos] + sorted(set(by_pos) - set(POSITIONS)):
        group = by_pos[pos]
        rssi = [float(r["median_rssi_dbm"]) for r in group if r.get("median_rssi_dbm")]
        med = f"{percentile(rssi, 50):.0f}" if rssi else "-"
        out.append(
            f"| {pos} | {len(group)} | {rate(sum(detected(r) for r in group), len(group))} "
            f"| {rate(sum(r.get('result') == 'accepted' for r in group), len(group))} | {med} |"
        )

    reject = [r for r in rows if r.get("expected") == "reject"]
    accept = [r for r in rows if r.get("expected") == "accept"]
    false_accepts = sum(r.get("result") == "accepted" for r in reject)
    false_rejects = sum(r.get("result") != "accepted" for r in accept)
    out += [
        "",
        "### Accept and reject errors",
        "",
        f"- False accept rate (expected reject, was accepted): {rate(false_accepts, len(reject))}",
        f"- False reject rate (expected accept, was not accepted): "
        f"{rate(false_rejects, len(accept))}",
        "",
    ]

    results: dict[str, int] = defaultdict(int)
    for r in rows:
        results[r.get("result", "")] += 1
    out += ["### Results", "", "| Result | Count |", "|---|---|"]
    out += [f"| {k} | {v} |" for k, v in sorted(results.items(), key=lambda kv: -kv[1])]

    out += [
        "",
        "### Latency (ms)",
        "",
        "| Measure | n | p50 | p95 | max |",
        "|---|---|---|---|---|",
    ]
    for col in LATENCIES:
        vals = [float(r[col]) for r in rows if r.get(col)]
        if vals:
            out.append(
                f"| {col} | {len(vals)} | {percentile(vals, 50):.0f} "
                f"| {percentile(vals, 95):.0f} | {max(vals):.0f} |"
            )
        else:
            out.append(f"| {col} | 0 | - | - | - |")
    out += [
        "",
        "discovery_ms spans the teacher and student phone clocks, so it includes their "
        "clock difference. scan_to_packet_ms is measured on the student phone "
        "alone.",
        "",
    ]
    return out


def enforcement_section(rows: list[dict[str, str]]) -> list[str]:
    out = ["## Enforcement runs (test infrastructure)", ""]
    if not rows:
        return [
            *out,
            "No enforcement runs yet. Run `python backend/scripts/enforcement_eval.py`.",
            "",
        ]
    out += [
        "| Scenario | Expected | Correctly rejected | p50 ms | p95 ms |",
        "|---|---|---|---|---|",
    ]
    by: dict[str, list[dict[str, str]]] = defaultdict(list)
    for r in rows:
        by[r["scenario"]].append(r)
    for scenario, group in sorted(by.items()):
        ok = sum(r.get("correct") == "true" for r in group)
        ms = [float(r["latency_ms"]) for r in group if r.get("latency_ms")]
        p50 = f"{percentile(ms, 50):.0f}" if ms else "-"
        p95 = f"{percentile(ms, 95):.0f}" if ms else "-"
        expected = group[0]["expected"]
        out.append(f"| {scenario} | {expected} | {rate(ok, len(group))} | {p50} | {p95} |")
    out += [
        "",
        "These run through the real API and a real Postgres on the developer machine, "
        "so latencies exclude the network.",
        "",
    ]
    return out


def main() -> int:
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "docs" / "evaluation"
    phone, enforcement, sources = read_rows(folder)
    lines = [
        "# Evaluation summary",
        "",
        f"Generated {datetime.now(UTC).strftime('%Y-%m-%d %H:%M UTC')} by "
        "`backend/scripts/eval_summary.py` from the raw CSVs below. Do not edit by hand.",
        "",
        "Sources: " + ("; ".join(sources) if sources else "none"),
        "",
        *phone_section(phone),
        *enforcement_section(enforcement),
    ]
    (folder / "summary.md").write_text("\n".join(lines))
    print(f"wrote {folder / 'summary.md'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
