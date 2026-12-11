-- 007: Formal project management: reusable templates, stages (milestones), task ownership,
-- documents, expenditure approval, closure verification and notifications.
-- Company Registration is seeded as project TRI-PROJ-001.
-- Run AFTER 006_management_requests.sql. Safe to run multiple times (idempotent).
-- NOT applied automatically: review and run in the Supabase SQL editor.

begin;

-- =========================================================
-- 1. Projects: TRI-PROJ-NNN references, extra fields, closure status
-- =========================================================
create sequence if not exists public.tri_proj_seq start 1;

create or replace function public.assign_project_id()
returns trigger language plpgsql as $$
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'TRI-PROJ-' || lpad(nextval('public.tri_proj_seq')::text, 3, '0');
  end if;
  new.updated_at := now();
  return new;
end $$;

alter table public.projects
  add column if not exists template_id text,
  add column if not exists sponsor text,
  add column if not exists objective text,
  add column if not exists department text,
  add column if not exists closed_at timestamptz,
  add column if not exists closed_by text;

-- Deadlines and task dates may be "to be assigned" until management sets them.
alter table public.projects alter column due_date drop not null;

alter table public.projects drop constraint if exists projects_status_check;
alter table public.projects add constraint projects_status_check
  check (status in ('planned','in_progress','delayed','completed','on_hold','pending_closure'));

-- =========================================================
-- 2. Stages (milestones) and task ownership
-- =========================================================
create table if not exists public.project_stages (
  id bigint generated always as identity primary key,
  project_id text not null references public.projects(id) on delete cascade,
  stage_no integer not null,
  name text not null,
  status text not null default 'pending' check (status in ('pending','in_progress','completed')),
  due_date date,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (project_id, stage_no)
);

alter table public.project_tasks
  add column if not exists stage_id bigint references public.project_stages(id) on delete cascade,
  add column if not exists department text,
  add column if not exists priority text not null default 'medium' check (priority in ('high','medium','low')),
  add column if not exists start_date date,
  add column if not exists expected_output text,
  add column if not exists sort_order integer not null default 0,
  add column if not exists updated_at timestamptz not null default now();

alter table public.project_tasks alter column due_date drop not null;

create table if not exists public.project_task_comments (
  id bigint generated always as identity primary key,
  task_id bigint not null references public.project_tasks(id) on delete cascade,
  author text,
  body text not null,
  created_at timestamptz not null default now()
);

-- =========================================================
-- 3. Documents (one folder per stage of the registration file)
-- =========================================================
create table if not exists public.project_documents (
  id bigint generated always as identity primary key,
  project_id text not null references public.projects(id) on delete cascade,
  folder text not null,
  document_name text not null,
  is_required boolean not null default true,
  status text not null default 'required' check (status in ('required','uploaded')),
  task_id bigint references public.project_tasks(id) on delete set null,
  file_path text,
  uploaded_by text,
  uploaded_at timestamptz,
  created_at timestamptz not null default now()
);

-- =========================================================
-- 4. Expenditure approval and payments
-- =========================================================
create table if not exists public.project_expenses (
  id bigint generated always as identity primary key,
  project_id text not null references public.projects(id) on delete cascade,
  description text not null,
  payee text,
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'pending' check (status in ('pending','approved','rejected','paid')),
  requested_by text,
  requested_by_user_id uuid default auth.uid(),
  decided_by text,
  decided_by_user_id uuid,
  decided_at timestamptz,
  decision_comment text,
  paid_at timestamptz,
  receipt_path text,
  created_at timestamptz not null default now()
);

-- =========================================================
-- 5. Closure requests (project completes only after management verification)
-- =========================================================
create table if not exists public.project_closure_requests (
  id bigint generated always as identity primary key,
  project_id text not null references public.projects(id) on delete cascade,
  submitted_by text,
  submitted_by_user_id uuid default auth.uid(),
  submitted_at timestamptz not null default now(),
  checklist jsonb not null default '{}'::jsonb,
  outstanding_issues text,
  expenditure_total numeric(14,2) not null default 0,
  status text not null default 'submitted' check (status in ('submitted','approved','rejected')),
  decided_by text,
  decided_by_user_id uuid,
  decided_at timestamptz,
  decision_comment text
);

create unique index if not exists project_closure_one_open
  on public.project_closure_requests(project_id) where status = 'submitted';

