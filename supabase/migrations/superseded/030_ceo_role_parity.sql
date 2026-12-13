-- 030: CEO role parity with manager.
-- The CEO role was left out of ~57 RLS policies and 9 RPCs that grant the manager role access
-- (found by audit of migrations 000-029). This migration adds 'ceo' next to 'manager' in those
-- role lists only. It does not give the CEO admin-only rights (admin override, staff/role
-- administration, approval-rule writes are unchanged). Financial controls are unchanged: self-approval
-- and approval-stage rules are enforced inside the functions and by 028 decide logic.
begin;

drop policy if exists "assets_read_leadership" on public.assets_liabilities;

create policy "assets_read_leadership" on public.assets_liabilities as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "assets_write_leadership" on public.assets_liabilities;

create policy "assets_write_leadership" on public.assets_liabilities as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "audit_log_select_leadership" on public.audit_log;

create policy "audit_log_select_leadership" on public.audit_log as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "branches_admin_write" on public.branches;

create policy "branches_admin_write" on public.branches as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "cashbook_staff_insert" on public.cashbook_entries;

create policy "cashbook_staff_insert" on public.cashbook_entries as PERMISSIVE for INSERT to "authenticated"
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])));

drop policy if exists "cashbook_staff_select" on public.cashbook_entries;

create policy "cashbook_staff_select" on public.cashbook_entries as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])));

drop policy if exists "comms_staff_all" on public.client_communications;

create policy "comms_staff_all" on public.client_communications as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "clients_insert_staff" on public.clients;

create policy "clients_insert_staff" on public.clients as PERMISSIVE for INSERT to "authenticated"
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])));

drop policy if exists "clients_select_staff_or_own" on public.clients;

create policy "clients_select_staff_or_own" on public.clients as PERMISSIVE for SELECT to "authenticated"
  using (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])) OR (user_id = auth.uid())));

drop policy if exists "clients_update_staff" on public.clients;

create policy "clients_update_staff" on public.clients as PERMISSIVE for UPDATE to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])));

drop policy if exists "collateral_insert_staff" on public.collateral;

create policy "collateral_insert_staff" on public.collateral as PERMISSIVE for INSERT to "authenticated"
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])));

drop policy if exists "collateral_select_staff" on public.collateral;

create policy "collateral_select_staff" on public.collateral as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "collateral_update_leadership" on public.collateral;

create policy "collateral_update_leadership" on public.collateral as PERMISSIVE for UPDATE to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])));

drop policy if exists "company_tx_read_leadership" on public.company_transactions;

create policy "company_tx_read_leadership" on public.company_transactions as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])));

drop policy if exists "company_tx_write_leadership" on public.company_transactions;

create policy "company_tx_write_leadership" on public.company_transactions as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "budgets_read_staff" on public.division_budgets;

create policy "budgets_read_staff" on public.division_budgets as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "budgets_write_leadership" on public.division_budgets;

create policy "budgets_write_leadership" on public.division_budgets as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "divisions_read_staff" on public.divisions;

create policy "divisions_read_staff" on public.divisions as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "divisions_write_leadership" on public.divisions;

create policy "divisions_write_leadership" on public.divisions as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "loans_insert_staff" on public.loans;

create policy "loans_insert_staff" on public.loans as PERMISSIVE for INSERT to "authenticated"
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])));

drop policy if exists "loans_select_staff_or_own" on public.loans;

create policy "loans_select_staff_or_own" on public.loans as PERMISSIVE for SELECT to "authenticated"
  using (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])) OR (EXISTS ( SELECT 1
   FROM clients c
  WHERE ((c.id = loans.client_id) AND (c.user_id = auth.uid()))))));

drop policy if exists "loans_update_staff" on public.loans;

create policy "loans_update_staff" on public.loans as PERMISSIVE for UPDATE to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "mm_rec_read_staff" on public.mobile_money_reconciliations;

create policy "mm_rec_read_staff" on public.mobile_money_reconciliations as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])));

drop policy if exists "mm_rec_write_staff" on public.mobile_money_reconciliations;

create policy "mm_rec_write_staff" on public.mobile_money_reconciliations as PERMISSIVE for INSERT to "authenticated"
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])));

