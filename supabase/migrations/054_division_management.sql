-- ---------------------------------------------------------------------------
-- 054: dynamic division management (development first; not applied to production).
-- Reuses public.divisions (003) and positions.division_id (033). No parallel tables.
--  * New permission org.manage_divisions (no existing permission covers divisions).
--  * Division writes are permission-based. The admin/manager role no longer grants write access (DEC-008).
--  * Every active employee can read divisions (same visibility as the organisation chart, 048).
--  * Divisions are never deleted. Deactivation sets is_active = false.
--  * An inactive division cannot receive new position links. Existing links and history are kept.
--  * Departments and supervisory orgs under a division are derived through positions (read-only view).
-- ---------------------------------------------------------------------------

insert into public.permission_catalog (code, description) values
  ('org.manage_divisions', 'Create, edit and activate or deactivate divisions')
on conflict (code) do nothing;

-- 1. Replace role-based division policies (003) with permission-based ones.
drop policy if exists "divisions_read_staff" on public.divisions;
drop policy if exists "divisions_write_leadership" on public.divisions;

create policy divisions_read_active_staff on public.divisions for select to authenticated
  using (private.is_staff());

create policy divisions_insert_permission on public.divisions for insert to authenticated
  with check (public.has_permission('org.manage_divisions'));

create policy divisions_update_permission on public.divisions for update to authenticated
  using (public.has_permission('org.manage_divisions'))
  with check (public.has_permission('org.manage_divisions'));

-- No delete policy: RLS denies deletes for every role. Historical links are preserved.
revoke delete, truncate on public.divisions from authenticated, anon;

-- 2. Inactive divisions cannot receive new position links.
create or replace function public.position_division_must_be_active()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.division_id is not null and (tg_op = 'INSERT' or new.division_id is distinct from old.division_id) then
    if not exists (select 1 from public.divisions d where d.id = new.division_id and d.is_active) then
      raise exception 'division % is inactive or does not exist', new.division_id
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_position_division_active on public.positions;
create trigger trg_position_division_active before insert or update of division_id on public.positions
  for each row execute function public.position_division_must_be_active();

-- 3. Audit trail for division changes (same pattern as 043).
drop trigger if exists trg_audit_divisions on public.divisions;
create trigger trg_audit_divisions after insert or update or delete on public.divisions
  for each row execute function public.log_audit_event();

-- 4. Management functions. Each one checks the permission itself, so the API cannot bypass it.
create or replace function public.create_division(p_name text, p_manager_name text default null, p_description text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_base text;
  v_id text;
  v_n int := 1;
begin
  if not public.has_permission('org.manage_divisions') then
    raise exception 'org.manage_divisions required' using errcode = '42501';
  end if;
  if length(v_name) < 2 or length(v_name) > 80 then
    raise exception 'division name must be 2 to 80 characters' using errcode = '22023';
  end if;
  if exists (select 1 from public.divisions
             where lower(regexp_replace(name, '\s+', ' ', 'g')) = lower(regexp_replace(v_name, '\s+', ' ', 'g'))) then
    raise exception 'a division with this name already exists' using errcode = '23505';
  end if;

  v_base := nullif(regexp_replace(lower(v_name), '[^a-z0-9]+', '-', 'g'), '');
  v_base := trim(both '-' from coalesce(v_base, 'division'));
  v_id := v_base;
  while exists (select 1 from public.divisions where id = v_id) loop
    v_n := v_n + 1;
    v_id := v_base || '-' || v_n;
  end loop;

  insert into public.divisions (id, name, manager_name, description, is_active)
  values (v_id, v_name, nullif(btrim(coalesce(p_manager_name, '')), ''),
          nullif(btrim(coalesce(p_description, '')), ''), true);
  return v_id;
end;
$$;

create or replace function public.update_division(p_id text, p_patch jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text;
begin
  if not public.has_permission('org.manage_divisions') then
    raise exception 'org.manage_divisions required' using errcode = '42501';
  end if;
  if not exists (select 1 from public.divisions where id = p_id) then
    raise exception 'division not found' using errcode = 'P0002';
  end if;
  if p_patch ? 'name' then
    v_name := btrim(coalesce(p_patch->>'name', ''));
    if length(v_name) < 2 or length(v_name) > 80 then
      raise exception 'division name must be 2 to 80 characters' using errcode = '22023';
    end if;
    if exists (select 1 from public.divisions
               where lower(regexp_replace(name, '\s+', ' ', 'g')) = lower(regexp_replace(v_name, '\s+', ' ', 'g'))
                 and id <> p_id) then
      raise exception 'a division with this name already exists' using errcode = '23505';
    end if;
  end if;

  -- Only name, manager_name and description can be changed here. is_active has its own function.
  update public.divisions set
    name = coalesce(v_name, name),
    manager_name = case when p_patch ? 'manager_name' then nullif(btrim(coalesce(p_patch->>'manager_name', '')), '') else manager_name end,
    description = case when p_patch ? 'description' then nullif(btrim(coalesce(p_patch->>'description', '')), '') else description end
  where id = p_id;
end;
$$;

create or replace function public.set_division_active(p_id text, p_active boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('org.manage_divisions') then
    raise exception 'org.manage_divisions required' using errcode = '42501';
  end if;
  if p_active is null then
    raise exception 'p_active is required' using errcode = '22023';
  end if;
  update public.divisions set is_active = p_active where id = p_id;
  if not found then
    raise exception 'division not found' using errcode = 'P0002';
  end if;
end;
$$;

revoke all on function public.create_division(text, text, text) from public, anon;
revoke all on function public.update_division(text, jsonb) from public, anon;
revoke all on function public.set_division_active(text, boolean) from public, anon;
grant execute on function public.create_division(text, text, text) to authenticated;
grant execute on function public.update_division(text, jsonb) to authenticated;
grant execute on function public.set_division_active(text, boolean) to authenticated;

-- 5. Read model: divisions with the departments and supervisory orgs that currently hold seats in them.
-- Derived through positions.division_id. Guarded to active employees (same pattern as 048 directory).
create or replace view public.v_division_structure
with (security_barrier = true) as
select
  d.id as division_id,
  d.name as division_name,
  d.manager_name,
  d.description,
  d.is_active,
  (select count(*) from public.positions p
     where p.division_id = d.id and p.status = 'active')::int as active_position_count,
  coalesce((select array_agg(distinct dep.name order by dep.name)
              from public.positions p join public.departments dep on dep.id = p.department_id
             where p.division_id = d.id and p.status = 'active'), '{}'::text[]) as department_names,
  coalesce((select array_agg(distinct o.name order by o.name)
              from public.positions p join public.supervisory_orgs o on o.id = p.supervisory_org_id
             where p.division_id = d.id and p.status = 'active'), '{}'::text[]) as supervisory_org_names
from public.divisions d
where private.is_staff();

revoke all on public.v_division_structure from anon;
grant select on public.v_division_structure to authenticated;
