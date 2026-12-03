-- One hop relay and attendance statistics.
--
-- A student who checked in directly from the teacher's phone gets a relay_ref.
-- Their phone may then serve a server signed relay token that carries that
-- ref, so a classmate out of the teacher's range can check in through them.
-- A relayed record (relay_hop = 1) never gets a relay_ref of its own, which
-- limits relaying to one hop.

-- Safe to run more than once.

alter table attendance
  add column if not exists relay_hop  smallint not null default 0 check (relay_hop in (0, 1)),
  add column if not exists relayed_by uuid references profiles (id) on delete set null,
  add column if not exists relay_ref  text check (relay_ref ~ '^[0-9a-f]{8}$');

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'only_direct_records_relay') then
    alter table attendance
      add constraint only_direct_records_relay check (relay_hop = 0 or relay_ref is null);
  end if;
end $$;

create unique index if not exists attendance_relay_ref on attendance (session_id, relay_ref)
  where relay_ref is not null;

-- Attendance percentages count the ended sessions of a classroom.
create index if not exists sessions_classroom_started on sessions (classroom_id, started_at);
create index if not exists attendance_student on attendance (student_id);