-- =========================================================
-- 6. Notifications (in-app activity feed written by triggers only)
-- =========================================================
create table if not exists public.project_notifications (
  id bigint generated always as identity primary key,
  project_id text not null references public.projects(id) on delete cascade,
  kind text not null,
  message text not null,
  created_at timestamptz not null default now()
);

-- =========================================================
-- 7. Reusable templates
-- =========================================================
create table if not exists public.project_templates (
  id text primary key,
  name text not null,
  category text,
  description text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.project_template_stages (
  template_id text not null references public.project_templates(id) on delete cascade,
  stage_no integer not null,
  name text not null,
  primary key (template_id, stage_no)
);

create table if not exists public.project_template_tasks (
  id bigint generated always as identity primary key,
  template_id text not null,
  stage_no integer not null,
  sort_order integer not null default 0,
  title text not null,
  expected_output text,
  responsible_role text not null,
  department text,
  priority text not null default 'medium' check (priority in ('high','medium','low')),
  unique (template_id, stage_no, sort_order),
  foreign key (template_id, stage_no) references public.project_template_stages(template_id, stage_no) on delete cascade
);

create table if not exists public.project_template_documents (
  id bigint generated always as identity primary key,
  template_id text not null references public.project_templates(id) on delete cascade,
  folder text not null,
  document_name text not null,
  is_required boolean not null default true,
  sort_order integer not null default 0,
  unique (template_id, folder, document_name)
);

-- =========================================================
-- 8. Progress: stage status and project % derived from tasks
-- =========================================================
create or replace function public.sync_project_progress()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_pid text;
  v_sid bigint;
  v_total int;
  v_done int;
  v_started int;
begin
  if tg_op = 'DELETE' then
    v_pid := old.project_id; v_sid := old.stage_id;
  else
    v_pid := new.project_id; v_sid := new.stage_id;
  end if;

  if v_sid is not null then
    select count(*), count(*) filter (where status = 'completed'), count(*) filter (where status <> 'pending')
      into v_total, v_done, v_started
      from public.project_tasks where stage_id = v_sid;
    update public.project_stages
      set status = case when v_total > 0 and v_done = v_total then 'completed'
                        when v_started > 0 then 'in_progress' else 'pending' end,
          completed_at = case when v_total > 0 and v_done = v_total then coalesce(completed_at, now()) else null end
      where id = v_sid;
  end if;

  update public.projects p
    set completion_pct = coalesce((select round(100.0 * count(*) filter (where t.status = 'completed') / nullif(count(*), 0))::int
                                   from public.project_tasks t where t.project_id = p.id), 0)
    where p.id = v_pid;
  return null;
end $$;

drop trigger if exists trg_sync_project_progress on public.project_tasks;
create trigger trg_sync_project_progress after insert or update or delete on public.project_tasks
for each row execute function public.sync_project_progress();

-- =========================================================
-- 9. Notification triggers
-- =========================================================
create or replace function public.notify_project_event()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_proj text;
begin
  select name into v_proj from public.projects where id = new.project_id;

  if tg_table_name = 'project_tasks' then
    if tg_op = 'INSERT' then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'task_assigned', 'Task "' || new.title || '" assigned to ' || new.assignee || ' on ' || coalesce(v_proj, new.project_id));
    elsif new.assignee is distinct from old.assignee then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'task_assigned', 'Task "' || new.title || '" assigned to ' || new.assignee || ' on ' || coalesce(v_proj, new.project_id));
    end if;
    if tg_op = 'UPDATE' and new.status = 'completed' and old.status is distinct from 'completed' then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'task_completed', 'Task "' || new.title || '" completed on ' || coalesce(v_proj, new.project_id));
    end if;

  elsif tg_table_name = 'project_expenses' then
    if tg_op = 'INSERT' and new.status = 'pending' then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'payment_approval', 'Payment of ZMW ' || new.amount || ' for "' || new.description || '" needs approval on ' || coalesce(v_proj, new.project_id));
    end if;

  elsif tg_table_name = 'project_closure_requests' then
    if tg_op = 'INSERT' then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'closure_submitted', 'Closure request submitted for ' || coalesce(v_proj, new.project_id) || ' and awaiting management verification');
    elsif new.status is distinct from old.status and new.status = 'approved' then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'project_closed', coalesce(v_proj, new.project_id) || ' closed after management verification');
    elsif new.status is distinct from old.status and new.status = 'rejected' then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'closure_rejected', 'Closure of ' || coalesce(v_proj, new.project_id) || ' was rejected and needs follow-up');
    end if;

  elsif tg_table_name = 'project_documents' then
    if new.status = 'uploaded' and old.status is distinct from 'uploaded' then
      insert into public.project_notifications (project_id, kind, message)
      values (new.project_id, 'document_uploaded', 'Document uploaded to "' || new.folder || '": ' || new.document_name || ' (' || coalesce(v_proj, new.project_id) || ')');
    end if;
  end if;
  return null;