drop policy if exists "mm_wallets_read_staff" on public.mobile_money_wallets;

create policy "mm_wallets_read_staff" on public.mobile_money_wallets as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])));

drop policy if exists "mm_wallets_write_leadership" on public.mobile_money_wallets;

create policy "mm_wallets_write_leadership" on public.mobile_money_wallets as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'cashier'::text])));

drop policy if exists "people_processes_select" on public.people_processes;

create policy "people_processes_select" on public.people_processes as PERMISSIVE for SELECT to "authenticated"
  using (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])) OR (EXISTS ( SELECT 1
   FROM staff s
  WHERE ((s.user_id = auth.uid()) AND (s.full_name = people_processes.staff_name))))));

drop policy if exists "people_processes_write" on public.people_processes;

create policy "people_processes_write" on public.people_processes as PERMISSIVE for ALL to "authenticated"
  using (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])) OR (EXISTS ( SELECT 1
   FROM staff s
  WHERE ((s.user_id = auth.uid()) AND (s.full_name = people_processes.staff_name))))))
  with check (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])) OR (EXISTS ( SELECT 1
   FROM staff s
  WHERE ((s.user_id = auth.uid()) AND (s.full_name = people_processes.staff_name))))));

drop policy if exists "closure_read_staff" on public.project_closure_requests;

create policy "closure_read_staff" on public.project_closure_requests as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "pdocs_read_staff" on public.project_documents;

create policy "pdocs_read_staff" on public.project_documents as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "pdocs_write_staff" on public.project_documents;

create policy "pdocs_write_staff" on public.project_documents as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "exp_insert_staff" on public.project_expenses;

create policy "exp_insert_staff" on public.project_expenses as PERMISSIVE for INSERT to "authenticated"
  with check (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])) AND (status = 'pending'::text) AND (requested_by_user_id = auth.uid())));

drop policy if exists "exp_read_staff" on public.project_expenses;

create policy "exp_read_staff" on public.project_expenses as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "notif_read_staff" on public.project_notifications;

create policy "notif_read_staff" on public.project_notifications as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "stages_read_staff" on public.project_stages;

create policy "stages_read_staff" on public.project_stages as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "stages_write_staff" on public.project_stages;

create policy "stages_write_staff" on public.project_stages as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "comments_insert_staff" on public.project_task_comments;

create policy "comments_insert_staff" on public.project_task_comments as PERMISSIVE for INSERT to "authenticated"
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "comments_read_staff" on public.project_task_comments;

create policy "comments_read_staff" on public.project_task_comments as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "tasks_read_staff" on public.project_tasks;

create policy "tasks_read_staff" on public.project_tasks as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "tasks_write_staff" on public.project_tasks;

create policy "tasks_write_staff" on public.project_tasks as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])));

drop policy if exists "tpl_docs_read_staff" on public.project_template_documents;

create policy "tpl_docs_read_staff" on public.project_template_documents as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "tpl_stages_read_staff" on public.project_template_stages;

create policy "tpl_stages_read_staff" on public.project_template_stages as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "tpl_tasks_read_staff" on public.project_template_tasks;

create policy "tpl_tasks_read_staff" on public.project_template_tasks as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "tpl_read_staff" on public.project_templates;

create policy "tpl_read_staff" on public.project_templates as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "projects_read_staff" on public.projects;

create policy "projects_read_staff" on public.projects as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "projects_write_leadership" on public.projects;

create policy "projects_write_leadership" on public.projects as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text])));

drop policy if exists "schedule_staff_read" on public.repayment_schedule;

create policy "schedule_staff_read" on public.repayment_schedule as PERMISSIVE for SELECT to "authenticated"
  using (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])) OR (EXISTS ( SELECT 1
   FROM (loans l
     JOIN clients c ON ((c.id = l.client_id)))
  WHERE ((l.id = repayment_schedule.loan_id) AND (c.user_id = auth.uid()))))));

drop policy if exists "schedule_staff_write" on public.repayment_schedule;

create policy "schedule_staff_write" on public.repayment_schedule as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "approval_rules_read_staff" on public.request_approval_rules;

create policy "approval_rules_read_staff" on public.request_approval_rules as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "settings_admin_write" on public.settings;

