-- ---------------------------------------------------------------------------
-- Rollback for 037 (delegations of authority).
-- Refuses when delegation records exist, unless the operator confirms the data loss:
--   set tvl.confirm_rollback_data_loss = 'on';   -- in the same transaction
-- Delegation history lives only in this table and in audit_log.
-- ---------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from public.delegations)
     and coalesce(current_setting('tvl.confirm_rollback_data_loss', true), '') <> 'on' then
    raise exception 'Rolling back 037 deletes % delegation record(s). Set tvl.confirm_rollback_data_loss = ''on'' to proceed.',
      (select count(*) from public.delegations);
  end if;
end;
$$;

drop policy if exists delegations_revoke on public.delegations;
drop policy if exists delegations_insert on public.delegations;
drop policy if exists delegations_read on public.delegations;

-- Restore the 031 resolver body before dropping the delegation helpers it calls.
create or replace function public.has_permission(p_code text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.staff_permissions sp
    where sp.staff_id = public.current_staff_id()
      and sp.permission_code = p_code
      and current_date between sp.effective_start and coalesce(sp.effective_end, current_date)
  )
  or exists (
    select 1
    from public.position_assignments pa
    join public.positions p on p.id = pa.position_id and p.status = 'active'
    join public.position_permissions pp on pp.position_id = pa.position_id
    where pa.staff_id = public.current_staff_id()
      and pp.permission_code = p_code
      and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
  )
$$;

drop trigger if exists trg_audit_delegations on public.delegations;
drop trigger if exists delegations_guard on public.delegations;

drop index if exists public.delegations_delegate_active_idx;
drop table if exists public.delegations;

drop function if exists public.has_delegated_permission(text);
drop function if exists public.delegations_guard();
drop function if exists public.staff_holds_permission(uuid, text);
-- Added by 040 (grantor binding); its trigger is dropped with the table above.
drop function if exists public.bind_delegation_grantor();
