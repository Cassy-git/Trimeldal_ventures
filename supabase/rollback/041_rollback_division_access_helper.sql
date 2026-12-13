-- Rollback for 041_division_access_helper.sql.
-- Drops only the helper functions. No table, policy or data is changed, so no data-loss guard is needed.
-- Safe to run while no policy depends on the helper (none does in 041).

drop function if exists public.has_division_access(text);
drop function if exists private.user_division_ids(uuid);
