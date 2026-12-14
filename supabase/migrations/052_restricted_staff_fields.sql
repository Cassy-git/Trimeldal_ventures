-- ---------------------------------------------------------------------------
-- 052: restricted staff fields (D-01).
-- Compensation, identity numbers, marital status and place of birth were kept only in browser localStorage,
-- so the database could not protect them. They now live in restricted staff columns that no authenticated
-- user can select directly (051 column grants exclude them).
--
-- 1. Columns added to public.staff (all nullable; no existing rows change).
-- 2. Writes to those columns are only allowed through update_staff_profile(). A trigger rejects any direct
--    UPDATE that changes them, because a table-level UPDATE grant would otherwise bypass the function.
-- 3. get_staff_confidential(): contact, marital status, place of birth, compensation and IDs for the
--    employee's own record (read-only) or for people.read_confidential. Other callers are denied.
-- 4. update_staff_profile(): marital status and place of birth follow the contact rule. Compensation and IDs
--    require BOTH people.read_confidential and people.edit_profile, and the caller's own record does not qualify.
-- Titles grant nothing: only permissions in permission_catalog are checked.
-- ---------------------------------------------------------------------------

-- 1. Restricted columns.
alter table public.staff
  add column if not exists marital_status text,
  add column if not exists place_of_birth text,
  add column if not exists salary numeric(14,2),
  add column if not exists pay_frequency text,
  add column if not exists nrc text,
  add column if not exists passport_no text,
  add column if not exists tax_tpin text;

-- 2. Write guard. The function sets the transaction-local flag before it updates these columns.
create or replace function public.guard_staff_restricted_fields()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if (new.marital_status, new.place_of_birth, new.salary, new.pay_frequency, new.nrc, new.passport_no, new.tax_tpin)
     is distinct from
     (old.marital_status, old.place_of_birth, old.salary, old.pay_frequency, old.nrc, old.passport_no, old.tax_tpin)
     and coalesce(current_setting('tv.staff_restricted_write', true), '') <> 'on' then
    raise exception 'restricted staff fields must be changed through update_staff_profile()' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists staff_restricted_fields_guard on public.staff;
create trigger staff_restricted_fields_guard
  before update on public.staff
  for each row execute function public.guard_staff_restricted_fields();

