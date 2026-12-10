-- People Management: business processes (contact changes, Inbox drafts, Worker History, Timeline)
-- Run in Supabase Dashboard -> SQL Editor (or via Supabase CLI).
-- Safe to run multiple times (idempotent).

begin;

create table if not exists public.people_processes (
  id uuid primary key default gen_random_uuid(),
  staff_name text not null,
  process_type text not null,
  status text not null check (status in ('Draft', 'In Progress', 'Completed')),
  effective_date date,
  is_primary boolean not null default false,
  visibility text,
  comments text,
  payload jsonb not null default '{}'::jsonb,
  initiated_on timestamptz not null default now(),
  due_date date,
  completed_on timestamptz,
  initiated_by text
);

create index if not exists people_processes_staff_idx
  on public.people_processes (staff_name, initiated_on desc);

alter table public.people_processes enable row level security;

-- A worker can read and change their own processes; admins and managers can read all.
drop policy if exists "people_processes_select" on public.people_processes;
create policy "people_processes_select"
on public.people_processes
for select
to authenticated
using (
  public.current_staff_role() in ('admin', 'manager')
  or exists (
    select 1 from public.staff s
    where s.user_id = auth.uid() and s.full_name = people_processes.staff_name
  )
);

drop policy if exists "people_processes_write" on public.people_processes;
create policy "people_processes_write"
on public.people_processes
for all
to authenticated
using (
  public.current_staff_role() in ('admin', 'manager')
  or exists (
    select 1 from public.staff s
    where s.user_id = auth.uid() and s.full_name = people_processes.staff_name
  )
)
with check (
  public.current_staff_role() in ('admin', 'manager')
  or exists (
    select 1 from public.staff s
    where s.user_id = auth.uid() and s.full_name = people_processes.staff_name
  )
);

commit;
