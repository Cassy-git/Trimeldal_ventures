-- 053: Block self-edit of restricted pay and ID fields (D-01 follow-up).
-- Fixes a gap in 052: a user holding both people.read_confidential and people.edit_profile
-- could change their own salary, pay frequency, NRC, passport and TPIN.
-- Pay and ID edits now require the caller to be a different staff member. Contact and
-- personal fields keep the existing self-edit rule.

create or replace function public.update_staff_profile(p_staff uuid, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_is_self boolean := private.is_staff() and public.current_staff_id() = p_staff;
  v_can_edit boolean := private.is_staff() and public.has_permission('people.edit_profile');
  -- Never true for the caller's own record: employees cannot edit their own pay or IDs.
  v_can_pay boolean := private.is_staff() and not v_is_self
                       and public.has_permission('people.read_confidential')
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
