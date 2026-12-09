-- Stages 2-5: Complete Lending Operations, Integrity, Reporting, Settings & Client Portal
-- Run AFTER 001_stage1_foundations.sql in Supabase Dashboard -> SQL Editor.
-- Safe to run multiple times (idempotent).

begin;

-- =========================================================
-- 1. Branches & System Settings
-- =========================================================
create table if not exists public.branches (
  id bigint generated always as identity primary key,
  name text not null unique,
  code text not null unique,
  address text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into public.branches (name, code, address)
values ('Head Office', 'HQ', 'Lusaka, Zambia')
on conflict (name) do nothing;

create table if not exists public.settings (
  id text primary key default 'default',
  company_name text not null default 'Trimeldal Financial Services',
  default_rate numeric(6,2) not null default 10.00,
  default_weeks integer not null default 4,
  repayment_frequency text not null default 'weekly' check (repayment_frequency in ('weekly','biweekly','monthly')),
  penalty_rate numeric(6,2) not null default 2.00,
  grace_days integer not null default 2,
  min_collateral_coverage numeric(6,2) not null default 100.00,
  officer_approval_limit numeric(14,2) not null default 5000.00,
  manager_approval_limit numeric(14,2) not null default 25000.00,
  updated_at timestamptz not null default now()
);

insert into public.settings (id) values ('default') on conflict (id) do nothing;

alter table public.branches enable row level security;
alter table public.settings enable row level security;

drop policy if exists "branches_read_auth" on public.branches;
create policy "branches_read_auth" on public.branches for select to authenticated using (true);

drop policy if exists "branches_admin_write" on public.branches;
create policy "branches_admin_write" on public.branches for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));

drop policy if exists "settings_read_auth" on public.settings;
create policy "settings_read_auth" on public.settings for select to authenticated using (true);

drop policy if exists "settings_admin_write" on public.settings;
create policy "settings_admin_write" on public.settings for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));

-- =========================================================
-- 2. Clients Enhancements & Duplicate Protection
-- =========================================================
create sequence if not exists public.client_id_seq start 1001;

alter table public.clients
  add column if not exists nrc_number text,
  add column if not exists address text,
  add column if not exists next_of_kin_name text,
  add column if not exists next_of_kin_phone text,
  add column if not exists next_of_kin_rel text,
  add column if not exists status text not null default 'active',
  add column if not exists id_doc_path text,
  add column if not exists monthly_income numeric(14,2) default 0,
  add column if not exists branch text default 'Head Office',
  add column if not exists user_id uuid references auth.users(id),
  add column if not exists created_by uuid default auth.uid(),
  add column if not exists updated_at timestamptz not null default now();

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'clients_status_check') then
    alter table public.clients add constraint clients_status_check check (status in ('active','inactive','blacklisted'));
  end if;
end $$;

create unique index if not exists idx_clients_nrc_unique
  on public.clients (lower(trim(nrc_number)))
  where nrc_number is not null and trim(nrc_number) <> '';

create or replace function public.assign_client_id()
returns trigger
language plpgsql
as $$
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'CL-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.client_id_seq')::text, 4, '0');
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_assign_client_id on public.clients;
create trigger trg_assign_client_id
before insert or update on public.clients
for each row execute function public.assign_client_id();

-- =========================================================
-- 3. Loans Workflow, Database IDs & Repayment Schedule
-- =========================================================
create sequence if not exists public.loan_id_seq start 1001;

alter table public.loans
  add column if not exists status text not null default 'active',
  add column if not exists purpose text,
  add column if not exists assessed_by text,
  add column if not exists assessed_at timestamptz,
  add column if not exists assessment_notes text,
  add column if not exists risk_score integer,
  add column if not exists approved_by text,
  add column if not exists approved_at timestamptz,
  add column if not exists disbursed_by text,
  add column if not exists disbursed_at timestamptz,
  add column if not exists disbursement_method text,
  add column if not exists disbursement_ref text,
  add column if not exists branch text default 'Head Office',
  add column if not exists parent_loan_id text,
  add column if not exists agreement_accepted boolean not null default false,
  add column if not exists penalty_accrued numeric(14,2) not null default 0,
  add column if not exists created_by uuid default auth.uid(),
  add column if not exists updated_at timestamptz not null default now();

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'loans_status_check') then
    alter table public.loans add constraint loans_status_check
      check (status in ('draft','submitted','assessed','approved','disbursed','active','overdue','cleared','restructured','rejected'));
  end if;
end $$;

create or replace function public.assign_loan_id()
returns trigger
language plpgsql
as $$
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'TVL-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.loan_id_seq')::text, 4, '0');
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_assign_loan_id on public.loans;
create trigger trg_assign_loan_id
before insert or update on public.loans
for each row execute function public.assign_loan_id();

