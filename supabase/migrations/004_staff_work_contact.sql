-- Work contact information on public.staff (Workday-style home vs. work contact)
-- Run in Supabase Dashboard -> SQL Editor (or via Supabase CLI).
-- Safe to run multiple times (idempotent).

begin;

alter table public.staff
  add column if not exists work_phone text,
  add column if not exists work_email text,
  add column if not exists work_address text;

commit;
