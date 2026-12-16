-- ---------------------------------------------------------------------------
-- 060: job profiles (DRAFT until applied to Dev).
-- A job profile describes the work. It grants no approval authority; authority stays in 059.
--  * Reads: every active employee (private.is_staff()).
--  * Writes: only through save_job_profile(), which checks org.manage_positions on the server.
--    No insert, update or delete policy is granted to authenticated.
--  * Audited by the generic trigger log_audit_event() (same as departments, 043).
--  * positions.job_profile_id is added NULLABLE. Linking an existing position changes the position,
--    so it is not done here; it belongs to the position approval flow (059).
-- ---------------------------------------------------------------------------

create table if not exists public.job_profiles (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  job_family text not null,
  management_level text not null,
  compensation_grade text,
  minimum_experience_years integer,
  responsibilities text[] not null default '{}',
  required_qualifications text[] not null default '{}',
  skills text[] not null default '{}',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint job_profiles_name_len check (char_length(btrim(name)) between 2 and 80),
  constraint job_profiles_family_len check (char_length(btrim(job_family)) between 2 and 60),
  constraint job_profiles_level_check check (management_level in ('Executive','Senior management','Middle management','Supervisory','Operational')),
  constraint job_profiles_grade_len check (compensation_grade is null or char_length(btrim(compensation_grade)) between 1 and 30),
  constraint job_profiles_experience_check check (minimum_experience_years is null or minimum_experience_years between 0 and 60)
);

create unique index if not exists job_profiles_name_key on public.job_profiles (lower(btrim(name)));

alter table public.positions add column if not exists job_profile_id uuid references public.job_profiles(id);
create index if not exists positions_job_profile_idx on public.positions (job_profile_id);

alter table public.job_profiles enable row level security;

drop policy if exists job_profiles_read on public.job_profiles;
create policy job_profiles_read on public.job_profiles for select to authenticated
  using (private.is_staff());

revoke all on public.job_profiles from anon, authenticated;
grant select on public.job_profiles to authenticated;

drop trigger if exists trg_audit_job_profiles on public.job_profiles;
create trigger trg_audit_job_profiles after insert or update or delete on public.job_profiles
  for each row execute function public.log_audit_event();

-- Validates one list field (responsibilities, qualifications, skills) and returns trimmed, non-empty items.
create or replace function private.job_profile_list(p_value jsonb, p_field text)
returns text[]
language plpgsql
immutable
set search_path = public
as $$
declare
  v_out text[];
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return '{}';
  end if;
  if jsonb_typeof(p_value) <> 'array' then
    raise exception '% must be a list', p_field using errcode = '22023';
  end if;
  select coalesce(array_agg(x), '{}') into v_out
  from (select btrim(value) as x from jsonb_array_elements_text(p_value)) s
  where x <> '';
  if cardinality(v_out) > 30 then
    raise exception '% can have at most 30 items', p_field using errcode = '22023';
  end if;
  if exists (select 1 from unnest(v_out) u where char_length(u) > 300) then
    raise exception 'each item in % must be 300 characters or fewer', p_field using errcode = '22023';
  end if;
  return v_out;
end;
$$;

-- Creates a job profile (p_id null) or updates one. Returns the profile id.
create or replace function public.save_job_profile(p_id uuid, p_data jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_data->>'name', ''));
  v_family text := btrim(coalesce(p_data->>'job_family', ''));
  v_level text := btrim(coalesce(p_data->>'management_level', ''));
  v_grade text := nullif(btrim(coalesce(p_data->>'compensation_grade', '')), '');
  v_years integer := nullif(p_data->>'minimum_experience_years', '')::integer;
  v_active boolean := coalesce((p_data->>'is_active')::boolean, true);
  v_resp text[] := private.job_profile_list(p_data->'responsibilities', 'responsibilities');
  v_qual text[] := private.job_profile_list(p_data->'required_qualifications', 'required qualifications');
  v_skills text[] := private.job_profile_list(p_data->'skills', 'skills');
  v_id uuid := p_id;
begin
  if not public.has_permission('org.manage_positions') then
    raise exception 'org.manage_positions required' using errcode = '42501';
  end if;
  if length(v_name) < 2 or length(v_name) > 80 then
    raise exception 'job profile name must be 2 to 80 characters' using errcode = '22023';
  end if;
  if length(v_family) < 2 or length(v_family) > 60 then
    raise exception 'job family must be 2 to 60 characters' using errcode = '22023';
  end if;
  if v_level not in ('Executive','Senior management','Middle management','Supervisory','Operational') then
    raise exception 'choose a valid management level' using errcode = '22023';
  end if;
  if exists (select 1 from public.job_profiles jp
             where lower(btrim(jp.name)) = lower(v_name) and jp.id is distinct from p_id) then
    raise exception 'a job profile with this name already exists' using errcode = '23505';
  end if;

  if p_id is null then
    insert into public.job_profiles (name, job_family, management_level, compensation_grade, minimum_experience_years,
                                     responsibilities, required_qualifications, skills, is_active)
    values (v_name, v_family, v_level, v_grade, v_years, v_resp, v_qual, v_skills, v_active)
    returning id into v_id;
  else
    update public.job_profiles
       set name = v_name, job_family = v_family, management_level = v_level, compensation_grade = v_grade,
           minimum_experience_years = v_years, responsibilities = v_resp, required_qualifications = v_qual,
           skills = v_skills, is_active = v_active, updated_at = now()
     where id = p_id;
    if not found then
      raise exception 'job profile not found' using errcode = 'P0002';
    end if;
  end if;
  return v_id;
end;
$$;

revoke all on function public.save_job_profile(uuid, jsonb) from public, anon;
grant execute on function public.save_job_profile(uuid, jsonb) to authenticated;