create table if not exists public.repayment_schedule (
  id bigint generated always as identity primary key,
  loan_id text not null references public.loans(id) on delete cascade,
  installment_no integer not null,
  due_date date not null,
  principal_due numeric(14,2) not null,
  interest_due numeric(14,2) not null,
  penalty_due numeric(14,2) not null default 0,
  total_due numeric(14,2) not null,
  paid_amount numeric(14,2) not null default 0,
  status text not null default 'pending' check (status in ('pending','partial','paid','overdue')),
  unique (loan_id, installment_no)
);

alter table public.repayment_schedule enable row level security;

drop policy if exists "schedule_staff_read" on public.repayment_schedule;
create policy "schedule_staff_read" on public.repayment_schedule for select to authenticated
using (
  public.current_staff_role() in ('admin','manager','loan_officer','cashier')
  or exists (
    select 1 from public.loans l join public.clients c on c.id = l.client_id
    where l.id = repayment_schedule.loan_id and c.user_id = auth.uid()
  )
);

drop policy if exists "schedule_staff_write" on public.repayment_schedule;
create policy "schedule_staff_write" on public.repayment_schedule for all to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'))
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

-- =========================================================
-- 4. Repayments Integrity: Auto Receipts, No Silent Edits, Locking RPCs
-- =========================================================
create sequence if not exists public.receipt_seq start 100001;

alter table public.repayments
  add column if not exists is_reversal boolean not null default false,
  add column if not exists reversal_of_id uuid,
  add column if not exists reversal_reason text,
  add column if not exists reversed_by text,
  add column if not exists reversed_at timestamptz,
  add column if not exists created_by uuid default auth.uid();

create or replace function public.assign_receipt_no()
returns trigger
language plpgsql
as $$
begin
  if new.receipt is null or trim(new.receipt) = '' then
    new.receipt := 'RCP-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.receipt_seq')::text, 6, '0');
  end if;
  return new;
end;
$$;

drop trigger if exists trg_assign_receipt_no on public.repayments;
create trigger trg_assign_receipt_no
before insert on public.repayments
for each row execute function public.assign_receipt_no();

create or replace function public.prevent_repayment_mutation()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Posted repayments cannot be edited or deleted; use a reversal entry.';
end;
$$;

drop trigger if exists trg_prevent_repayment_mutation on public.repayments;
create trigger trg_prevent_repayment_mutation
before update or delete on public.repayments
for each row execute function public.prevent_repayment_mutation();

-- =========================================================
-- 5. Collateral Status & Photos + Cashbook + Communications
-- =========================================================
alter table public.collateral
  add column if not exists status text not null default 'held',
  add column if not exists photo_path text,
  add column if not exists released_at timestamptz,
  add column if not exists released_by text,
  add column if not exists release_notes text,
  add column if not exists created_at timestamptz not null default now();

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'collateral_status_check') then
    alter table public.collateral add constraint collateral_status_check
      check (status in ('held','released','seized'));
  end if;
end $$;

create table if not exists public.cashbook_entries (
  id bigint generated always as identity primary key,
  entry_date date not null default current_date,
  entry_type text not null check (entry_type in ('opening_float','disbursement','repayment','reversal','expense','adjustment')),
  amount numeric(14,2) not null,
  method text not null default 'Cash',
  reference text,
  description text,
  branch text default 'Head Office',
  created_by text,
  created_at timestamptz not null default now()
);

alter table public.cashbook_entries enable row level security;

drop policy if exists "cashbook_staff_select" on public.cashbook_entries;
create policy "cashbook_staff_select" on public.cashbook_entries for select to authenticated
using (public.current_staff_role() in ('admin','manager','cashier'));

drop policy if exists "cashbook_staff_insert" on public.cashbook_entries;
create policy "cashbook_staff_insert" on public.cashbook_entries for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','cashier'));

create table if not exists public.client_communications (
  id bigint generated always as identity primary key,
  client_id text not null references public.clients(id) on delete cascade,
  loan_id text,
  channel text not null check (channel in ('sms','whatsapp','call','email','in_person')),
  message text not null,
  logged_by text,
  created_at timestamptz not null default now()
);

alter table public.client_communications enable row level security;

drop policy if exists "comms_staff_all" on public.client_communications;
create policy "comms_staff_all" on public.client_communications for all to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'))
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

-- =========================================================
-- 6. Transactional RPCs (Disburse, Record Repayment, Reverse Repayment)
-- =========================================================
create or replace function public.disburse_loan(
  p_loan_id text,
  p_method text default 'Cash',
  p_ref text default null,
  p_disbursed_on date default current_date
)
returns public.loans
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.current_staff_role();
  v_staff text;
  v_loan public.loans;
  v_total numeric(14,2);
  v_prin_inst numeric(14,2);
  v_int_inst numeric(14,2);
  v_inst numeric(14,2);
  i integer;
