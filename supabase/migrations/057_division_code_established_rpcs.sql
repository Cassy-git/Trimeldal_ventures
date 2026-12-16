-- ---------------------------------------------------------------------------
-- 057: support code and established_on in create_division and update_division.
--  * Drops 3-arg create_division before creating 5-arg version with DEFAULT NULL
--    on new trailing parameters to avoid PostgreSQL overload ambiguity.
--  * Explicitly preserves postgres ownership, SECURITY DEFINER, search_path = public,
--    and authenticated-only execution.
--  * Trims and uppercases code before validation and insert/update.
--  * Preserves org.manage_divisions permission checks and audit_log triggers.
-- ---------------------------------------------------------------------------

drop function if exists public.create_division(text, text, text);

create function public.create_division(
  p_name text,
  p_manager_name text default null,
  p_description text default null,
  p_code text default null,
  p_established_on date default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_code text := nullif(upper(btrim(coalesce(p_code, ''))), '');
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
  if v_code is not null then
    if v_code !~ '^[A-Z0-9_-]{2,16}$' then
      raise exception 'division code must be 2 to 16 characters (letters, numbers, - or _)' using errcode = '22023';
    end if;
    if exists (select 1 from public.divisions where upper(btrim(code)) = v_code) then
      raise exception 'a division with this code already exists' using errcode = '23505';
    end if;
  end if;

  v_base := nullif(regexp_replace(lower(v_name), '[^a-z0-9]+', '-', 'g'), '');
  v_base := trim(both '-' from coalesce(v_base, 'division'));
  v_id := v_base;
  while exists (select 1 from public.divisions where id = v_id) loop
    v_n := v_n + 1;
    v_id := v_base || '-' || v_n;
  end loop;

  insert into public.divisions (id, name, manager_name, description, is_active, code, established_on)
  values (
    v_id,
    v_name,
    nullif(btrim(coalesce(p_manager_name, '')), ''),
    nullif(btrim(coalesce(p_description, '')), ''),
    true,
    v_code,
    p_established_on
  );
  return v_id;
end;
$$;

alter function public.create_division(text, text, text, text, date) owner to postgres;

create or replace function public.update_division(p_id text, p_patch jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text;
  v_code text;
  v_est date;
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
  if p_patch ? 'code' then
    v_code := nullif(upper(btrim(coalesce(p_patch->>'code', ''))), '');
    if v_code is not null then
      if v_code !~ '^[A-Z0-9_-]{2,16}$' then
        raise exception 'division code must be 2 to 16 characters (letters, numbers, - or _)' using errcode = '22023';
      end if;
      if exists (select 1 from public.divisions where upper(btrim(code)) = v_code and id <> p_id) then
        raise exception 'a division with this code already exists' using errcode = '23505';
      end if;
    end if;
  end if;
  if p_patch ? 'established_on' then
    v_est := nullif(btrim(coalesce(p_patch->>'established_on', '')), '')::date;
  end if;

  update public.divisions set
    name = coalesce(v_name, name),
    manager_name = case when p_patch ? 'manager_name' then nullif(btrim(coalesce(p_patch->>'manager_name', '')), '') else manager_name end,
    description = case when p_patch ? 'description' then nullif(btrim(coalesce(p_patch->>'description', '')), '') else description end,
    code = case when p_patch ? 'code' then v_code else code end,
    established_on = case when p_patch ? 'established_on' then v_est else established_on end
  where id = p_id;
end;
$$;

alter function public.update_division(text, jsonb) owner to postgres;

revoke all on function public.create_division(text, text, text, text, date) from public, anon;
grant execute on function public.create_division(text, text, text, text, date) to authenticated;
revoke all on function public.update_division(text, jsonb) from public, anon;
grant execute on function public.update_division(text, jsonb) to authenticated;
