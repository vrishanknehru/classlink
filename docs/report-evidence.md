# Report evidence

This file maps each claim in the TIET report to evidence in this repository.
Every value here was produced by a command that was actually run, and the
command is named next to it. Nothing measured on phones in a real room has
been recorded yet, so those rows stay empty until the field runs are done.

Last updated: 2026-12-04.

## Scope and limitation

- **What ClassLink checks.** A phone with a bound signing key saw a valid
  rotating classroom beacon under the session's RSSI policy, and the user
  unlocked the key with fingerprint, face or screen lock.
- **What it does not check.** It does not prove the enrolled person is in the
  room. Someone holding the student's unlocked phone can still check in.
- **Platforms.** Android is the required platform. The iOS build compiles and
  uses Face ID through the Secure Enclave, but it has not been tested on an
  iPhone yet.

## Feature evidence

| Report feature | Where it is implemented | Automated evidence |
|---|---|---|
| Classroom creation and join codes | `backend/app/api/accounts.py`, teacher home screen | `backend/tests/test_teacher_and_accounts.py` |
| Rotating BLE tokens | `backend/app/tokens.py`, `code/lib/teacher/session_controller.dart` | `backend/tests/test_tokens.py`, `code/test/session_controller_test.dart` |
| Signed attendance claims and server validation | `backend/app/api/attendance.py`, `backend/app/crypto.py` | `backend/tests/test_attendance_flow.py`, `backend/tests/test_claims.py`, `backend/tests/test_crypto.py` |
| Fingerprint, face or screen lock before signing | Android Keystore key (`code/android/.../DeviceKeys.kt`), iOS Secure Enclave key (`code/ios/Runner/AppDelegate.swift`) | `code/test/device_key_test.dart` (interface and software fallback only; the hardware prompts need a phone) |
| Which unlock method was used, in the roster, history and export | `attendance.auth_method` | `backend/tests/test_admin_and_evaluation.py` |
| One-hop relay, flagged in records | `backend/app/api/attendance.py`, `code/lib/attendance/relay_controller.dart` | `backend/tests/test_relay.py`, `code/test/relay_controller_test.dart` |
| Manual correction with a reason and an audit event | `backend/app/api/sessions.py` | `backend/tests/test_teacher_and_accounts.py` |
| Spreadsheet export | `backend/app/xlsx.py` | `backend/tests/test_reports.py` |
| Admin role assignment and audit log | `backend/app/api/admin.py`, `code/lib/screens/admin_home_screen.dart` | `backend/tests/test_admin_and_evaluation.py`, `code/test/admin_api_test.dart` |
| Rejected claims audited with a reason code | `backend/app/api/attendance.py` | `backend/tests/test_admin_and_evaluation.py` |
| Row-Level Security isolation | `backend/migrations/*.sql` | `backend/tests/test_rls.py` |
| Evaluation mode and metrics export | `code/lib/attendance/evaluation.dart`, `backend/app/api/evaluation.py` | `code/test/evaluation_test.dart`, `backend/tests/test_admin_and_evaluation.py` |

## Measured values

| Measure | Value | How it was produced |
|---|---|---|
| Backend tests | 147 passed, 0 failed | `cd backend && python -m pytest -q` |
| Backend lint and types | 0 issues | `ruff check .`, `ruff format --check .`, `python -m mypy app` |
| Flutter tests | 94 passed, 0 failed | `cd code && flutter test` |
| Flutter static analysis | 0 issues | `flutter analyze` |
| Android release APK size | 53.1 MB | `flutter build apk --release`, built before the admin screen was added |
| iOS app size (unsigned) | 18.3 MB | `flutter build ios --no-codesign`, built before the admin screen was added |
| Duplicate claims refused | 20/20 | `backend/scripts/enforcement_eval.py`, see `docs/evaluation/summary.md` |
| Expired tokens refused | 20/20 | same run |
| Expired challenges refused | 20/20 | same run |
| Claims from an unregistered key refused | 20/20 | same run |

The enforcement runs use the real API and a real Postgres on a laptop. They
show the server's rules work. They say nothing about radio range.

## Configured defaults (settings, not findings)

These are starting values in the code. They are not results.

| Setting | Default | Source |
|---|---|---|
| Session RSSI threshold | -100 dBm, set loose for field testing | `backend/app/schemas.py` `SessionIn` |
| Sample window | 4 s | same |
| Minimum samples | 3 | same |
| Token rotation period | 15 s, with 1 period of grace | `backend/app/config.py` |
| Challenge lifetime | 120 s | same |
| Maximum claim age | 60 s | same |

## Still to measure on phones

Record these with the app's evaluation mode, as described in
`docs/evaluation/README.md`. Then run `backend/scripts/eval_summary.py`.

- Discovery latency and attendance completion latency
- Detection success rate per position
- False accept rate (corridor and next room) and false reject rate (in the room)
- Challenge and claim API latency over the real network (p50 and p95)
- Battery change over a fixed advertising or scanning interval
- The fingerprint prompt on Android and the Face ID prompt on iPhone

## Differences between the report text and the code

These need fixing in the report, not in the code:

- **Relay.** Report §4.3 says there is no student-to-student relay. The app
  now has a mandatory one-hop relay. Relayed records are flagged with the
  relayer's name.
- **State management.** The report names Riverpod. The app passes its services
  through an `InheritedWidget` (`AppScope`).
