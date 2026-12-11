-- =========================================================
-- 009: Expense references, payment references and request links
-- Each expenditure gets an EXP number when it is requested, a PAY number
-- when it is paid, and the management request it belongs to (via its project).
-- =========================================================

alter table public.project_expenses
  add column if not exists expense_ref text unique,
  add column if not exists payment_ref text unique,
  add column if not exists request_id text references public.management_requests(id);

create sequence if not exists public.project_expense_ref_seq start 1;
create sequence if not exists public.project_payment_ref_seq start 1;

create or replace function public.project_expense_fill_refs()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.expense_ref is null then
    new.expense_ref := 'EXP-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.project_expense_ref_seq')::text, 3, '0');
  end if;
  if new.request_id is null then
    select request_id into new.request_id from public.projects where id = new.project_id;
  end if;
  return new;
end $$;

drop trigger if exists project_expense_fill_refs on public.project_expenses;
create trigger project_expense_fill_refs
  before insert on public.project_expenses
  for each row execute function public.project_expense_fill_refs();

-- Backfill existing expenditure rows (oldest first)
do $$
declare r record;
begin
  for r in select id from public.project_expenses where expense_ref is null order by id loop
    update public.project_expenses
      set expense_ref = 'EXP-' || to_char(created_at,'YYYY') || '-' || lpad(nextval('public.project_expense_ref_seq')::text, 3, '0')
      where id = r.id;
  end loop;
end $$;

update public.project_expenses e
  set request_id = p.request_id
  from public.projects p
  where p.id = e.project_id and e.request_id is null and p.request_id is not null;

-- Traceability only: link TRI-PROJ-003 expenses to REQ-2026-002 without changing
-- projects.request_id (that column is unique and already used by TRI-PROJ-002).
-- No totals, budgets or reports read this column.
update public.project_expenses
  set request_id = 'REQ-2026-002'
  where project_id = 'TRI-PROJ-003' and request_id is null
    and exists (select 1 from public.management_requests where id = 'REQ-2026-002');

do $$
declare r record;
begin
  for r in select id from public.project_expenses where status = 'paid' and payment_ref is null order by paid_at nulls last, id loop
    update public.project_expenses
      set payment_ref = 'PAY-' || to_char(coalesce(paid_at, now()),'YYYY') || '-' || lpad(nextval('public.project_payment_ref_seq')::text, 3, '0')
      where id = r.id;
  end loop;
end $$;

-- Assign a payment reference when an approved expenditure is paid.
-- The approved-only check is kept from migration 007.
create or replace function public.mark_project_expense_paid(p_id bigint, p_receipt_path text default null)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_exp public.project_expenses;
begin
  if public.current_staff_role() not in ('admin','manager','cashier') then
    raise exception 'Only finance staff, managers or admins can record payments';
  end if;
  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'approved' then
    raise exception 'Only approved expenditure can be paid (current status: %)', v_exp.status;
  end if;

  update public.project_expenses
    set status = 'paid', paid_at = now(), receipt_path = coalesce(p_receipt_path, receipt_path),
        payment_ref = coalesce(payment_ref, 'PAY-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.project_payment_ref_seq')::text, 3, '0'))
    where id = p_id
    returning * into v_exp;

  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;
  return v_exp;
end $$;
