-- 010: Guard projects.actual_spend (Phase 1.1)
--
-- actual_spend must equal the sum of paid project expenses. It is only written by
-- public.mark_project_expense_paid, which marks itself via a transaction-local setting.
-- Any other INSERT/UPDATE that changes actual_spend (for example a direct PATCH from the
-- API) is rejected, so spending cannot be recorded without an approved expense.
-- The legacy "Save Progress" spend field was removed from the UI in the same change.

create or replace function public.guard_project_actual_spend()
returns trigger
language plpgsql
set search_path = public as $$
begin
  if coalesce(current_setting('app.spend_writer', true), '') = 'mark_project_expense_paid' then
    return new;
  end if;

  if tg_op = 'INSERT' and new.actual_spend <> 0 then
    raise exception 'actual_spend can only be set by paying an approved expense';
  end if;

  if tg_op = 'UPDATE' and new.actual_spend is distinct from old.actual_spend then
    raise exception 'actual_spend can only be changed by paying an approved expense';
  end if;

  return new;
end $$;

drop trigger if exists trg_guard_project_actual_spend on public.projects;
create trigger trg_guard_project_actual_spend
  before insert or update on public.projects
  for each row execute function public.guard_project_actual_spend();

-- Same behaviour as migration 009, plus the marker the guard checks for.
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

  -- Mark this transaction as the only permitted writer of actual_spend (read by the guard above).
  perform set_config('app.spend_writer', 'mark_project_expense_paid', true);
  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;
  return v_exp;
end $$;