begin
  if v_role not in ('admin','manager','cashier') then
    raise exception 'Only admin, manager, or cashier can disburse loans.';
  end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;

  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found then raise exception 'Loan % not found.', p_loan_id; end if;
  if v_loan.status not in ('approved','submitted','assessed','draft') then
    raise exception 'Loan % cannot be disbursed from status %.', p_loan_id, v_loan.status;
  end if;

  update public.loans
  set status = 'active',
      loan_date = coalesce(p_disbursed_on, loan_date),
      disbursed_by = coalesce(v_staff, 'Staff'),
      disbursed_at = now(),
      disbursement_method = coalesce(p_method, 'Cash'),
      disbursement_ref = p_ref,
      updated_at = now()
  where id = p_loan_id
  returning * into v_loan;

  delete from public.repayment_schedule where loan_id = p_loan_id;
  v_total := round(v_loan.principal * (1 + (v_loan.rate / 100.0) * v_loan.weeks), 2);
  v_prin_inst := round(v_loan.principal / v_loan.weeks, 2);
  v_inst := round(v_total / v_loan.weeks, 2);
  v_int_inst := v_inst - v_prin_inst;

  for i in 1..v_loan.weeks loop
    insert into public.repayment_schedule (
      loan_id, installment_no, due_date, principal_due, interest_due, total_due
    ) values (
      p_loan_id, i, v_loan.loan_date + (i * 7), v_prin_inst, v_int_inst, v_inst
    );
  end loop;

  insert into public.cashbook_entries (entry_date, entry_type, amount, method, reference, description, branch, created_by)
  values (v_loan.loan_date, 'disbursement', -v_loan.principal, coalesce(p_method,'Cash'), coalesce(p_ref, p_loan_id), 'Loan disbursement ' || p_loan_id, v_loan.branch, v_staff);

  return v_loan;
end;
$$;

create or replace function public.record_repayment(
  p_loan_id text,
  p_amount numeric,
  p_method text default 'Cash',
  p_paid_on date default current_date
)
returns public.repayments
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.current_staff_role();
  v_staff text;
  v_loan public.loans;
  v_total_due numeric(14,2);
  v_paid_so_far numeric(14,2);
  v_outstanding numeric(14,2);
  v_rep public.repayments;
  v_rem numeric(14,2);
  sch record;
  v_apply numeric(14,2);
begin
  if v_role not in ('admin','manager','loan_officer','cashier') then
    raise exception 'Permission denied to record repayments.';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Repayment amount must be greater than zero.';
  end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;
  select * into v_loan from public.loans where id = p_loan_id for update;
  if not found then raise exception 'Loan % not found.', p_loan_id; end if;

  v_total_due := round(v_loan.principal * (1 + (v_loan.rate / 100.0) * v_loan.weeks), 2) + coalesce(v_loan.penalty_accrued, 0);
  select coalesce(sum(amount), 0) into v_paid_so_far from public.repayments where loan_id = p_loan_id;
  v_outstanding := greatest(0, v_total_due - v_paid_so_far);

  if p_amount > v_outstanding + 0.01 then
    raise exception 'Overpayment rejected: outstanding balance is ZMW %.', v_outstanding;
  end if;

  insert into public.repayments (loan_id, amount, method, paid_on, received_by, created_by)
  values (p_loan_id, round(p_amount, 2), coalesce(p_method, 'Cash'), coalesce(p_paid_on, current_date), coalesce(v_staff, 'Staff'), auth.uid())
  returning * into v_rep;

  -- Allocate payment across schedule rows
  v_rem := round(p_amount, 2);
  for sch in
    select * from public.repayment_schedule
    where loan_id = p_loan_id and status <> 'paid'
    order by installment_no asc
    for update
  loop
    exit when v_rem <= 0;
    v_apply := least(v_rem, sch.total_due + sch.penalty_due - sch.paid_amount);
    if v_apply > 0 then
      update public.repayment_schedule
      set paid_amount = paid_amount + v_apply,
          status = case when paid_amount + v_apply >= total_due + penalty_due - 0.01 then 'paid' else 'partial' end
      where id = sch.id;
      v_rem := v_rem - v_apply;
    end if;
  end loop;

  if v_outstanding - p_amount <= 0.01 then
    update public.loans set status = 'cleared', updated_at = now() where id = p_loan_id;
  end if;

  insert into public.cashbook_entries (entry_date, entry_type, amount, method, reference, description, branch, created_by)
  values (v_rep.paid_on, 'repayment', v_rep.amount, v_rep.method, v_rep.receipt, 'Repayment for ' || p_loan_id, v_loan.branch, v_staff);

  return v_rep;
end;
$$;

