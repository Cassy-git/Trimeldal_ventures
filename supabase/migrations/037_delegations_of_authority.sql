-- ---------------------------------------------------------------------------
-- 037: Delegations of authority (Phase 3, item 6).
-- A delegator who holds approvals.delegate may pass one permission they hold to
-- another active staff member for a fixed, explicit period. Delegations are
-- recorded and auditable; they are never deleted, only revoked.
--
-- Delegated authority is folded into public.has_permission() at the end of this file. It is checked at
-- use time (see has_delegated_permission), so revoking the delegator's authority or deactivating either
-- party ends the delegate's access immediately, without waiting for the delegation to expire.
-- ---------------------------------------------------------------------------

-- Does an active staff member (not the caller) hold a permission through a dated grant or a current seat?
create or replace function public.staff_holds_permission(p_staff uuid, p_code text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.staff s where s.staff_id = p_staff and s.is_active)
  and (
    exists (
      select 1 from public.staff_permissions sp
      where sp.staff_id = p_staff
        and sp.permission_code = p_code
        and current_date between sp.effective_start and coalesce(sp.effective_end, current_date)
    )
    or exists (
      select 1
      from public.position_assignments pa
      join public.positions p on p.id = pa.position_id and p.status = 'active'
      join public.position_permissions pp on pp.position_id = pa.position_id
      where pa.staff_id = p_staff
        and pp.permission_code = p_code
        and current_date between pa.effective_start and coalesce(pa.effective_end, current_date)
    )
  )
$$;

create table if not exists public.delegations (
  id uuid primary key default gen_random_uuid(),
  delegator_staff_id uuid not null references public.staff(staff_id),
  delegate_staff_id uuid not null references public.staff(staff_id),
  permission_code text not null references public.permission_catalog(code),
  reason text not null check (length(trim(reason)) >= 10),
  effective_start date not null default current_date,
  effective_end date not null,
  granted_by uuid not null references public.staff(staff_id),
  revoked_at timestamptz,
  revoked_by uuid references public.staff(staff_id),
  revoke_reason text,
  created_at timestamptz not null default now(),
  check (effective_end >= effective_start),
  check (effective_end - effective_start <= 30),
  check (delegate_staff_id <> delegator_staff_id),
  check (granted_by <> delegate_staff_id),
  check ((revoked_at is null) = (revoked_by is null))
);

create index if not exists delegations_delegate_active_idx
  on public.delegations (delegate_staff_id, permission_code)
  where revoked_at is null;

-- Grant-time rules: the delegator must hold approvals.delegate and the permission being passed on.
-- Those rules apply on insert only; the row is then immutable apart from revocation.
create or replace function public.delegations_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if not exists (select 1 from public.staff s where s.staff_id = new.delegate_staff_id and s.is_active) then
      raise exception 'delegate must be an active staff member';
    end if;
    if not public.staff_holds_permission(new.delegator_staff_id, 'approvals.delegate') then
      raise exception 'delegator does not hold approvals.delegate';
    end if;
    if not public.staff_holds_permission(new.delegator_staff_id, new.permission_code) then
      raise exception 'delegator cannot delegate % because they do not hold it', new.permission_code;
    end if;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if new.id is distinct from old.id
       or new.delegator_staff_id is distinct from old.delegator_staff_id
       or new.delegate_staff_id is distinct from old.delegate_staff_id
       or new.permission_code is distinct from old.permission_code
       or new.reason is distinct from old.reason
       or new.effective_start is distinct from old.effective_start
       or new.effective_end is distinct from old.effective_end
       or new.granted_by is distinct from old.granted_by
       or new.created_at is distinct from old.created_at then
      raise exception 'delegation terms cannot be changed; revoke it and create a new one';
    end if;
    if old.revoked_at is not null then
      raise exception 'delegation is already revoked';
    end if;
    return new;
  end if;

  raise exception 'delegations cannot be deleted; revoke them instead';
end;
$$;

drop trigger if exists delegations_guard on public.delegations;
create trigger delegations_guard
  before insert or update or delete on public.delegations
  for each row execute function public.delegations_guard();

drop trigger if exists trg_audit_delegations on public.delegations;
create trigger trg_audit_delegations
  after insert or update or delete on public.delegations
  for each row execute function public.log_audit_event();

-- Active means: not revoked, today within the period, and the delegator still holds both approvals.delegate
-- and the permission at the time of use. Authority cannot outlive the delegator's own authority.
create or replace function public.has_delegated_permission(p_code text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.delegations d
    where d.delegate_staff_id = public.current_staff_id()
      and d.permission_code = p_code
      and d.revoked_at is null
      and current_date between d.effective_start and d.effective_end
      and public.staff_holds_permission(d.delegator_staff_id, 'approvals.delegate')
      and public.staff_holds_permission(d.delegator_staff_id, p_code)
  )
$$;

-- Central resolver: the caller's own authority, or authority delegated to them and still valid.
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
  or public.has_delegated_permission(p_code)
$$;

alter table public.delegations enable row level security;

drop policy if exists delegations_read on public.delegations;
create policy delegations_read on public.delegations
  for select to authenticated using (true);

-- Only the delegator (who must hold approvals.delegate) or an active admin may create a delegation.
drop policy if exists delegations_insert on public.delegations;
create policy delegations_insert on public.delegations
  for insert to authenticated
  with check (
    delegator_staff_id = public.current_staff_id()
    or exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin')
  );

drop policy if exists delegations_revoke on public.delegations;
create policy delegations_revoke on public.delegations
  for update to authenticated
  using (
    delegator_staff_id = public.current_staff_id()
    or exists (select 1 from public.staff s where s.user_id = auth.uid() and s.is_active and s.role = 'admin')
  )
  with check (revoked_by = public.current_staff_id());

revoke all on function public.staff_holds_permission(uuid, text) from public, anon, authenticated;
revoke all on function public.delegations_guard() from public, anon, authenticated;
revoke all on function public.has_delegated_permission(text) from public, anon;
grant execute on function public.has_delegated_permission(text) to authenticated;