end $$;

drop trigger if exists trg_notify_task on public.project_tasks;
create trigger trg_notify_task after insert or update of assignee, status on public.project_tasks
for each row execute function public.notify_project_event();

drop trigger if exists trg_notify_expense on public.project_expenses;
create trigger trg_notify_expense after insert on public.project_expenses
for each row execute function public.notify_project_event();

drop trigger if exists trg_notify_closure on public.project_closure_requests;
create trigger trg_notify_closure after insert or update of status on public.project_closure_requests
for each row execute function public.notify_project_event();

drop trigger if exists trg_notify_document on public.project_documents;
create trigger trg_notify_document after update of status on public.project_documents
for each row execute function public.notify_project_event();

-- =========================================================
-- 10. Build a project's stages, tasks and document checklist from a template
-- =========================================================
create or replace function public.project_build_from_template(p_project_id text, p_template_id text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.project_stages where project_id = p_project_id) then
    return;
  end if;

  insert into public.project_stages (project_id, stage_no, name)
  select p_project_id, s.stage_no, s.name
  from public.project_template_stages s
  where s.template_id = p_template_id
  order by s.stage_no;

  insert into public.project_tasks (project_id, stage_id, title, expected_output, assignee, department, priority, sort_order, status, completion_pct)
  select p_project_id, st.id, t.title, t.expected_output, t.responsible_role, t.department, t.priority, t.sort_order, 'pending', 0
  from public.project_template_tasks t
  join public.project_stages st on st.project_id = p_project_id and st.stage_no = t.stage_no
  where t.template_id = p_template_id;

  insert into public.project_documents (project_id, folder, document_name, is_required)
  select p_project_id, d.folder, d.document_name, d.is_required
  from public.project_template_documents d
  where d.template_id = p_template_id
  order by d.sort_order;
end $$;

revoke all on function public.project_build_from_template(text, text) from public;

-- =========================================================
-- 11. Seed: Company Registration template and project TRI-PROJ-001
-- =========================================================
insert into public.project_templates (id, name, category, description)
values ('company-registration', 'Company Registration', 'Legal & Administrative',
        'Legal and administrative steps to register and establish the company as a recognised business in Zambia. Confirm requirements with PACRA and the relevant authorities.')
on conflict (id) do nothing;

insert into public.project_template_stages (template_id, stage_no, name) values
  ('company-registration', 1, 'Name Reservation'),
  ('company-registration', 2, 'Ownership & Constitution'),
  ('company-registration', 3, 'PACRA Submission & Payment'),
  ('company-registration', 4, 'Certification'),
  ('company-registration', 5, 'Tax, Banking & Compliance'),
  ('company-registration', 6, 'Closure & Archive')
on conflict (template_id, stage_no) do nothing;

insert into public.project_template_tasks (template_id, stage_no, sort_order, title, expected_output, responsible_role, department, priority) values
  ('company-registration', 1, 1,  'Company name search and reservation', 'Approved company name', 'Administration', 'Administration', 'high'),
  ('company-registration', 2, 2,  'Confirm shareholders and ownership', 'Shareholding structure', 'Business Operations Manager', 'Business Operations', 'high'),
  ('company-registration', 2, 3,  'Prepare company constitution', 'Constitution', 'Administration', 'Administration', 'medium'),
  ('company-registration', 2, 4,  'Prepare incorporation documents', 'Completed documents', 'Administration', 'Administration', 'medium'),
  ('company-registration', 3, 5,  'Submit registration application to PACRA', 'Application submitted', 'Administration', 'Administration', 'high'),
  ('company-registration', 3, 6,  'Pay registration fees', 'Payment receipt', 'Finance', 'Finance and Accounts', 'medium'),
  ('company-registration', 4, 7,  'Follow up registration', 'Registration confirmation', 'Assigned project officer', 'Business Operations', 'medium'),
  ('company-registration', 4, 8,  'Obtain Certificate of Incorporation', 'Incorporation certificate', 'Assigned project officer', 'Business Operations', 'high'),
  ('company-registration', 5, 9,  'Obtain TPIN and complete applicable tax registration', 'Tax registration records', 'Administration', 'Administration', 'medium'),
  ('company-registration', 5, 10, 'Open company bank account', 'Corporate bank account', 'Finance', 'Finance and Accounts', 'medium'),
  ('company-registration', 5, 11, 'Complete applicable licences and regulatory registrations', 'Compliance records', 'Administration', 'Administration', 'medium'),
  ('company-registration', 6, 12, 'Archive all company documents', 'Complete company registration file', 'Administration', 'Administration', 'medium')