create or replace function public.reverse_repayment(
  p_repayment_id uuid,
  p_reason text
)
returns public.repayments
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.current_staff_role();
  v_staff text;
  v_orig public.repayments;
  v_loan public.loans;
  v_rev public.repayments;
begin
  if v_role not in ('admin','manager') then
    raise exception 'Only admin or manager can reverse repayments.';
  end if;
  if p_reason is null or trim(p_reason) = '' then
    raise exception 'A reversal reason is required.';
  end if;

  select full_name into v_staff from public.staff where user_id = auth.uid() limit 1;
  select * into v_orig from public.repayments where id = p_repayment_id;
  if not found then raise exception 'Repayment not found.'; end if;
  if v_orig.is_reversal or v_orig.amount <= 0 then
    raise exception 'Cannot reverse a reversal entry.';
  end if;
  if exists (select 1 from public.repayments where reversal_of_id = p_repayment_id) then
    raise exception 'Repayment has already been reversed.';
  end if;

  select * into v_loan from public.loans where id = v_orig.loan_id for update;

  insert into public.repayments (
    loan_id, amount, method, paid_on, received_by, is_reversal, reversal_of_id, reversal_reason, reversed_by, reversed_at, created_by
  ) values (
    v_orig.loan_id, -v_orig.amount, v_orig.method, current_date, coalesce(v_staff,'Staff'), true, p_repayment_id, trim(p_reason), v_staff, now(), auth.uid()
  ) returning * into v_rev;

  if v_loan.status = 'cleared' then
    update public.loans set status = 'active', updated_at = now() where id = v_loan.id;
  end if;

  insert into public.cashbook_entries (entry_date, entry_type, amount, method, reference, description, branch, created_by)
  values (current_date, 'reversal', v_rev.amount, v_orig.method, v_rev.receipt, 'Reversal of ' || v_orig.receipt || ': ' || trim(p_reason), v_loan.branch, v_staff);

  return v_rev;
end;
$$;

revoke all on function public.disburse_loan(text,text,text,date) from public;
grant execute on function public.disburse_loan(text,text,text,date) to authenticated;
revoke all on function public.record_repayment(text,numeric,text,date) from public;
grant execute on function public.record_repayment(text,numeric,text,date) to authenticated;
revoke all on function public.reverse_repayment(uuid,text) from public;
grant execute on function public.reverse_repayment(uuid,text) to authenticated;

-- =========================================================
-- 7. Reporting Views (Scalable Server-Side Totals & Income)
-- =========================================================
create or replace view public.v_loan_summary as
select
  l.id,
  l.client_id,
  c.name as client_name,
  c.phone as client_phone,
  l.loan_date,
  l.principal,
  l.rate,
  l.weeks,
  l.status,
  l.branch,
  round(l.principal * (1 + (l.rate / 100.0) * l.weeks), 2) as total_due,
  round(l.principal * (l.rate / 100.0) * l.weeks, 2) as interest_total,
  coalesce(l.penalty_accrued, 0) as penalty_accrued,
  coalesce(r.paid, 0) as paid,
  greatest(0, round(l.principal * (1 + (l.rate / 100.0) * l.weeks), 2) + coalesce(l.penalty_accrued, 0) - coalesce(r.paid, 0)) as outstanding
from public.loans l
left join public.clients c on c.id = l.client_id
left join (
  select loan_id, sum(amount) as paid from public.repayments group by loan_id
) r on r.loan_id = l.id;

create or replace view public.v_interest_income as
select
  to_char(l.loan_date, 'YYYY-MM') as month,
  count(*) as loans_count,
  sum(l.principal) as total_principal,
  sum(round(l.principal * (l.rate / 100.0) * l.weeks, 2)) as projected_interest,
  sum(coalesce(l.penalty_accrued, 0)) as penalties
from public.loans l
where l.status not in ('draft','rejected')
group by 1
order by 1 desc;

-- =========================================================
-- 8. Attach Audit Triggers to New Tables & Storage Bucket
-- =========================================================
do $$
declare t text;
begin
  foreach t in array array['branches','settings','cashbook_entries']
  loop
    execute format('drop trigger if exists trg_audit_%I on public.%I', t, t);
    execute format('create trigger trg_audit_%I after insert or update or delete on public.%I for each row execute function public.log_audit_event()', t, t);
  end loop;
end $$;

insert into storage.buckets (id, name, public)
values ('collateral-docs', 'collateral-docs', false)
on conflict (id) do nothing;

drop policy if exists "collateral_docs_auth_read" on storage.objects;
create policy "collateral_docs_auth_read" on storage.objects for select to authenticated
using (bucket_id = 'collateral-docs' and public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

drop policy if exists "collateral_docs_auth_write" on storage.objects;
create policy "collateral_docs_auth_write" on storage.objects for insert to authenticated
with check (bucket_id = 'collateral-docs' and public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

commit;
