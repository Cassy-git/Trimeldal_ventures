-- Phases 1-5: Trimeldal Ventures Limited Enterprise Schema
-- Run AFTER 001_stage1_foundations.sql and 002_full_lending_system.sql.
-- Safe to run multiple times (idempotent). Preserves all existing data & permissions.

begin;

-- =========================================================
-- 1. Phase 1: Schema Cleanup & Tightened Role-Based RLS
-- =========================================================
-- Backfill legacy client columns into unified fields without deleting legacy columns
update public.clients
set nrc_number = coalesce(nullif(trim(nrc_number), ''), nullif(trim(nrc), '')),
    next_of_kin_name = coalesce(nullif(trim(next_of_kin_name), ''), nullif(trim(kin), '')),
    next_of_kin_phone = coalesce(nullif(trim(next_of_kin_phone), ''), nullif(trim(kin_phone), ''))
where (nrc_number is null and nrc is not null)
   or (next_of_kin_name is null and kin is not null)
   or (next_of_kin_phone is null and kin_phone is not null);

-- Sync legacy policy.min_cover into settings if policy exists
do $$
begin
  if to_regclass('public.policy') is not null then
    update public.settings s
    set min_collateral_coverage = coalesce((select min_cover from public.policy limit 1), s.min_collateral_coverage)
    where s.id = 'default';
  end if;
end $$;

-- Tighten RLS on clients, loans, collateral, targets
do $$
declare
  t text;
  pol record;
begin
  foreach t in array array['clients', 'loans', 'collateral', 'targets']
  loop
    for pol in select policyname from pg_policies where schemaname = 'public' and tablename = t
    loop
      execute format('drop policy if exists %I on public.%I', pol.policyname, t);
    end loop;
  end loop;
end $$;

-- Clients RLS
create policy "clients_select_staff_or_own" on public.clients for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier') or user_id = auth.uid());

create policy "clients_insert_staff" on public.clients for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "clients_update_staff" on public.clients for update to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer'))
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "clients_delete_admin" on public.clients for delete to authenticated
using (public.current_staff_role() = 'admin');

-- Loans RLS
create policy "loans_select_staff_or_own" on public.loans for select to authenticated
using (
  public.current_staff_role() in ('admin','manager','loan_officer','cashier')
  or exists (select 1 from public.clients c where c.id = loans.client_id and c.user_id = auth.uid())
);

create policy "loans_insert_staff" on public.loans for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "loans_update_staff" on public.loans for update to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'))
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

create policy "loans_delete_admin" on public.loans for delete to authenticated
using (public.current_staff_role() = 'admin');

-- Collateral RLS
create policy "collateral_select_staff" on public.collateral for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

create policy "collateral_insert_staff" on public.collateral for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "collateral_update_leadership" on public.collateral for update to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer'))
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "collateral_delete_admin" on public.collateral for delete to authenticated
using (public.current_staff_role() = 'admin');

-- Targets RLS
create policy "targets_select_staff" on public.targets for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

create policy "targets_write_admin" on public.targets for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));

-- =========================================================
-- 2. Phase 2: Shareholder Management (60% / 20% / 20%)
-- =========================================================
create table if not exists public.shareholders (
  id text primary key,
  full_name text not null unique,
  ownership_pct numeric(5,2) not null check (ownership_pct >= 0 and ownership_pct <= 100),
  email text,
  phone text,
  joined_on date not null default current_date,
  is_active boolean not null default true,
  notes text,
  created_at timestamptz not null default now()
);

-- Agreed shareholding structure: Castrol 60%, Myziel 20%, Fridah 20%
insert into public.shareholders (id, full_name, ownership_pct, email, notes)
values
  ('SH-CASTROL', 'Castrol Chilambe', 60.00, 'chilambecastrol2@gmail.com', 'Contributing capital shareholder'),
  ('SH-MYZIEL', 'Myziel Chilambe', 20.00, null, 'Joined without current capital contribution'),
  ('SH-FRIDAH', 'Fridah Chishimba', 20.00, 'fridahchishimba25@gmail.com', 'Joined without current capital contribution')
on conflict (id) do nothing;

create table if not exists public.shareholder_transactions (
  id bigint generated always as identity primary key,
  shareholder_id text not null references public.shareholders(id) on delete restrict,
  tx_date date not null default current_date,
  tx_type text not null check (tx_type in ('share_capital','shareholder_loan','loan_repayment','dividend')),
  amount numeric(14,2) not null check (amount > 0),
  method text not null default 'Bank Transfer',
  reference text,
  notes text,
  recorded_by text,
  created_at timestamptz not null default now()
);

alter table public.shareholders enable row level security;
alter table public.shareholder_transactions enable row level security;

drop policy if exists "shareholders_read_leadership" on public.shareholders;
create policy "shareholders_read_leadership" on public.shareholders for select to authenticated
using (public.current_staff_role() in ('admin','manager'));

