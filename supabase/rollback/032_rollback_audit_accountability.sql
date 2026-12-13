-- ---------------------------------------------------------------------------
-- LOCAL ROLLBACK for supabase/migrations/032_audit_accountability.sql.
-- NOT a migration: this folder is never applied by the migration runner.
-- Restores the 011 log_audit_event body, removes the append-only guard and the
-- actor columns (run 033 rollback first).
--
-- Effect: audit rows stop recording staff id, seat and department. The audit
-- log is no longer append-only (UPDATE/DELETE/TRUNCATE are allowed again).
--
-- Data-loss guard: refuses to drop actor columns that hold values unless the
-- session setting tvl.confirm_rollback_data_loss is 'on'.
-- ---------------------------------------------------------------------------

do $$
begin
  if coalesce(current_setting('tvl.confirm_rollback_data_loss', true), 'off') <> 'on'
     and exists (select 1 from public.audit_log
                 where actor_staff_id is not null or actor_position_id is not null or actor_department_id is not null) then
    raise exception 'audit_log actor columns hold values. Set tvl.confirm_rollback_data_loss = on to drop them.';
  end if;
end $$;

-- 1. log_audit_event back to the 011 body (no actor columns).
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
    table_name, record_id, action, old_data, new_data, actor_id, actor_email, actor_role, entity_type, ip
  ) values (
    tg_table_name, v_rec_id, tg_op, v_old, v_new, v_uid, v_email, v_role, tg_table_name, public.audit_request_ip()
  );

  return coalesce(new, old);
end;
$$;

-- 2. Remove the append-only guard.
drop trigger if exists audit_log_block_update_delete on public.audit_log;
drop trigger if exists audit_log_block_truncate on public.audit_log;
drop function if exists public.block_audit_log_change();

-- 3. Restore the default EXECUTE grant (PUBLIC) that 032 revoked.
grant execute on function public.log_audit_event() to public, anon, authenticated, service_role;

-- 4. Remove the actor columns.
alter table public.audit_log
  drop column if exists actor_staff_id,
  drop column if exists actor_position_id,
  drop column if exists actor_department_id;
