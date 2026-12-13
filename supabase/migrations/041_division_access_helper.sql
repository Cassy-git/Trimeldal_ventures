-- Phase 4 Step 3: fail-closed division access helper (no policy changes).
-- Division access comes only from a current position (positions.division_id, 033) that the signed-in
-- staff member holds through v_current_staff_org. Unmapped positions (division_id null), vacant seats,
-- expired assignments, suspended or terminated staff, and anonymous callers get no access.
-- Admin status grants no division access. Existing RLS policies are not changed here; they are wired to
-- this helper only after management approves the D-11 mapping.

create or replace function private.user_division_ids(p_user uuid)
returns setof text
language sql
stable
security definer
set search_path = public
as $$
  select distinct p.division_id
  from public.v_current_staff_org v
  join public.staff s on s.staff_id = v.staff_id
  join public.positions p on p.id = v.position_id
  where p_user is not null
    and s.user_id = p_user
    and p.division_id is not null;
$$;
revoke all on function private.user_division_ids(uuid) from public, anon, authenticated;

create or replace function public.has_division_access(p_division_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_division_id is not null
     and p_division_id in (select private.user_division_ids(auth.uid()));
$$;
revoke all on function public.has_division_access(text) from public, anon;
grant execute on function public.has_division_access(text) to authenticated;