drop policy if exists "shareholders_write_admin" on public.shareholders;
create policy "shareholders_write_admin" on public.shareholders for all to authenticated
using (public.current_staff_role() = 'admin')
with check (public.current_staff_role() = 'admin');

drop policy if exists "sh_tx_read_leadership" on public.shareholder_transactions;
create policy "sh_tx_read_leadership" on public.shareholder_transactions for select to authenticated
using (public.current_staff_role() in ('admin','manager'));

drop policy if exists "sh_tx_write_admin" on public.shareholder_transactions;
create policy "sh_tx_write_admin" on public.shareholder_transactions for all to authenticated
using (public.current_staff_role() = 'admin')
with check (public.current_staff_role() = 'admin');

-- View separating Ownership % from Capital Contributed % and Shareholder Loans
create or replace view public.v_shareholder_summary as
with totals as (
  select coalesce(sum(case when tx_type = 'share_capital' then amount else 0 end), 0) as total_capital
  from public.shareholder_transactions
)
select
  s.id,
  s.full_name,
  s.ownership_pct,
  s.email,
  s.phone,
  s.joined_on,
  s.notes,
  coalesce(sum(case when t.tx_type = 'share_capital' then t.amount else 0 end), 0) as share_capital_contributed,
  case when totals.total_capital > 0
    then round((coalesce(sum(case when t.tx_type = 'share_capital' then t.amount else 0 end), 0) / totals.total_capital) * 100, 2)
    else 0
  end as funding_pct,
  coalesce(sum(case when t.tx_type = 'shareholder_loan' then t.amount when t.tx_type = 'loan_repayment' then -t.amount else 0 end), 0) as shareholder_loan_balance,
  coalesce(sum(case when t.tx_type = 'dividend' then t.amount else 0 end), 0) as dividends_paid
from public.shareholders s
cross join totals
left join public.shareholder_transactions t on t.shareholder_id = s.id
group by s.id, s.full_name, s.ownership_pct, s.email, s.phone, s.joined_on, s.notes, totals.total_capital
order by s.ownership_pct desc, s.full_name asc;

-- =========================================================
-- 3. Phase 2 & 3: Divisions, Company Finance, Assets & Budgets
-- =========================================================
create table if not exists public.divisions (
  id text primary key,
  name text not null unique,
  manager_name text,
  description text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into public.divisions (id, name, manager_name, description)
values
  ('financial', 'Trimeldal Loans', 'Fridah Chishimba', 'Short-term lending, repayments and collateral management.'),
  ('investments', 'Trimeldal Investments', 'Castrol Chilambe', 'Capital investments, returns and portfolio holdings.'),
  ('insurance', 'Trimeldal Insurance', 'Fridah Chishimba', 'Insurance policies, premiums and claims.'),
  ('technologies', 'Trimeldal Technologies', 'Castrol Chilambe', 'Software, IT services and technical support.'),
  ('properties', 'Trimeldal Properties', 'Castrol Chilambe', 'Real estate, leasing and property development.'),
  ('agro', 'Trimeldal Agro', 'Castrol Chilambe', 'Farming operations and agribusiness.'),
  ('corporate', 'Corporate / Head Office', 'Castrol Chilambe', 'Shared company overheads, capital and administration.')
on conflict (id) do nothing;

create table if not exists public.division_budgets (
  id bigint generated always as identity primary key,
  division_id text not null references public.divisions(id) on delete cascade,
  period text not null,
  budget_income numeric(14,2) not null default 0,
  budget_expense numeric(14,2) not null default 0,
  target_notes text,
  created_at timestamptz not null default now(),
  unique (division_id, period)
);

create table if not exists public.company_transactions (
  id bigint generated always as identity primary key,
  tx_date date not null default current_date,
  division_id text not null references public.divisions(id) on delete restrict,
  category text not null check (category in ('income','expense','commitment','retained_earnings')),
  account_name text not null default 'Operating',
  amount numeric(14,2) not null check (amount > 0),
  method text not null default 'Bank Transfer',
  status text not null default 'posted' check (status in ('posted','pending','paid','cancelled')),
  reference text,
  description text not null,
  recorded_by text,
  created_at timestamptz not null default now()
);

create table if not exists public.assets_liabilities (
  id bigint generated always as identity primary key,
  item_type text not null check (item_type in ('asset','liability')),
  name text not null,
  division_id text not null references public.divisions(id) on delete restrict,
  value numeric(14,2) not null check (value >= 0),
  acquired_on date not null default current_date,
  status text not null default 'active' check (status in ('active','disposed','settled')),
  notes text,
  created_at timestamptz not null default now()
);

alter table public.divisions enable row level security;
alter table public.division_budgets enable row level security;
alter table public.company_transactions enable row level security;
alter table public.assets_liabilities enable row level security;

create policy "divisions_read_staff" on public.divisions for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
create policy "divisions_write_leadership" on public.divisions for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));

