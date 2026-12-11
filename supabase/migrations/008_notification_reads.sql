-- 008: Per-user read state for the notification bell.
-- Run AFTER 001-007. Safe to run multiple times (idempotent).
-- NOT applied automatically: review and run in the Supabase SQL editor.

begin;

create table if not exists public.notification_reads (
  user_id uuid not null default auth.uid(),
  item_key text not null,                  -- e.g. 'req:REQ-2026-003', 'exp:12', 'clo:4'
  read_at timestamptz not null default now(),
  primary key (user_id, item_key)
);

alter table public.notification_reads enable row level security;

drop policy if exists "notif_reads_own_select" on public.notification_reads;
create policy "notif_reads_own_select" on public.notification_reads
for select to authenticated using (user_id = auth.uid());

drop policy if exists "notif_reads_own_insert" on public.notification_reads;
create policy "notif_reads_own_insert" on public.notification_reads
for insert to authenticated with check (user_id = auth.uid());

drop policy if exists "notif_reads_own_update" on public.notification_reads;
create policy "notif_reads_own_update" on public.notification_reads
for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

commit;