create policy "settings_admin_write" on public.settings as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "sh_tx_read_leadership" on public.shareholder_transactions;

create policy "sh_tx_read_leadership" on public.shareholder_transactions as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "shareholders_read_leadership" on public.shareholders;

create policy "shareholders_read_leadership" on public.shareholders as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "staff_select_own_or_leadership" on public.staff;

create policy "staff_select_own_or_leadership" on public.staff as PERMISSIVE for SELECT to "authenticated"
  using (((user_id = auth.uid()) OR (current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text]))));

drop policy if exists "targets_select_staff" on public.targets;

create policy "targets_select_staff" on public.targets as PERMISSIVE for SELECT to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text])));

drop policy if exists "targets_write_admin" on public.targets;

create policy "targets_write_admin" on public.targets as PERMISSIVE for ALL to "authenticated"
  using ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])))
  with check ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text])));

drop policy if exists "collateral_docs_auth_read" on storage.objects;

create policy "collateral_docs_auth_read" on storage.objects as PERMISSIVE for SELECT to "authenticated"
  using (((bucket_id = 'collateral-docs'::text) AND (current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text]))));

drop policy if exists "collateral_docs_auth_write" on storage.objects;

create policy "collateral_docs_auth_write" on storage.objects as PERMISSIVE for INSERT to "authenticated"
  with check (((bucket_id = 'collateral-docs'::text) AND (current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'ceo'::text, 'loan_officer'::text, 'cashier'::text]))));

CREATE OR REPLACE FUNCTION public.create_project_from_request(p_request_id text, p_manager text, p_due_date date)
 RETURNS projects
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text := public.current_staff_role();
  v_req public.management_requests;
  v_proj public.projects;
begin
  if v_role not in ('admin','manager', 'ceo') then
    raise exception 'Only managers or admins can create projects from requests';
  end if;

  select * into v_req from public.management_requests where id = p_request_id for update;
  if not found then
    raise exception 'Request not found';
  end if;
  if v_req.status <> 'approved' then
    raise exception 'Only approved requests can become projects (current status: %)', v_req.status;
  end if;
  if v_req.division_id is null then
    raise exception 'Request % has no division; assign one before creating a project', p_request_id;
  end if;
  if exists (select 1 from public.projects where request_id = p_request_id) then
    raise exception 'A project already exists for request %', p_request_id;
  end if;

  insert into public.projects (name, division_id, description, owner_name, budget, due_date, status, request_id)
  values (v_req.title, v_req.division_id, v_req.description, p_manager, v_req.amount, p_due_date, 'planned', p_request_id)
  returning * into v_proj;

  return v_proj;
end $function$;

CREATE OR REPLACE FUNCTION public.create_project_from_template(p_template_id text, p_name text, p_owner text, p_sponsor text, p_division text, p_department text, p_objective text, p_budget numeric, p_due_date date)
 RETURNS projects
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_proj public.projects;
begin
  if public.current_staff_role() not in ('admin','manager', 'ceo') then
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
end $function$;

CREATE OR REPLACE FUNCTION public.decide_project_closure(p_id bigint, p_decision text, p_comment text DEFAULT NULL::text)
 RETURNS project_closure_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_req public.project_closure_requests;
  v_name text;
  v_before jsonb;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;
  if public.current_staff_role() not in ('admin','manager', 'ceo') then
    raise exception 'Only managers or admins can verify project closure';
  end if;
  select * into v_req from public.project_closure_requests where id = p_id for update;
  if not found then raise exception 'Closure request not found'; end if;
  if v_req.status <> 'submitted' then raise exception 'Closure request is already %', v_req.status; end if;
  if v_req.submitted_by_user_id = auth.uid() then
    raise exception 'You cannot verify your own closure request';
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_req);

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

  perform public.write_audit_decision('project_closure_requests', p_id::text,
    case when p_decision = 'approved' then 'VERIFY' else 'REJECT' end,
    'project_closure', p_comment, v_before, to_jsonb(v_req));

  return v_req;
end $function$;

