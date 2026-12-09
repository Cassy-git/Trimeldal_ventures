-- Stage 1: Foundations (Roles, Staff RLS, Fridah Admin, Audit Trail)
-- Run in Supabase Dashboard -> SQL Editor (or via Supabase CLI).
-- Safe to run multiple times (idempotent).

begin;

-- 1. Expand staff table columns and role constraint
alter table public.staff
  add column if not exists email text,
  add column if not exists is_active boolean not null default true,
  add column if not exists branch text default 'Head Office',
  add column if not exists updated_at timestamptz not null default now();

do $$
declare
  c record;
begin
  for c in
    select conname
    from pg_constraint
    where conrelid = 'public.staff'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%role%'
  loop
    execute format('alter table public.staff drop constraint %I', c.conname);
  end loop;
end $$;

-- Normalize any legacy role values before enforcing the expanded role constraint
update public.staff
set role = case
  when lower(trim(full_name)) = 'castrol chilambe' then 'admin'
  when lower(trim(full_name)) = 'fridah chishimba' then 'manager'
  when lower(trim(coalesce(role, ''))) in ('admin', 'administrator') then 'admin'
  when lower(trim(coalesce(role, ''))) in ('manager') then 'manager'
  when lower(trim(coalesce(role, ''))) in ('cashier') then 'cashier'
  when lower(trim(coalesce(role, ''))) in ('client') then 'client'
  else 'loan_officer'
end,
updated_at = now();

alter table public.staff
  add constraint staff_role_check
  check (role in ('admin', 'manager', 'loan_officer', 'cashier', 'client'));

-- 2. Helper function to read current user's role without RLS recursion
create or replace function public.current_staff_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select role
  from public.staff
  where user_id = auth.uid()
    and is_active = true
  limit 1;
$$;

revoke all on function public.current_staff_role() from public;
grant execute on function public.current_staff_role() to authenticated;

-- 3. Staff table RLS policies
alter table public.staff enable row level security;

drop policy if exists "staff_select_own_or_leadership" on public.staff;
create policy "staff_select_own_or_leadership"
on public.staff
for select
to authenticated
using (
  user_id = auth.uid()
  or public.current_staff_role() in ('admin', 'manager')
);

drop policy if exists "staff_admin_insert" on public.staff;
create policy "staff_admin_insert"
on public.staff
for insert
to authenticated
with check (public.current_staff_role() = 'admin');

drop policy if exists "staff_admin_update" on public.staff;
create policy "staff_admin_update"
on public.staff
for update
to authenticated
using (public.current_staff_role() = 'admin')
with check (public.current_staff_role() = 'admin');

drop policy if exists "staff_admin_delete" on public.staff;
create policy "staff_admin_delete"
on public.staff
for delete
to authenticated
using (public.current_staff_role() = 'admin');

-- 4. Immutable Audit Log table
create table if not exists public.audit_log (
  id bigint generated always as identity primary key,
  table_name text not null,
  record_id text,
  action text not null check (action in ('INSERT', 'UPDATE', 'DELETE')),
  old_data jsonb,
  new_data jsonb,
  actor_id uuid,
  actor_email text,
  actor_role text,
  created_at timestamptz not null default now()
);

create index if not exists idx_audit_log_created_at on public.audit_log (created_at desc);
create index if not exists idx_audit_log_table_record on public.audit_log (table_name, record_id);

alter table public.audit_log enable row level security;

-- Only admin and manager can read audit logs; no client role can insert/update/delete
drop policy if exists "audit_log_select_leadership" on public.audit_log;
create policy "audit_log_select_leadership"
on public.audit_log
for select
to authenticated
using (public.current_staff_role() in ('admin', 'manager'));

revoke insert, update, delete on public.audit_log from anon, authenticated;

-- 5. Audit trigger function
create or replace function public.log_audit_event()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) else null end;
  v_new jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) else null end;
  v_rec_id text := coalesce(
    v_new ->> 'id',
    v_old ->> 'id',
    v_new ->> 'user_id',
    v_old ->> 'user_id',
    v_new ->> 'month',
    v_old ->> 'month'
  );
  v_uid uuid := auth.uid();
  v_email text := nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'email', '');
  v_role text;
begin
  if v_uid is not null then
    select role into v_role from public.staff where user_id = v_uid limit 1;
  end if;

  insert into public.audit_log (
    table_name, record_id, action, old_data, new_data, actor_id, actor_email, actor_role
  ) values (
    tg_table_name, v_rec_id, tg_op, v_old, v_new, v_uid, v_email, v_role
  );

  return coalesce(new, old);
end;
$$;

-- Attach audit triggers to core lending & staff tables
do $$
declare
  t text;
begin
  foreach t in array array['clients', 'loans', 'repayments', 'collateral', 'targets', 'staff']
  loop
    if to_regclass('public.' || t) is not null then
      execute format('drop trigger if exists trg_audit_%I on public.%I', t, t);
      execute format(
        'create trigger trg_audit_%I after insert or update or delete on public.%I for each row execute function public.log_audit_event()',
        t, t
      );
    end if;
  end loop;
end $$;

commit;

-- Manual Supabase Dashboard Security Checklist (cannot be set via SQL):
-- 1. Authentication -> Providers -> Email -> Disable "Allow new users to sign up" (sets disable_signup = true).
-- 2. Authentication -> Providers -> Email -> Enable "Prevent use of leaked passwords".
-- 3. Database -> Backups -> Verify daily automated backups / PITR status.
