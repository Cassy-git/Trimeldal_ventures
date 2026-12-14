-- ---------------------------------------------------------------------------
-- 055: division leadership (development first; not applied to production).
-- Reuses public.divisions (003), positions.division_id (033), position_assignments (019),
-- staff_permissions (031) and v_staff_directory (048). No parallel tables or hierarchies.
--  * A division's head is the substantive holder of one of its own positions (divisions.head_position_id).
--  * Head history is position_assignments for that position. Past rows are kept, never deleted.
--  * Appointing a head requires org.manage_appointments (existing rule, 051), not org.manage_divisions.
--  * Choosing the head position and granting org.manage_divisions require org.manage_divisions.
--  * Nothing here grants confidential access. Titles and roles grant nothing.
-- ---------------------------------------------------------------------------

alter table public.divisions
  add column if not exists head_position_id uuid references public.positions(id);

-- 1. Choose which position is the division's head seat. Position must belong to this division.
create or replace function public.set_division_head_position(p_division text, p_position uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('org.manage_divisions') then
    raise exception 'org.manage_divisions required' using errcode = '42501';
  end if;
  if not exists (select 1 from public.divisions where id = p_division) then
    raise exception 'division not found' using errcode = 'P0002';
  end if;
  if p_position is not null and not exists (
    select 1 from public.positions p
    where p.id = p_position and p.division_id = p_division and p.status = 'active'
  ) then
    raise exception 'head position must be an active position in this division' using errcode = '22023';
  end if;
  update public.divisions set head_position_id = p_position where id = p_division;
end;
$$;

-- 2. Appoint a head. Ends the current open substantive holder the day before the new start, then
--    records the new holder. Both steps happen in one transaction.
create or replace function public.appoint_division_head(
  p_division text, p_staff uuid, p_start date, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_pos uuid;
  v_id uuid;
  v_start date := coalesce(p_start, current_date);
begin
  if not public.has_permission('org.manage_appointments') then
    raise exception 'org.manage_appointments required' using errcode = '42501';
  end if;
  select head_position_id into v_pos from public.divisions where id = p_division;
  if v_pos is null then
    raise exception 'this division has no head position yet' using errcode = '22023';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then
    raise exception 'a reason of at least 10 characters is required' using errcode = '22023';
  end if;
  if not exists (select 1 from public.staff s where s.staff_id = p_staff and s.is_active and s.status = 'active') then
    raise exception 'staff member is not an active employee' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.position_assignments pa
    where pa.position_id = v_pos and pa.kind = 'substantive' and pa.effective_end is null
      and pa.effective_start >= v_start
  ) then
    raise exception 'the current head started on or after this date; choose a later start date' using errcode = '22023';
  end if;

  update public.position_assignments
     set effective_end = v_start - 1
   where position_id = v_pos and kind = 'substantive' and effective_end is null;

  insert into public.position_assignments
    (position_id, staff_id, kind, effective_start, authorised_by, reason)
  values
    (v_pos, p_staff, 'substantive', v_start, public.current_staff_id(), trim(p_reason))
  returning id into v_id;

  return v_id;
end;
$$;

-- 3. Division manage grants (org.manage_divisions) on named people, through staff_permissions.
create or replace function public.grant_division_manage(p_staff uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('org.manage_divisions') then
    raise exception 'org.manage_divisions required' using errcode = '42501';
  end if;
  if not exists (select 1 from public.staff s where s.staff_id = p_staff and s.is_active and s.status = 'active') then
    raise exception 'staff member is not an active employee' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.staff_permissions sp
    where sp.staff_id = p_staff and sp.permission_code = 'org.manage_divisions'
      and current_date between sp.effective_start and coalesce(sp.effective_end, current_date)
  ) then
    raise exception 'this person already has the manage divisions permission' using errcode = '23505';
  end if;
  insert into public.staff_permissions (staff_id, permission_code, granted_by, reason)
  values (p_staff, 'org.manage_divisions', public.current_staff_id(), trim(coalesce(p_reason, '')));
end;
$$;

create or replace function public.revoke_division_manage(p_staff uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('org.manage_divisions') then
    raise exception 'org.manage_divisions required' using errcode = '42501';
  end if;
  if p_staff = public.current_staff_id() then
    raise exception 'you cannot remove your own division permission' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.staff_permissions sp
    where sp.staff_id = p_staff and sp.permission_code = 'org.manage_divisions'
      and current_date between sp.effective_start and coalesce(sp.effective_end, current_date)
  ) then
    raise exception 'no active manage divisions permission for this person' using errcode = 'P0002';
  end if;
  -- has_permission counts the end date as valid, so access ends at the close of yesterday.
  -- A grant that starts today cannot end before it starts (table rule), so it is refused until tomorrow.
  if exists (
    select 1 from public.staff_permissions sp
    where sp.staff_id = p_staff and sp.permission_code = 'org.manage_divisions'
      and sp.effective_start >= current_date and (sp.effective_end is null or sp.effective_end >= current_date)
  ) then
    raise exception 'this permission starts today; it can be revoked from tomorrow' using errcode = '22023';
  end if;
  -- Rows are ended, never deleted.
  update public.staff_permissions
     set effective_end = current_date - 1
   where staff_id = p_staff and permission_code = 'org.manage_divisions'
     and (effective_end is null or effective_end >= current_date);
end;
$$;

revoke all on function public.set_division_head_position(text, uuid) from public, anon;
revoke all on function public.appoint_division_head(text, uuid, date, text) from public, anon;
revoke all on function public.grant_division_manage(uuid, text) from public, anon;
revoke all on function public.revoke_division_manage(uuid) from public, anon;
grant execute on function public.set_division_head_position(text, uuid) to authenticated;
grant execute on function public.appoint_division_head(text, uuid, date, text) to authenticated;
grant execute on function public.grant_division_manage(uuid, text) to authenticated;
grant execute on function public.revoke_division_manage(uuid) to authenticated;

-- 4. Read models. Guarded to active employees, like v_division_structure (054) and v_staff_directory (048).
create or replace view public.v_division_head_history
with (security_barrier = true) as
select
  d.id as division_id,
  pa.id as assignment_id,
  p.id as position_id,
  p.title as position_title,
  pa.staff_id,
  s.full_name,
  pa.kind,
  pa.effective_start,
  pa.effective_end,
  (pa.kind = 'substantive' and pa.effective_end is null and pa.effective_start <= current_date) as is_current
from public.divisions d
join public.positions p on p.id = d.head_position_id
join public.position_assignments pa on pa.position_id = p.id
join public.staff s on s.staff_id = pa.staff_id
where private.is_staff();

create or replace view public.v_division_manage_grants
with (security_barrier = true) as
select
  sp.id as grant_id,
  sp.staff_id,
  s.full_name,
  sp.effective_start,
  sp.effective_end,
  sp.reason,
  (current_date between sp.effective_start and coalesce(sp.effective_end, current_date)) as is_current
from public.staff_permissions sp
join public.staff s on s.staff_id = sp.staff_id
where sp.permission_code = 'org.manage_divisions'
  and private.is_staff();

revoke all on public.v_division_head_history from anon;
revoke all on public.v_division_manage_grants from anon;
grant select on public.v_division_head_history to authenticated;
grant select on public.v_division_manage_grants to authenticated;