on conflict do nothing;

insert into public.project_template_documents (template_id, folder, document_name, is_required, sort_order) values
  ('company-registration', '01. Name Reservation', 'Name search and reservation documents', true, 1),
  ('company-registration', '02. Shareholders', 'Shareholder details and ownership records', true, 2),
  ('company-registration', '03. Incorporation Documents', 'Company constitution', true, 3),
  ('company-registration', '03. Incorporation Documents', 'Incorporation application forms', true, 4),
  ('company-registration', '04. Payments', 'Payment receipts and evidence', true, 5),
  ('company-registration', '05. PACRA Documents', 'Submitted forms and correspondence', true, 6),
  ('company-registration', '06. Certificates', 'Certificate of Incorporation', true, 7),
  ('company-registration', '07. Tax and Compliance', 'TPIN registration evidence', true, 8),
  ('company-registration', '07. Tax and Compliance', 'Applicable licences and compliance documents', true, 9)
on conflict do nothing;

insert into public.projects (id, name, division_id, description, owner_name, budget, actual_spend, status, template_id, sponsor, objective, department)
values ('TRI-PROJ-001', 'Company Registration', 'corporate',
        'Legal and administrative requirements for registering Trimeldal Ventures Limited as a legally recognised business in Zambia.',
        'To be assigned', 0, 0, 'in_progress', 'company-registration', 'CEO',
        'Complete all legal and administrative requirements for registering and establishing Trimeldal Ventures Limited as a legally recognised business in Zambia.',
        'Business Operations / Administration')
on conflict (id) do nothing;

select public.project_build_from_template('TRI-PROJ-001', 'company-registration');

select setval('public.tri_proj_seq',
  greatest(1, (select coalesce(max(substring(id from 10)::int), 1) from public.projects where id like 'TRI-PROJ-%')), true);

-- =========================================================
-- 12. RPCs (role checks, self-approval blocks, budget control)
-- =========================================================
create or replace function public.create_project_from_template(
  p_template_id text, p_name text, p_owner text, p_sponsor text, p_division text,
  p_department text, p_objective text, p_budget numeric, p_due_date date)
returns public.projects
language plpgsql security definer set search_path = public as $$
declare
  v_proj public.projects;
begin
  if public.current_staff_role() not in ('admin','manager') then
    raise exception 'Only managers or admins can create projects';
  end if;
  if not exists (select 1 from public.project_templates where id = p_template_id and is_active) then
    raise exception 'Template not found or inactive';
  end if;

  insert into public.projects (name, division_id, description, owner_name, sponsor, objective, department, budget, due_date, status, template_id)
  values (p_name, p_division, p_objective, p_owner, p_sponsor, p_objective, p_department, coalesce(p_budget, 0), p_due_date, 'planned', p_template_id)
  returning * into v_proj;

  perform public.project_build_from_template(v_proj.id, p_template_id);
  return v_proj;
end $$;

