-- 029: the CEO can read and submit management requests.
-- 006 limited these policies to admin, manager, loan_officer and cashier, so the CEO
-- could not see requests that were waiting for the CEO step (for example, Castrol's REQ-2026-010).
-- Decision and approval rules are unchanged: decide_management_request() still controls status changes.

begin;

drop policy if exists "mgmt_req_read_staff" on public.management_requests;
create policy "mgmt_req_read_staff" on public.management_requests
for select to authenticated using (public.current_staff_role() in ('ceo','admin','manager','loan_officer','cashier'));

drop policy if exists "mgmt_req_insert_staff" on public.management_requests;
create policy "mgmt_req_insert_staff" on public.management_requests
for insert to authenticated
with check (public.current_staff_role() in ('ceo','admin','manager','loan_officer','cashier') and status = 'submitted');

commit;