create policy "budgets_read_staff" on public.division_budgets for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
create policy "budgets_write_leadership" on public.division_budgets for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));

create policy "company_tx_read_leadership" on public.company_transactions for select to authenticated
using (public.current_staff_role() in ('admin','manager','cashier'));
create policy "company_tx_write_leadership" on public.company_transactions for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));

create policy "assets_read_leadership" on public.assets_liabilities for select to authenticated
using (public.current_staff_role() in ('admin','manager'));
create policy "assets_write_leadership" on public.assets_liabilities for all to authenticated
using (public.current_staff_role() in ('admin','manager'))
with check (public.current_staff_role() in ('admin','manager'));

-- =========================================================
-- 4. Phase 4: Projects & Tasks + Mobile Money Wallets
-- =========================================================
create table if not exists public.projects (
  id text primary key,
  name text not null,
  division_id text not null references public.divisions(id) on delete restrict,
  description text,
  owner_name text not null,
  budget numeric(14,2) not null default 0,
  actual_spend numeric(14,2) not null default 0,
  start_date date not null default current_date,
  due_date date not null,
  completion_pct integer not null default 0 check (completion_pct >= 0 and completion_pct <= 100),
  status text not null default 'planned' check (status in ('planned','in_progress','delayed','completed','on_hold')),
  doc_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create sequence if not exists public.project_id_seq start 101;
create or replace function public.assign_project_id()
returns trigger language plpgsql as $$
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'PRJ-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.project_id_seq')::text, 3, '0');
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists trg_assign_project_id on public.projects;
create trigger trg_assign_project_id before insert or update on public.projects
for each row execute function public.assign_project_id();

create table if not exists public.project_tasks (
  id bigint generated always as identity primary key,
  project_id text not null references public.projects(id) on delete cascade,
  title text not null,
  assignee text not null,
  due_date date not null,
  status text not null default 'pending' check (status in ('pending','in_progress','completed','blocked')),
  completion_pct integer not null default 0 check (completion_pct >= 0 and completion_pct <= 100),
  created_at timestamptz not null default now()
);

create table if not exists public.mobile_money_wallets (
  id bigint generated always as identity primary key,
  provider text not null,
  account_name text not null,
  account_number text not null unique,
  opening_balance numeric(14,2) not null default 0,
  current_balance numeric(14,2) not null default 0,
  last_reconciled_at timestamptz,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.mobile_money_reconciliations (
  id bigint generated always as identity primary key,
  wallet_id bigint not null references public.mobile_money_wallets(id) on delete cascade,
  rec_date date not null default current_date,
  system_balance numeric(14,2) not null,
  actual_balance numeric(14,2) not null,
  variance numeric(14,2) generated always as (actual_balance - system_balance) stored,
  notes text,
  reconciled_by text,
  created_at timestamptz not null default now()
);

alter table public.projects enable row level security;
alter table public.project_tasks enable row level security;
alter table public.mobile_money_wallets enable row level security;
alter table public.mobile_money_reconciliations enable row level security;

create policy "projects_read_staff" on public.projects for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
create policy "projects_write_leadership" on public.projects for all to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer'))
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "tasks_read_staff" on public.project_tasks for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
create policy "tasks_write_staff" on public.project_tasks for all to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer'))
with check (public.current_staff_role() in ('admin','manager','loan_officer'));

create policy "mm_wallets_read_staff" on public.mobile_money_wallets for select to authenticated
using (public.current_staff_role() in ('admin','manager','cashier'));
create policy "mm_wallets_write_leadership" on public.mobile_money_wallets for all to authenticated
using (public.current_staff_role() in ('admin','manager','cashier'))
with check (public.current_staff_role() in ('admin','manager','cashier'));

create policy "mm_rec_read_staff" on public.mobile_money_reconciliations for select to authenticated
using (public.current_staff_role() in ('admin','manager','cashier'));
create policy "mm_rec_write_staff" on public.mobile_money_reconciliations for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','cashier'));

-- =========================================================
-- 5. Phase 5: HR Profile Sync on public.staff
-- =========================================================
alter table public.staff
  add column if not exists phone text,
  add column if not exists address text,
  add column if not exists dob date,
  add column if not exists gender text,
  add column if not exists nationality text,
  add column if not exists em_name text,
  add column if not exists em_rel text,
  add column if not exists em_phone text,
  add column if not exists pref_name text,
  add column if not exists title text;

-- Attach audit triggers to all new enterprise tables
do $$
declare t text;
begin
  foreach t in array array['shareholders','shareholder_transactions','divisions','division_budgets','company_transactions','assets_liabilities','projects','project_tasks','mobile_money_wallets','mobile_money_reconciliations']
  loop
    execute format('drop trigger if exists trg_audit_%I on public.%I', t, t);
    execute format('create trigger trg_audit_%I after insert or update or delete on public.%I for each row execute function public.log_audit_event()', t, t);
  end loop;
end $$;

commit;
