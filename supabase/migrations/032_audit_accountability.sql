-- ---------------------------------------------------------------------------
-- Phase 2 audit and accountability (DEC-008, D-07/D-16 audit rules).
-- Every audit row records the acting staff member and the seat used.
-- The audit log is append-only, and the trigger function is not callable by app roles.
-- ---------------------------------------------------------------------------

alter table public.audit_log
  add column if not exists actor_staff_id uuid,
  add column if not exists actor_position_id uuid,
  add column if not exists actor_department_id uuid;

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
  v_staff uuid;
  v_position uuid;
  v_department uuid;
begin
  if v_uid is not null then
    select role into v_role from public.staff where user_id = v_uid limit 1;
    v_staff := public.current_staff_id();
    v_position := public.current_position_id();
    if v_position is not null then
      select department_id into v_department from public.positions where id = v_position;
    end if;
  end if;

  insert into public.audit_log (
    table_name, record_id, action, old_data, new_data, actor_id, actor_email, actor_role, entity_type, ip,
    actor_staff_id, actor_position_id, actor_department_id
  ) values (
    tg_table_name, v_rec_id, tg_op, v_old, v_new, v_uid, v_email, v_role, tg_table_name, public.audit_request_ip(),
    v_staff, v_position, v_department
  );

  return coalesce(new, old);
end;
$$;

-- Append-only: no UPDATE, DELETE or TRUNCATE, including by the table owner.
create or replace function public.block_audit_log_change()
returns trigger
language plpgsql
as $$
begin
  raise exception 'audit_log is append-only';
end $$;

drop trigger if exists audit_log_block_update_delete on public.audit_log;
create trigger audit_log_block_update_delete
  before update or delete on public.audit_log
  for each row execute function public.block_audit_log_change();

drop trigger if exists audit_log_block_truncate on public.audit_log;
create trigger audit_log_block_truncate
  before truncate on public.audit_log
  for each statement execute function public.block_audit_log_change();

-- The trigger still fires after execute is revoked; only direct calls are blocked.
revoke execute on function public.log_audit_event() from public, anon, authenticated, service_role;
