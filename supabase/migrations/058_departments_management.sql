-- ---------------------------------------------------------------------------
-- 058: departments management (DRAFT, not applied to Dev or Production).
-- Reuses public.departments (019), supervisory_orgs (019/049), positions (019/033/049/054),
-- divisions (003/054/055) and the audit trigger trg_audit_departments (043). No parallel tables.
--  * New permission org.manage_departments.
--  * departments.division_id, description and head_position_id are added NULLABLE.
--    division_id is required by create_department and update_department from the first write.
--    This migration does not backfill the five existing departments and does not enforce NOT NULL.
--    The approved mapping, and the Financial Services split, live in the separate one-time script
--    supabase/backfill/058_department_division_backfill.sql, which is run manually and is not a migration.
--    That script temporarily disables two 049 triggers inside one transaction (see its header).
--  * Department writes move from the admin role (019) to org.manage_departments (RLS and RPCs).
--  * Departments are never deleted. Deactivation is blocked while active positions or
--    active supervisory orgs depend on the department.
--  * Department, position and division links stay consistent (triggers below).
--  * Department head must be an active position inside that department.
-- ---------------------------------------------------------------------------

insert into public.permission_catalog (code, description) values
  ('org.manage_departments', 'Create, edit, activate or deactivate departments and appoint department head positions')
on conflict (code) do nothing;

-- 1. Relationship columns (nullable until the mapping is approved).
alter table public.departments
  add column if not exists division_id text references public.divisions(id),
  add column if not exists description text,
  add column if not exists head_position_id uuid references public.positions(id);

-- 2. Permission-based RLS. The admin-role write policy (019) is removed.
drop policy if exists departments_admin_write on public.departments;

create policy departments_insert_permission on public.departments for insert to authenticated
  with check (public.has_permission('org.manage_departments'));

create policy departments_update_permission on public.departments for update to authenticated
  using (public.has_permission('org.manage_departments'))
  with check (public.has_permission('org.manage_departments'));

-- No delete policy. Deletes are revoked as well, so historical links are kept.
revoke delete, truncate on public.departments from authenticated, anon;

-- 3. Consistency triggers.

-- A department's head must be an active position inside that department.
create or replace function public.department_head_must_belong()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.head_position_id is not null and (tg_op = 'INSERT' or new.head_position_id is distinct from old.head_position_id) then
    if not exists (
      select 1 from public.positions p
      where p.id = new.head_position_id and p.department_id = new.id and p.status = 'active'
    ) then
      raise exception 'department head must be an active position in this department' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_department_head_must_belong on public.departments;
create trigger trg_department_head_must_belong before insert or update of head_position_id on public.departments
  for each row execute function public.department_head_must_belong();

-- Changing a department's division is blocked while its positions are linked to a different division.
create or replace function public.department_division_consistent()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.division_id is distinct from old.division_id and exists (
    select 1 from public.positions p
    where p.department_id = new.id and p.division_id is not null and p.division_id <> new.division_id
  ) then
    raise exception 'department % has positions linked to another division', new.name using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_department_division_consistent on public.departments;
create trigger trg_department_division_consistent before update of division_id on public.departments
  for each row execute function public.department_division_consistent();

-- A position's division must match its department's division when both are set.
create or replace function public.position_department_division_consistent()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.department_id is not null and new.division_id is not null and exists (
    select 1 from public.departments d
    where d.id = new.department_id and d.division_id is not null and d.division_id <> new.division_id
  ) then
    raise exception 'position division must match its department division' using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_position_department_division_consistent on public.positions;
create trigger trg_position_department_division_consistent before insert or update of division_id, department_id on public.positions
  for each row execute function public.position_department_division_consistent();

-- A position that is a department head cannot be moved, deactivated or deleted.
create or replace function public.position_protects_department_head()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    if exists (select 1 from public.departments d where d.head_position_id = old.id) then
      raise exception 'position is the head of a department and cannot be deleted' using errcode = '23514';
    end if;
    return old;
  end if;
  if exists (
    select 1 from public.departments d
    where d.head_position_id = new.id and (new.department_id is distinct from d.id or new.status <> 'active')
  ) then
    raise exception 'position is the head of a department; clear the department head first' using errcode = '23514';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_position_protects_department_head on public.positions;
create trigger trg_position_protects_department_head before update of department_id, status, lifecycle_status, approval_status on public.positions
  for each row execute function public.position_protects_department_head();

drop trigger if exists trg_position_head_delete_guard on public.positions;
create trigger trg_position_head_delete_guard before delete on public.positions
  for each row execute function public.position_protects_department_head();

-- 4. Permission-controlled RPCs. Each one checks org.manage_departments first.