create or replace function public.decide_project_expense(p_id bigint, p_decision text, p_comment text default null)
returns public.project_expenses
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_exp public.project_expenses;
  v_proj public.projects;
  v_committed numeric;
  v_name text;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;
  if v_role not in ('admin','manager') then
    raise exception 'Only managers or admins can approve project expenditure';
  end if;

  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'pending' then raise exception 'Expenditure is already %', v_exp.status; end if;
  if v_exp.requested_by_user_id = auth.uid() then
    raise exception 'You cannot approve your own expenditure';
  end if;

  select * into v_proj from public.projects where id = v_exp.project_id;
  select coalesce(sum(amount), 0) into v_committed
    from public.project_expenses where project_id = v_exp.project_id and status in ('approved','paid');

  if p_decision = 'approved' and v_proj.budget > 0 and v_committed + v_exp.amount > v_proj.budget and v_role <> 'admin' then
    raise exception 'Approving this would exceed the project budget (ZMW %). Only an admin can override, or raise the budget first.', v_proj.budget;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;

  update public.project_expenses
    set status = p_decision, decided_by = coalesce(v_name, 'Unknown'), decided_by_user_id = auth.uid(),
        decided_at = now(), decision_comment = nullif(trim(coalesce(p_comment, '')), '')
    where id = p_id
    returning * into v_exp;
  return v_exp;
end $$;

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
    set status = 'paid', paid_at = now(), receipt_path = coalesce(p_receipt_path, receipt_path)
    where id = p_id
    returning * into v_exp;

  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;
  return v_exp;
end $$;

create or replace function public.request_project_closure(p_project_id text, p_checklist jsonb, p_outstanding text default null)
returns public.project_closure_requests
language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.current_staff_role();
  v_proj public.projects;
  v_missing int;
  v_ticked int;
  v_total numeric;
  v_req public.project_closure_requests;
begin
  if v_role not in ('admin','manager') then
    raise exception 'Only managers or admins can submit a closure request';
  end if;
  select * into v_proj from public.projects where id = p_project_id for update;
  if not found then raise exception 'Project not found'; end if;
  if v_proj.status in ('completed','pending_closure') then
    raise exception 'Project is already % ', v_proj.status;
  end if;

  select count(*) into v_missing from public.project_documents
    where project_id = p_project_id and is_required and status = 'required';
  if v_missing > 0 then
    raise exception '% required document(s) are still missing. Upload them before requesting closure.', v_missing;
  end if;

  select count(*) into v_ticked from jsonb_each_text(coalesce(p_checklist, '{}'::jsonb)) where value = 'true';
  if v_ticked < 6 then
    raise exception 'Complete every closure checklist item before submitting';
  end if;

  select coalesce(sum(amount), 0) into v_total from public.project_expenses where project_id = p_project_id and status = 'paid';

  insert into public.project_closure_requests (project_id, submitted_by, checklist, outstanding_issues, expenditure_total)
  values (p_project_id, (select full_name from public.staff where user_id = auth.uid() limit 1), p_checklist,
          nullif(trim(coalesce(p_outstanding, '')), ''), v_total)
  returning * into v_req;

  update public.projects set status = 'pending_closure' where id = p_project_id;
  return v_req;
end $$;

create or replace function public.decide_project_closure(p_id bigint, p_decision text, p_comment text default null)
returns public.project_closure_requests
language plpgsql security definer set search_path = public as $$
declare
  v_req public.project_closure_requests;
  v_name text;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;
  if public.current_staff_role() not in ('admin','manager') then
    raise exception 'Only managers or admins can verify project closure';
  end if;
  select * into v_req from public.project_closure_requests where id = p_id for update;
  if not found then raise exception 'Closure request not found'; end if;
  if v_req.status <> 'submitted' then raise exception 'Closure request is already %', v_req.status; end if;
  if v_req.submitted_by_user_id = auth.uid() then
    raise exception 'You cannot verify your own closure request';
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;

  update public.project_closure_requests
    set status = p_decision, decided_by = coalesce(v_name, 'Unknown'), decided_by_user_id = auth.uid(),
        decided_at = now(), decision_comment = nullif(trim(coalesce(p_comment, '')), '')
    where id = p_id
    returning * into v_req;

  update public.projects
    set status = case when p_decision = 'approved' then 'completed' else 'in_progress' end,
        closed_at = case when p_decision = 'approved' then now() else null end,
        closed_by = case when p_decision = 'approved' then v_name else null end
    where id = v_req.project_id;
  return v_req;
end $$;

revoke all on function public.create_project_from_template(text, text, text, text, text, text, text, numeric, date) from public;
revoke all on function public.decide_project_expense(bigint, text, text) from public;
revoke all on function public.mark_project_expense_paid(bigint, text) from public;
revoke all on function public.request_project_closure(text, jsonb, text) from public;
revoke all on function public.decide_project_closure(bigint, text, text) from public;
grant execute on function public.create_project_from_template(text, text, text, text, text, text, text, numeric, date) to authenticated;
grant execute on function public.decide_project_expense(bigint, text, text) to authenticated;
grant execute on function public.mark_project_expense_paid(bigint, text) to authenticated;
grant execute on function public.request_project_closure(text, jsonb, text) to authenticated;
grant execute on function public.decide_project_closure(bigint, text, text) to authenticated;