-- 3. Confidential read. Every call is audited, granted or denied.
create or replace function public.get_staff_confidential(p_staff uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_own boolean := private.is_staff() and public.current_staff_id() = p_staff;
  v_conf boolean := private.is_staff() and public.has_permission('people.read_confidential');
  v_result jsonb;
begin
  insert into public.audit_log (table_name, record_id, action, new_data, actor_id, actor_role)
  values ('staff_confidential', p_staff::text, 'INSERT',
          jsonb_build_object('outcome', case when v_own or v_conf then 'GRANTED' else 'DENIED' end,
                             'own_record', v_own, 'restricted_pay_and_ids', v_conf),
          auth.uid(), public.current_staff_role());

  if not (v_own or v_conf) then
    return jsonb_build_object('denied', true, 'reason', 'people.read_confidential required');
  end if;

  -- Pay and IDs: the employee may read their own record (read-only). Everyone else needs people.read_confidential.
  select jsonb_build_object(
    'staff_id', s.staff_id,
    'email', s.email,
    'dob', s.dob,
    'gender', s.gender,
    'nationality', s.nationality,
    'phone', s.phone,
    'address', s.address,
    'em_name', s.em_name,
    'em_rel', s.em_rel,
    'em_phone', s.em_phone,
    'marital', s.marital_status,
    'pob', s.place_of_birth)
    || case when v_own or v_conf then jsonb_build_object(
         'salary', s.salary,
         'freq', s.pay_frequency,
         'nrc', s.nrc,
         'passport', s.passport_no,
         'tpin', s.tax_tpin) else '{}'::jsonb end
  into v_result
  from public.staff s
  where s.staff_id = p_staff;

  return coalesce(v_result, jsonb_build_object('denied', false, 'reason', 'not found'));
end;
$$;

revoke all on function public.get_staff_confidential(uuid) from public, anon;
grant execute on function public.get_staff_confidential(uuid) to authenticated;

-- 4. Profile update. Same contract as 051 (returns {denied} and keeps the audit row).
create or replace function public.update_staff_profile(p_staff uuid, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_is_self boolean := private.is_staff() and public.current_staff_id() = p_staff;
  v_can_edit boolean := private.is_staff() and public.has_permission('people.edit_profile');
  v_can_pay boolean := private.is_staff() and public.has_permission('people.read_confidential')
                       and public.has_permission('people.edit_profile');
  v_touches_pay boolean := p_patch ?| array['salary', 'pay_frequency', 'nrc', 'passport_no', 'tax_tpin'];
  v_fields jsonb;
begin
  if not ((v_is_self or v_can_edit) and (not v_touches_pay or v_can_pay)) then
    insert into public.audit_log (table_name, record_id, action, new_data, actor_id, actor_role)
    values ('staff_profile', p_staff::text, 'UPDATE',
            jsonb_build_object('outcome', 'DENIED', 'restricted_pay_or_ids', v_touches_pay),
            auth.uid(), public.current_staff_role());
    return jsonb_build_object('denied', true, 'message', 'people.edit_profile required');
  end if;

  select jsonb_agg(k) into v_fields from jsonb_object_keys(p_patch) k;

  -- Transaction-local flag that lets the guard trigger accept restricted columns for this update only.
  perform set_config('tv.staff_restricted_write', 'on', true);

  update public.staff s set
    email = case when p_patch ? 'email' then p_patch->>'email' else s.email end,
    phone = case when p_patch ? 'phone' then p_patch->>'phone' else s.phone end,
    address = case when p_patch ? 'address' then p_patch->>'address' else s.address end,
    dob = case when p_patch ? 'dob' then (p_patch->>'dob')::date else s.dob end,
    gender = case when p_patch ? 'gender' then p_patch->>'gender' else s.gender end,
    nationality = case when p_patch ? 'nationality' then p_patch->>'nationality' else s.nationality end,
    em_name = case when p_patch ? 'em_name' then p_patch->>'em_name' else s.em_name end,
    em_rel = case when p_patch ? 'em_rel' then p_patch->>'em_rel' else s.em_rel end,
    em_phone = case when p_patch ? 'em_phone' then p_patch->>'em_phone' else s.em_phone end,
    pref_name = case when p_patch ? 'pref_name' then p_patch->>'pref_name' else s.pref_name end,
    work_phone = case when p_patch ? 'work_phone' then p_patch->>'work_phone' else s.work_phone end,
    work_email = case when p_patch ? 'work_email' then p_patch->>'work_email' else s.work_email end,
    work_address = case when p_patch ? 'work_address' then p_patch->>'work_address' else s.work_address end,
    marital_status = case when p_patch ? 'marital_status' then p_patch->>'marital_status' else s.marital_status end,
    place_of_birth = case when p_patch ? 'place_of_birth' then p_patch->>'place_of_birth' else s.place_of_birth end,
    salary = case when p_patch ? 'salary' then (p_patch->>'salary')::numeric else s.salary end,
    pay_frequency = case when p_patch ? 'pay_frequency' then p_patch->>'pay_frequency' else s.pay_frequency end,
    nrc = case when p_patch ? 'nrc' then p_patch->>'nrc' else s.nrc end,
    passport_no = case when p_patch ? 'passport_no' then p_patch->>'passport_no' else s.passport_no end,
    tax_tpin = case when p_patch ? 'tax_tpin' then p_patch->>'tax_tpin' else s.tax_tpin end
  where s.staff_id = p_staff;

  perform set_config('tv.staff_restricted_write', '', true);

  if not found then
    return jsonb_build_object('denied', false, 'message', 'staff record not found');
  end if;

  insert into public.audit_log (table_name, record_id, action, new_data, actor_id, actor_role)
  values ('staff_profile', p_staff::text, 'UPDATE',
          jsonb_build_object('outcome', 'GRANTED', 'fields', v_fields, 'restricted_pay_or_ids', v_touches_pay),
          auth.uid(), public.current_staff_role());

  return jsonb_build_object('denied', false);
end;
$$;

revoke all on function public.update_staff_profile(uuid, jsonb) from public, anon;
grant execute on function public.update_staff_profile(uuid, jsonb) to authenticated;