create or replace function public.create_department(p_name text, p_division_id text, p_description text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_division text := nullif(btrim(coalesce(p_division_id, '')), '');
  v_id uuid;
begin
  if not public.has_permission('org.manage_departments') then
    raise exception 'org.manage_departments required' using errcode = '42501';
  end if;
  if length(v_name) < 2 or length(v_name) > 80 then
    raise exception 'department name must be 2 to 80 characters' using errcode = '22023';
  end if;
  if v_division is null then
    raise exception 'division is required' using errcode = '22023';
  end if;
  if not exists (select 1 from public.divisions d where d.id = v_division and d.is_active) then
    raise exception 'division % is inactive or does not exist', v_division using errcode = '22023';
  end if;
  if exists (select 1 from public.departments d where lower(btrim(d.name)) = lower(v_name)) then
    raise exception 'a department with this name already exists' using errcode = '23505';
  end if;

  insert into public.departments (name, division_id, description, status)
  values (v_name, v_division, nullif(btrim(coalesce(p_description, '')), ''), 'active')
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.update_department(p_id uuid, p_patch jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.departments%rowtype;
  v_name text;
  v_division text;
begin
  if not public.has_permission('org.manage_departments') then
    raise exception 'org.manage_departments required' using errcode = '42501';
  end if;
  select * into v_row from public.departments where id = p_id for update;
  if not found then
    raise exception 'department not found' using errcode = 'P0002';
  end if;

  v_name := case when p_patch ? 'name' then btrim(coalesce(p_patch->>'name', '')) else v_row.name end;
  if length(v_name) < 2 or length(v_name) > 80 then
    raise exception 'department name must be 2 to 80 characters' using errcode = '22023';
  end if;
  if exists (select 1 from public.departments d
             where d.id <> p_id and lower(btrim(d.name)) = lower(v_name)) then
    raise exception 'a department with this name already exists' using errcode = '23505';
  end if;

  v_division := case when p_patch ? 'division_id' then nullif(btrim(coalesce(p_patch->>'division_id', '')), '')
                     else v_row.division_id end;
  if v_division is null then
    raise exception 'division is required' using errcode = '22023';
  end if;
  if not exists (select 1 from public.divisions d where d.id = v_division and d.is_active) then
    raise exception 'division % is inactive or does not exist', v_division using errcode = '22023';
  end if;

  update public.departments set
    name = v_name,
    division_id = v_division,
    description = case when p_patch ? 'description'
                       then nullif(btrim(coalesce(p_patch->>'description', '')), '')
                       else v_row.description end
  where id = p_id;
end;
$$;

create or replace function public.set_department_active(p_id uuid, p_active boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.departments%rowtype;
begin
  if not public.has_permission('org.manage_departments') then
    raise exception 'org.manage_departments required' using errcode = '42501';
  end if;
  select * into v_row from public.departments where id = p_id for update;
  if not found then
    raise exception 'department not found' using errcode = 'P0002';
  end if;

  if p_active then
    if v_row.division_id is null or not exists (
      select 1 from public.divisions d where d.id = v_row.division_id and d.is_active
    ) then
      raise exception 'department division is missing or inactive' using errcode = '22023';
    end if;
  else
    if exists (select 1 from public.positions p where p.department_id = p_id and p.status = 'active') then
      raise exception 'department has active positions; move or deactivate them first' using errcode = '23514';
    end if;
    if exists (select 1 from public.supervisory_orgs s where s.department_id = p_id and s.status = 'active') then
      raise exception 'department has active supervisory organisations; move or deactivate them first' using errcode = '23514';
    end if;
  end if;

  update public.departments set status = case when p_active then 'active' else 'inactive' end
  where id = p_id;
end;
$$;

create or replace function public.set_department_head_position(p_department uuid, p_position uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('org.manage_departments') then
    raise exception 'org.manage_departments required' using errcode = '42501';
  end if;
  if not exists (select 1 from public.departments where id = p_department) then
    raise exception 'department not found' using errcode = 'P0002';
  end if;
  update public.departments set head_position_id = p_position where id = p_department;
end;
$$;

revoke all on function public.create_department(text, text, text) from public, anon;
revoke all on function public.update_department(uuid, jsonb) from public, anon;
revoke all on function public.set_department_active(uuid, boolean) from public, anon;
revoke all on function public.set_department_head_position(uuid, uuid) from public, anon;
grant execute on function public.create_department(text, text, text) to authenticated;
grant execute on function public.update_department(uuid, jsonb) to authenticated;
grant execute on function public.set_department_active(uuid, boolean) to authenticated;
grant execute on function public.set_department_head_position(uuid, uuid) to authenticated;

-- 5. Mapping status. Reports only. No rows are changed.
do $$
declare
  v_unmapped int;
begin
  select count(*) into v_unmapped from public.departments where division_id is null;
  raise notice '058: % department(s) without a division; run the reviewed backfill before enforcing NOT NULL', v_unmapped;
end;
$$;