-- =========================================================
-- 13. Row-level security
-- =========================================================
do $$
declare t text;
begin
  foreach t in array array['project_templates','project_template_stages','project_template_tasks','project_template_documents',
                           'project_stages','project_task_comments','project_documents','project_expenses',
                           'project_closure_requests','project_notifications']
  loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

-- Templates: read for staff, write for admins
drop policy if exists "tpl_read_staff" on public.project_templates;
create policy "tpl_read_staff" on public.project_templates for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "tpl_write_admin" on public.project_templates;
create policy "tpl_write_admin" on public.project_templates for all to authenticated
using (public.current_staff_role() = 'admin') with check (public.current_staff_role() = 'admin');

drop policy if exists "tpl_stages_read_staff" on public.project_template_stages;
create policy "tpl_stages_read_staff" on public.project_template_stages for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "tpl_stages_write_admin" on public.project_template_stages;
create policy "tpl_stages_write_admin" on public.project_template_stages for all to authenticated
using (public.current_staff_role() = 'admin') with check (public.current_staff_role() = 'admin');

drop policy if exists "tpl_tasks_read_staff" on public.project_template_tasks;
create policy "tpl_tasks_read_staff" on public.project_template_tasks for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "tpl_tasks_write_admin" on public.project_template_tasks;
create policy "tpl_tasks_write_admin" on public.project_template_tasks for all to authenticated
using (public.current_staff_role() = 'admin') with check (public.current_staff_role() = 'admin');

drop policy if exists "tpl_docs_read_staff" on public.project_template_documents;
create policy "tpl_docs_read_staff" on public.project_template_documents for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "tpl_docs_write_admin" on public.project_template_documents;
create policy "tpl_docs_write_admin" on public.project_template_documents for all to authenticated
using (public.current_staff_role() = 'admin') with check (public.current_staff_role() = 'admin');

-- Stages, comments, documents: staff read and write (writes are checked by the app and audit log)
drop policy if exists "stages_read_staff" on public.project_stages;
create policy "stages_read_staff" on public.project_stages for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "stages_write_staff" on public.project_stages;
create policy "stages_write_staff" on public.project_stages for all to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'))
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

drop policy if exists "comments_read_staff" on public.project_task_comments;
create policy "comments_read_staff" on public.project_task_comments for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "comments_insert_staff" on public.project_task_comments;
create policy "comments_insert_staff" on public.project_task_comments for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

drop policy if exists "pdocs_read_staff" on public.project_documents;
create policy "pdocs_read_staff" on public.project_documents for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "pdocs_write_staff" on public.project_documents;
create policy "pdocs_write_staff" on public.project_documents for all to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'))
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

-- Expenditure: any staff can request; approval and payment go through RPCs
drop policy if exists "exp_read_staff" on public.project_expenses;
create policy "exp_read_staff" on public.project_expenses for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));
drop policy if exists "exp_insert_staff" on public.project_expenses;
create policy "exp_insert_staff" on public.project_expenses for insert to authenticated
with check (public.current_staff_role() in ('admin','manager','loan_officer','cashier')
            and status = 'pending' and requested_by_user_id = auth.uid());

-- Closure: read for staff; writes only via RPCs
drop policy if exists "closure_read_staff" on public.project_closure_requests;
create policy "closure_read_staff" on public.project_closure_requests for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

-- Notifications: read for staff; written only by triggers
drop policy if exists "notif_read_staff" on public.project_notifications;
create policy "notif_read_staff" on public.project_notifications for select to authenticated
using (public.current_staff_role() in ('admin','manager','loan_officer','cashier'));

-- =========================================================
-- 14. Audit trail for the new record types
-- =========================================================
do $$
declare t text;
begin
  foreach t in array array['project_stages','project_documents','project_expenses','project_closure_requests']
  loop
    execute format('drop trigger if exists trg_audit_%I on public.%I', t, t);
    execute format('create trigger trg_audit_%I after insert or update or delete on public.%I for each row execute function public.log_audit_event()', t, t);
  end loop;
end $$;

commit;
