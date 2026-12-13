-- ---------------------------------------------------------------------------
-- LOCAL ROLLBACK for supabase/migrations/033_position_division.sql.
-- NOT a migration: this folder is never applied by the migration runner.
-- Removes positions.division_id (run 034 rollback first).
--
-- Data-loss guard: refuses to drop a column that holds values (D-11 mapping data)
-- unless the session setting tvl.confirm_rollback_data_loss is 'on'.
-- ---------------------------------------------------------------------------

do $$
begin
  if coalesce(current_setting('tvl.confirm_rollback_data_loss', true), 'off') <> 'on'
     and exists (select 1 from public.positions where division_id is not null) then
    raise exception 'positions.division_id holds mapped values. Set tvl.confirm_rollback_data_loss = on to drop it.';
  end if;
end $$;

alter table public.positions drop column if exists division_id;
