-- ---------------------------------------------------------------------------
-- Phase 2 (M6, D-11): division on positions. Nullable, no backfill yet.
-- The backfill waits for management's reviewed mapping file.
-- ---------------------------------------------------------------------------
alter table public.positions
  add column if not exists division_id text references public.divisions(id);
