-- Read-only data integrity validation (Phase 3, item 2).
-- Creates a temporary function only (no schema or data changes). Run in a session, then:
--   select * from pg_temp.validate_integrity();
-- Severity:
--   ERROR  = a broken rule. Must be fixed before release.
--   REVIEW = a legacy or unverified record, or a pending management decision (e.g. D-11).
--            Needs an authorised decision; it must not be fixed silently.

create or replace function pg_temp.validate_integrity()
returns table (severity text, check_name text, object_key text, detail text)
language plpgsql
stable
as $$
#variable_conflict use_column
declare
  r record;
  n bigint;
begin
  -- 1. Broken foreign keys (MATCH SIMPLE: a child row with any NULL key column is not checked).
  for r in
    select c.conname::text as conname,
           c.conrelid::regclass::text as child,
           c.confrelid::regclass::text as parent,
           (select string_agg(format('ch.%I is not null', a.attname), ' and ')
              from unnest(c.conkey) k join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k) as nn,
           (select string_agg(format('ch.%I = pa.%I', a.attname, b.attname), ' and ')
              from unnest(c.conkey, c.confkey) as m(ck, pk)
              join pg_attribute a on a.attrelid = c.conrelid and a.attnum = m.ck
              join pg_attribute b on b.attrelid = c.confrelid and b.attnum = m.pk) as eq
      from pg_constraint c
      join pg_namespace ns on ns.oid = c.connamespace
     where c.contype = 'f' and ns.nspname = 'public'
  loop
    execute format('select count(*) from %s ch where %s and not exists (select 1 from %s pa where %s)',
                   r.child, r.nn, r.parent, r.eq) into n;
    if n > 0 then
      return query select 'ERROR'::text, 'broken_foreign_key'::text, r.conname,
                          format('%s row(s) in %s reference a missing %s', n, r.child, r.parent);
    end if;
  end loop;

  -- 2. Staff identity and assignments.
  -- Duplicate logins are prevented by staff_pkey (user_id) and duplicate staff_id by staff_staff_id_key,
  -- so neither needs a check here.
  return query
    select 'ERROR'::text, 'overlapping_staff_position_assignment'::text, a.id::text,
           'overlaps another assignment of the same staff member to the same position'
      from public.position_assignments a
      join public.position_assignments b
        on b.staff_id = a.staff_id and b.position_id = a.position_id and b.id > a.id
     where daterange(a.effective_start, a.effective_end, '[]') && daterange(b.effective_start, b.effective_end, '[]');

  return query
    select 'ERROR'::text, 'overlapping_substantive_holders'::text, a.position_id::text,
           format('assignments %s and %s both hold this seat substantively at the same time', a.id, b.id)
      from public.position_assignments a
      join public.position_assignments b
        on b.position_id = a.position_id and b.id > a.id and b.staff_id <> a.staff_id
     where a.kind = 'substantive' and b.kind = 'substantive'
       and daterange(a.effective_start, a.effective_end, '[]') && daterange(b.effective_start, b.effective_end, '[]');

  -- 3. Organisational relationships.
  for r in
    with recursive walk(start_id, cur_id, depth) as (
      select o.id, o.parent_org_id, 1 from public.supervisory_orgs o where o.parent_org_id is not null
      union all
      select w.start_id, o.parent_org_id, w.depth + 1
        from walk w join public.supervisory_orgs o on o.id = w.cur_id
       where o.parent_org_id is not null and w.cur_id <> w.start_id and w.depth < 100
    )
    select distinct start_id::text as id from walk where cur_id = start_id
  loop
    return query select 'ERROR'::text, 'supervisory_org_cycle'::text, r.id, 'supervisory organisation is its own ancestor';
  end loop;

  for r in
    with recursive walk(start_id, cur_id, depth) as (
      select p.id, p.reports_to_position_id, 1 from public.positions p where p.reports_to_position_id is not null
      union all
      select w.start_id, p.reports_to_position_id, w.depth + 1
        from walk w join public.positions p on p.id = w.cur_id
       where p.reports_to_position_id is not null and w.cur_id <> w.start_id and w.depth < 100
    )
    select distinct start_id::text as id from walk where cur_id = start_id
  loop
    return query select 'ERROR'::text, 'reporting_line_cycle'::text, r.id, 'position reports (directly or indirectly) to itself';
  end loop;

  return query
    select 'REVIEW'::text, 'position_division_unassigned'::text, p.id::text,
           'position has no division_id (D-11 mapping is a management dependency)'
      from public.positions p where p.division_id is null;

  -- 4. Expenses (separation of duties and payment evidence).
  return query
    select 'ERROR'::text, 'expense_without_requester'::text, e.id::text,
           format('%s expense has no requester identity', e.status)
      from public.project_expenses e
     where e.status in ('approved', 'paid') and e.requested_by_user_id is null and e.requested_by is null;

  return query
    select 'ERROR'::text, 'expense_self_approved'::text, e.id::text,
           'requester and approver are the same user'
      from public.project_expenses e
     where e.decided_by_user_id is not null and e.decided_by_user_id = e.requested_by_user_id;

  return query
    select 'ERROR'::text, 'expense_paid_without_timestamp'::text, e.id::text,
           'expense is marked paid but paid_at is empty'
      from public.project_expenses e
     where e.status = 'paid' and e.paid_at is null;

  return query
    select 'REVIEW'::text, 'expense_paid_without_approver_id'::text, e.id::text,
           'paid expense has no decided_by_user_id (legacy record; approver cannot be verified)'
      from public.project_expenses e
     where e.status = 'paid' and e.decided_by_user_id is null;

  -- 5. Loans (approval and disbursement evidence).
  return query
    select 'REVIEW'::text, 'loan_without_originator'::text, l.id,
           'loan has no created_by; originator cannot be checked for disbursement'
      from public.loans l where l.created_by is null;

  return query
    select 'ERROR'::text, 'loan_self_approved'::text, l.id,
           'originator and approver are the same user'
      from public.loans l
     where l.approved_by_user_id is not null and l.approved_by_user_id = l.created_by;

  return query
    select 'REVIEW'::text, 'loan_approval_unverified'::text, l.id,
           format('loan is %s without approved_by_user_id (legacy; disbursement blocked until verified)', l.status)
      from public.loans l
     where l.status in ('approved', 'active') and l.approved_by_user_id is null;

  -- 6. Delegations of authority.
  return query
    select 'ERROR'::text, 'delegation_terms_invalid'::text, d.id::text,
           'delegation is self-delegated, self-granted, or longer than 30 days'
      from public.delegations d
     where d.delegate_staff_id = d.delegator_staff_id
        or d.granted_by = d.delegate_staff_id
        or d.effective_end - d.effective_start > 30;

  return query
    select 'REVIEW'::text, 'delegation_not_backed_by_delegator'::text, d.id::text,
           'live delegation whose delegator no longer holds approvals.delegate or the delegated permission'
      from public.delegations d
     where d.revoked_at is null and current_date between d.effective_start and d.effective_end
       and not (public.staff_holds_permission(d.delegator_staff_id, 'approvals.delegate')
                and public.staff_holds_permission(d.delegator_staff_id, d.permission_code));

  return query
    select 'REVIEW'::text, 'delegation_to_inactive_delegate'::text, d.id::text,
           'live delegation to a deactivated staff member (access is denied; record needs review)'
      from public.delegations d
      join public.staff s on s.staff_id = d.delegate_staff_id
     where d.revoked_at is null and current_date between d.effective_start and d.effective_end
       and not s.is_active;
end;
$$;