CREATE OR REPLACE FUNCTION public.decide_project_expense(p_id bigint, p_decision text, p_comment text DEFAULT NULL::text)
 RETURNS project_expenses
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text := public.current_staff_role();
  v_exp public.project_expenses;
  v_proj public.projects;
  v_committed numeric;
  v_name text;
  v_before jsonb;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;
  if v_role not in ('admin','manager', 'ceo') then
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

  if p_decision = 'approved' and v_proj.budget > 0 and v_committed + v_exp.amount > v_proj.budget then
    raise exception 'Approving this would exceed the project budget (ZMW %). Use the admin budget override with a written reason, or raise the budget first.', v_proj.budget;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;
  v_before := to_jsonb(v_exp);

  update public.project_expenses
    set status = p_decision, decided_by = coalesce(v_name, 'Unknown'), decided_by_user_id = auth.uid(),
        decided_at = now(), decision_comment = nullif(trim(coalesce(p_comment, '')), '')
    where id = p_id
    returning * into v_exp;

  perform public.write_audit_decision('project_expenses', p_id::text,
    case when p_decision = 'approved' then 'APPROVE' else 'REJECT' end,
    'expense', p_comment, v_before, to_jsonb(v_exp));

  return v_exp;
end $function$;

CREATE OR REPLACE FUNCTION public.disburse_loan(p_loan_id text, p_method text DEFAULT 'Cash'::text, p_ref text DEFAULT NULL::text, p_disbursed_on date DEFAULT CURRENT_DATE)
 RETURNS loans
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if v_role not in ('admin','manager', 'ceo','cashier') then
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
$function$;

CREATE OR REPLACE FUNCTION public.mark_project_expense_paid(p_id bigint, p_receipt_path text DEFAULT NULL::text)
 RETURNS project_expenses
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_exp public.project_expenses;
  v_before jsonb;
begin
  if public.current_staff_role() not in ('admin','manager', 'ceo','cashier') then
    raise exception 'Only finance staff, managers or admins can record payments';
  end if;
  select * into v_exp from public.project_expenses where id = p_id for update;
  if not found then raise exception 'Expenditure not found'; end if;
  if v_exp.status <> 'approved' then
    raise exception 'Only approved expenditure can be paid (current status: %)', v_exp.status;
  end if;
  v_before := to_jsonb(v_exp);

  update public.project_expenses
    set status = 'paid', paid_at = now(), receipt_path = coalesce(p_receipt_path, receipt_path),
        payment_ref = coalesce(payment_ref, 'PAY-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.project_payment_ref_seq')::text, 3, '0'))
    where id = p_id
    returning * into v_exp;

  -- Mark this transaction as the only permitted writer of actual_spend (read by the 010 guard).
  perform set_config('app.spend_writer', 'mark_project_expense_paid', true);
  update public.projects
    set actual_spend = (select coalesce(sum(amount), 0) from public.project_expenses where project_id = v_exp.project_id and status = 'paid')
    where id = v_exp.project_id;

  perform public.write_audit_decision('project_expenses', p_id::text, 'PAY', 'expense',
    p_receipt_path, v_before, to_jsonb(v_exp));
  return v_exp;
end $function$;

CREATE OR REPLACE FUNCTION public.record_repayment(p_loan_id text, p_amount numeric, p_method text DEFAULT 'Cash'::text, p_paid_on date DEFAULT CURRENT_DATE)
 RETURNS repayments
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if v_role not in ('admin','manager', 'ceo','loan_officer','cashier') then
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
$function$;

CREATE OR REPLACE FUNCTION public.request_project_closure(p_project_id text, p_checklist jsonb, p_outstanding text DEFAULT NULL::text)
 RETURNS project_closure_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text := public.current_staff_role();
  v_proj public.projects;
  v_missing int;
  v_ticked int;
  v_total numeric;
  v_req public.project_closure_requests;
begin
  if v_role not in ('admin','manager', 'ceo') then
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
end $function$;

CREATE OR REPLACE FUNCTION public.reverse_repayment(p_repayment_id uuid, p_reason text)
 RETURNS repayments
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text := public.current_staff_role();
  v_staff text;
  v_orig public.repayments;
  v_loan public.loans;
  v_rev public.repayments;
begin
  if v_role not in ('admin','manager', 'ceo') then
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
$function$;

commit;
