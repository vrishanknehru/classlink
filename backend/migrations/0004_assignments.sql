-- Assignments: teachers set work, students hand in one file each, teachers mark it.
--
-- Safe to run more than once. In the Supabase SQL editor run the whole file.
-- Files are stored in the database and are only ever served by the API.

create table if not exists assignments (
  id           uuid primary key default gen_random_uuid(),
  classroom_id uuid not null references classrooms (id) on delete cascade,
  title        text not null check (length(trim(title)) > 0),
  description  text not null default '',
  due_at       timestamptz not null,
  max_marks    integer not null check (max_marks between 1 and 1000),
  created_at   timestamptz not null default now()
);
create index if not exists assignments_classroom on assignments (classroom_id, due_at);

-- The teacher's optional question file. Separate so lists never load bytes.
create table if not exists assignment_files (
  assignment_id uuid primary key references assignments (id) on delete cascade,
  filename      text not null,
  size_bytes    integer not null check (size_bytes between 1 and 5242880),
  data          bytea not null
);

create table if not exists submissions (
  id            uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references assignments (id) on delete cascade,
  student_id    uuid not null references profiles (id) on delete cascade,
  note          text not null default '',
  filename      text not null,
  size_bytes    integer not null check (size_bytes between 1 and 5242880),
  data          bytea not null,
  submitted_at  timestamptz not null,
  marks         numeric(6, 2) check (marks >= 0),
  feedback      text not null default '',
  graded_at     timestamptz,
  graded_by     uuid references profiles (id) on delete set null,
  unique (assignment_id, student_id)
);

-- No client grants and no policies: anon and authenticated cannot touch these.
alter table assignments      enable row level security;
alter table assignment_files enable row level security;
alter table submissions      enable row level security;
revoke all on assignments, assignment_files, submissions from anon, authenticated;
