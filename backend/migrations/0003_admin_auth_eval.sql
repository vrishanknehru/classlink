-- Admin role, how the student authenticated, and evaluation runs.
--
-- Safe to run more than once. In the Supabase SQL editor run the whole file.

-- Admins assign the teacher and student roles. Accounts listed in
-- CLASSLINK_ADMIN_EMAILS become admin on the server; nobody can pick the role
-- from the app.
alter type user_role add value if not exists 'admin';

-- How the student proved it was them before the phone signed the claim:
-- biometric (fingerprint or face), device_credential (PIN, pattern or
-- password), or none (development builds without secure hardware).
-- Informational: the signature check is what the server relies on.
alter table attendance
  add column if not exists auth_method text
    check (auth_method in ('biometric', 'device_credential', 'none'));

-- When the teacher phone actually started advertising, reported once by the
-- app. Discovery latency in the evaluation is measured from this moment.
alter table sessions
  add column if not exists advertising_started_at timestamptz;

-- One labelled check in attempt made with the app's evaluation switch on.
-- Written and read only through the API (no client policies).
create table if not exists evaluation_runs (
  id                    uuid primary key default gen_random_uuid(),
  session_id            uuid not null references sessions (id) on delete cascade,
  student_id            uuid not null references profiles (id) on delete cascade,
  created_at            timestamptz not null default now(),
  app_build             text,
  phone_model           text,
  os_version            text,
  room_label            text not null,
  position_label        text not null
    check (position_label in ('front', 'middle', 'back', 'door', 'corridor', 'adjacent_room')),
  expected              text not null check (expected in ('accept', 'reject')),
  result                text not null,
  scan_started_at       timestamptz not null,
  first_packet_at       timestamptz,
  scan_to_packet_ms     integer check (scan_to_packet_ms >= 0),
  challenge_ms          integer check (challenge_ms >= 0),
  claim_ms              integer check (claim_ms >= 0),
  completion_ms         integer check (completion_ms >= 0),
  median_rssi           integer,
  sample_count          integer,
  via_relay             boolean not null default false,
  auth_method           text,
  notes                 text
);
create index if not exists evaluation_runs_session on evaluation_runs (session_id, created_at);

alter table evaluation_runs enable row level security;
-- Supabase grants new tables to the client roles by default. Take that back:
-- with no grants and no policies, anon and authenticated cannot touch it.
revoke all on evaluation_runs from anon, authenticated;
