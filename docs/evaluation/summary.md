# Evaluation summary

Generated 2026-12-04 07:08 UTC by `backend/scripts/eval_summary.py` from the raw CSVs below. Do not edit by hand.

Sources: enforcement-2026-12-04T070842Z.csv (80 rows)

## Phone runs

No phone runs yet. Export the evaluation CSV from the app into this folder.

## Enforcement runs (test infrastructure)

| Scenario | Expected | Correctly rejected | p50 ms | p95 ms |
|---|---|---|---|---|
| duplicate | duplicate | 20/20 (100.0%) | 3 | 3 |
| expired_challenge | challenge_expired | 20/20 (100.0%) | 2 | 2 |
| expired_token | token_expired | 20/20 (100.0%) | 2 | 2 |
| unbound_device | bad_signature | 20/20 (100.0%) | 2 | 2 |

These run through the real API and a real Postgres on the developer machine, so latencies exclude the network.
