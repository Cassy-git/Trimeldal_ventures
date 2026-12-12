-- ============================================================================
-- Live schema snapshot: trimeldal_ventures app -> Supabase project "trimeldal-loans"
-- Project ref: ajcayoluzoythuguhifk   Postgres 17   Schema: public
-- Exported via read-only catalog queries (NOT pg_dump), 2026-12-12.
-- Reference snapshot only: not guaranteed to run top-to-bottom as a restore script.
--
-- NOT captured here:
--   * sequences (client_seq, loan_seq, client_id_seq, loan_id_seq, receipt_seq,
--     management_request_id_seq, tri_proj_seq, project_expense_ref_seq,
--     project_payment_ref_seq) and identity/serial settings on bigint id columns
--   * private schema functions (private.is_staff(), private.is_admin())
--   * extensions, grants, storage buckets/policies, auth schema, row data
-- ============================================================================

SET search_path = public;

-- ----------------------------------------------------------------------------
-- TABLES (35) + RLS enabled on every table
-- ----------------------------------------------------------------------------

CREATE TABLE public.assets_liabilities (
  id bigint NOT NULL,
  item_type text NOT NULL,
  name text NOT NULL,
  division_id text NOT NULL,
  value numeric(14,2) NOT NULL,
  acquired_on date NOT NULL DEFAULT CURRENT_DATE,
  status text NOT NULL DEFAULT 'active'::text,
  notes text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.assets_liabilities ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.audit_log (
  id bigint NOT NULL,
  table_name text NOT NULL,
  record_id text,
  action text NOT NULL,
  old_data jsonb,
  new_data jsonb,
  actor_id uuid,
  actor_email text,
  actor_role text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.branches (
  id bigint NOT NULL,
  name text NOT NULL,
  code text NOT NULL,
  address text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.branches ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.cashbook_entries (
  id bigint NOT NULL,
  entry_date date NOT NULL DEFAULT CURRENT_DATE,
  entry_type text NOT NULL,
  amount numeric(14,2) NOT NULL,
  method text NOT NULL DEFAULT 'Cash'::text,
  reference text,
  description text,
  branch text DEFAULT 'Head Office'::text,
  created_by text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.cashbook_entries ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.client_communications (
  id bigint NOT NULL,
  client_id text NOT NULL,
  loan_id text,
  channel text NOT NULL,
  message text NOT NULL,
  logged_by text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.client_communications ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.clients (
  id text NOT NULL DEFAULT ('CL-'::text || lpad((nextval('client_seq'::regclass))::text, 4, '0'::text)),
  name text NOT NULL,
  phone text NOT NULL,
  nrc text,
  occupation text,
  address text,
  kin text,
  kin_phone text,
  notes text,
  joined date NOT NULL DEFAULT CURRENT_DATE,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  nrc_number text,
  next_of_kin_name text,
  next_of_kin_phone text,
  next_of_kin_rel text,
  status text NOT NULL DEFAULT 'active'::text,
  id_doc_path text,
  monthly_income numeric(14,2) DEFAULT 0,
  branch text DEFAULT 'Head Office'::text,
  user_id uuid,
  created_by uuid DEFAULT auth.uid(),
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.collateral (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  loan_id text NOT NULL,
  type text NOT NULL,
  description text NOT NULL,
  value numeric(14,2) NOT NULL,
  valued_on date NOT NULL DEFAULT CURRENT_DATE,
  condition text NOT NULL DEFAULT 'Good'::text,
  location text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  status text NOT NULL DEFAULT 'held'::text,
  photo_path text,
  released_at timestamp with time zone,
  released_by text,
  release_notes text
);
ALTER TABLE public.collateral ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.company_transactions (
  id bigint NOT NULL,
  tx_date date NOT NULL DEFAULT CURRENT_DATE,
  division_id text NOT NULL,
  category text NOT NULL,
  account_name text NOT NULL DEFAULT 'Operating'::text,
  amount numeric(14,2) NOT NULL,
  method text NOT NULL DEFAULT 'Bank Transfer'::text,
  status text NOT NULL DEFAULT 'posted'::text,
  reference text,
  description text NOT NULL,
  recorded_by text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.company_transactions ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.division_budgets (
  id bigint NOT NULL,
  division_id text NOT NULL,
  period text NOT NULL,
  budget_income numeric(14,2) NOT NULL DEFAULT 0,
  budget_expense numeric(14,2) NOT NULL DEFAULT 0,
  target_notes text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.division_budgets ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.divisions (
  id text NOT NULL,
  name text NOT NULL,
  manager_name text,
  description text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.divisions ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.loans (
  id text NOT NULL DEFAULT ('TL-'::text || lpad((nextval('loan_seq'::regclass))::text, 4, '0'::text)),
  client_id text NOT NULL,
  loan_date date NOT NULL DEFAULT CURRENT_DATE,
  principal numeric(14,2) NOT NULL,
  weeks integer NOT NULL,
  rate numeric(6,2) NOT NULL DEFAULT 10,
  purpose text,
  notes text,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  status text NOT NULL DEFAULT 'active'::text,
  assessed_by text,
  assessed_at timestamp with time zone,
  assessment_notes text,
  risk_score integer,
  approved_by text,
  approved_at timestamp with time zone,
  disbursed_by text,
  disbursed_at timestamp with time zone,
  disbursement_method text,
  disbursement_ref text,
  branch text DEFAULT 'Head Office'::text,
  parent_loan_id text,
  agreement_accepted boolean NOT NULL DEFAULT false,
  penalty_accrued numeric(14,2) NOT NULL DEFAULT 0,
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.loans ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.management_requests (
  id text NOT NULL,
  title text NOT NULL,
  request_type text NOT NULL DEFAULT 'project'::text,
  division_id text,
  amount numeric(14,2) NOT NULL DEFAULT 0,
  description text,
  requested_by text,
  requested_by_user_id uuid,
  required_role text NOT NULL DEFAULT 'admin'::text,
  status text NOT NULL DEFAULT 'submitted'::text,
  decided_by text,
  decided_by_user_id uuid,
  decided_at timestamp with time zone,
  decision_comment text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.management_requests ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.mobile_money_reconciliations (
  id bigint NOT NULL,
  wallet_id bigint NOT NULL,
  rec_date date NOT NULL DEFAULT CURRENT_DATE,
  system_balance numeric(14,2) NOT NULL,
  actual_balance numeric(14,2) NOT NULL,
  variance numeric(14,2) DEFAULT (actual_balance - system_balance),
  notes text,
  reconciled_by text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.mobile_money_reconciliations ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.mobile_money_wallets (
  id bigint NOT NULL,
  provider text NOT NULL,
  account_name text NOT NULL,
  account_number text NOT NULL,
  opening_balance numeric(14,2) NOT NULL DEFAULT 0,
  current_balance numeric(14,2) NOT NULL DEFAULT 0,
  last_reconciled_at timestamp with time zone,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.mobile_money_wallets ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.policy (
  id integer NOT NULL DEFAULT 1,
  min_cover numeric(6,2) NOT NULL DEFAULT 125
);
ALTER TABLE public.policy ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_closure_requests (
  id bigint NOT NULL,
  project_id text NOT NULL,
  submitted_by text,
  submitted_by_user_id uuid DEFAULT auth.uid(),
  submitted_at timestamp with time zone NOT NULL DEFAULT now(),
  checklist jsonb NOT NULL DEFAULT '{}'::jsonb,
  outstanding_issues text,
  expenditure_total numeric(14,2) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'submitted'::text,
  decided_by text,
  decided_by_user_id uuid,
  decided_at timestamp with time zone,
  decision_comment text
);
ALTER TABLE public.project_closure_requests ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_documents (
  id bigint NOT NULL,
  project_id text NOT NULL,
  folder text NOT NULL,
  document_name text NOT NULL,
  is_required boolean NOT NULL DEFAULT true,
  status text NOT NULL DEFAULT 'required'::text,
  task_id bigint,
  file_path text,
  uploaded_by text,
  uploaded_at timestamp with time zone,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.project_documents ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_expenses (
  id bigint NOT NULL,
  project_id text NOT NULL,
  description text NOT NULL,
  payee text,
  amount numeric(14,2) NOT NULL,
  status text NOT NULL DEFAULT 'pending'::text,
  requested_by text,
  requested_by_user_id uuid DEFAULT auth.uid(),
  decided_by text,
  decided_by_user_id uuid,
  decided_at timestamp with time zone,
  decision_comment text,
  paid_at timestamp with time zone,
  receipt_path text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  expense_ref text,
  payment_ref text,
  request_id text
);
ALTER TABLE public.project_expenses ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_notifications (
  id bigint NOT NULL,
  project_id text NOT NULL,
  kind text NOT NULL,
  message text NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.project_notifications ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_stages (
  id bigint NOT NULL,
  project_id text NOT NULL,
  stage_no integer NOT NULL,
  name text NOT NULL,
  status text NOT NULL DEFAULT 'pending'::text,
  due_date date,
  completed_at timestamp with time zone,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.project_stages ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_task_comments (
  id bigint NOT NULL,
  task_id bigint NOT NULL,
  author text,
  body text NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.project_task_comments ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_tasks (
  id bigint NOT NULL,
  project_id text NOT NULL,
  title text NOT NULL,
  assignee text NOT NULL,
  due_date date,
  status text NOT NULL DEFAULT 'pending'::text,
  completion_pct integer NOT NULL DEFAULT 0,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  stage_id bigint,
  department text,
  priority text NOT NULL DEFAULT 'medium'::text,
  start_date date,
  expected_output text,
  sort_order integer NOT NULL DEFAULT 0,
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.project_tasks ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_template_documents (
  id bigint NOT NULL,
  template_id text NOT NULL,
  folder text NOT NULL,
  document_name text NOT NULL,
  is_required boolean NOT NULL DEFAULT true,
  sort_order integer NOT NULL DEFAULT 0
);
ALTER TABLE public.project_template_documents ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_template_stages (
  template_id text NOT NULL,
  stage_no integer NOT NULL,
  name text NOT NULL
);
ALTER TABLE public.project_template_stages ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_template_tasks (
  id bigint NOT NULL,
  template_id text NOT NULL,
  stage_no integer NOT NULL,
  sort_order integer NOT NULL DEFAULT 0,
  title text NOT NULL,
  expected_output text,
  responsible_role text NOT NULL,
  department text,
  priority text NOT NULL DEFAULT 'medium'::text
);
ALTER TABLE public.project_template_tasks ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_templates (
  id text NOT NULL,
  name text NOT NULL,
  category text,
  description text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.project_templates ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.projects (
  id text NOT NULL,
  name text NOT NULL,
  division_id text NOT NULL,
  description text,
  owner_name text NOT NULL,
  budget numeric(14,2) NOT NULL DEFAULT 0,
  actual_spend numeric(14,2) NOT NULL DEFAULT 0,
  start_date date NOT NULL DEFAULT CURRENT_DATE,
  due_date date,
  completion_pct integer NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'planned'::text,
  doc_path text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  request_id text,
  template_id text,
  sponsor text,
  objective text,
  department text,
  closed_at timestamp with time zone,
  closed_by text
);
ALTER TABLE public.projects ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.repayment_schedule (
  id bigint NOT NULL,
  loan_id text NOT NULL,
  installment_no integer NOT NULL,
  due_date date NOT NULL,
  principal_due numeric(14,2) NOT NULL,
  interest_due numeric(14,2) NOT NULL,
  penalty_due numeric(14,2) NOT NULL DEFAULT 0,
  total_due numeric(14,2) NOT NULL,
  paid_amount numeric(14,2) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'pending'::text
);
ALTER TABLE public.repayment_schedule ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.repayments (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  loan_id text NOT NULL,
  paid_on date NOT NULL DEFAULT CURRENT_DATE,
  amount numeric(14,2) NOT NULL,
  method text NOT NULL DEFAULT 'Cash'::text,
  receipt text NOT NULL,
  received_by text NOT NULL,
  note text,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  is_reversal boolean NOT NULL DEFAULT false,
  reversal_of_id uuid,
  reversal_reason text,
  reversed_by text,
  reversed_at timestamp with time zone
);
ALTER TABLE public.repayments ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.request_approval_rules (
  id bigint NOT NULL,
  request_type text,
  division_id text,
  min_amount numeric(14,2) NOT NULL DEFAULT 0,
  max_amount numeric(14,2),
  approver_role text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.request_approval_rules ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.settings (
  id text NOT NULL DEFAULT 'default'::text,
  company_name text NOT NULL DEFAULT 'Trimeldal Financial Services'::text,
  default_rate numeric(6,2) NOT NULL DEFAULT 10.00,
  default_weeks integer NOT NULL DEFAULT 4,
  repayment_frequency text NOT NULL DEFAULT 'weekly'::text,
  penalty_rate numeric(6,2) NOT NULL DEFAULT 2.00,
  grace_days integer NOT NULL DEFAULT 2,
  min_collateral_coverage numeric(6,2) NOT NULL DEFAULT 100.00,
  officer_approval_limit numeric(14,2) NOT NULL DEFAULT 5000.00,
  manager_approval_limit numeric(14,2) NOT NULL DEFAULT 25000.00,
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.settings ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.shareholder_transactions (
  id bigint NOT NULL,
  shareholder_id text NOT NULL,
  tx_date date NOT NULL DEFAULT CURRENT_DATE,
  tx_type text NOT NULL,
  amount numeric(14,2) NOT NULL,
  method text NOT NULL DEFAULT 'Bank Transfer'::text,
  reference text,
  notes text,
  recorded_by text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.shareholder_transactions ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.shareholders (
  id text NOT NULL,
  full_name text NOT NULL,
  ownership_pct numeric(5,2) NOT NULL,
  email text,
  phone text,
  joined_on date NOT NULL DEFAULT CURRENT_DATE,
  is_active boolean NOT NULL DEFAULT true,
  notes text,
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.shareholders ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.staff (
  user_id uuid NOT NULL,
  full_name text NOT NULL,
  role text NOT NULL DEFAULT 'officer'::text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  email text,
  is_active boolean NOT NULL DEFAULT true,
  branch text DEFAULT 'Head Office'::text,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  phone text,
  address text,
  dob date,
  gender text,
  nationality text,
  em_name text,
  em_rel text,
  em_phone text,
  pref_name text,
  title text
);
ALTER TABLE public.staff ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.targets (
  month text NOT NULL,
  disbursements numeric(14,2) NOT NULL DEFAULT 0,
  collections numeric(14,2) NOT NULL DEFAULT 0,
  new_clients integer NOT NULL DEFAULT 0
);
ALTER TABLE public.targets ENABLE ROW LEVEL SECURITY;

-- ----------------------------------------------------------------------------
-- CONSTRAINTS (primary keys, unique, foreign keys, checks)
-- ----------------------------------------------------------------------------

ALTER TABLE assets_liabilities ADD CONSTRAINT assets_liabilities_pkey PRIMARY KEY (id);
ALTER TABLE assets_liabilities ADD CONSTRAINT assets_liabilities_division_id_fkey FOREIGN KEY (division_id) REFERENCES divisions(id) ON DELETE RESTRICT;
ALTER TABLE assets_liabilities ADD CONSTRAINT assets_liabilities_item_type_check CHECK ((item_type = ANY (ARRAY['asset'::text, 'liability'::text])));
ALTER TABLE assets_liabilities ADD CONSTRAINT assets_liabilities_status_check CHECK ((status = ANY (ARRAY['active'::text, 'disposed'::text, 'settled'::text])));
ALTER TABLE assets_liabilities ADD CONSTRAINT assets_liabilities_value_check CHECK ((value >= (0)::numeric));
ALTER TABLE audit_log ADD CONSTRAINT audit_log_pkey PRIMARY KEY (id);
ALTER TABLE audit_log ADD CONSTRAINT audit_log_action_check CHECK ((action = ANY (ARRAY['INSERT'::text, 'UPDATE'::text, 'DELETE'::text])));
ALTER TABLE branches ADD CONSTRAINT branches_code_key UNIQUE (code);
ALTER TABLE branches ADD CONSTRAINT branches_name_key UNIQUE (name);
ALTER TABLE branches ADD CONSTRAINT branches_pkey PRIMARY KEY (id);
ALTER TABLE cashbook_entries ADD CONSTRAINT cashbook_entries_pkey PRIMARY KEY (id);
ALTER TABLE cashbook_entries ADD CONSTRAINT cashbook_entries_entry_type_check CHECK ((entry_type = ANY (ARRAY['opening_float'::text, 'disbursement'::text, 'repayment'::text, 'reversal'::text, 'expense'::text, 'adjustment'::text])));
ALTER TABLE client_communications ADD CONSTRAINT client_communications_pkey PRIMARY KEY (id);
ALTER TABLE client_communications ADD CONSTRAINT client_communications_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE CASCADE;
ALTER TABLE client_communications ADD CONSTRAINT client_communications_channel_check CHECK ((channel = ANY (ARRAY['sms'::text, 'whatsapp'::text, 'call'::text, 'email'::text, 'in_person'::text])));
ALTER TABLE clients ADD CONSTRAINT clients_pkey PRIMARY KEY (id);
ALTER TABLE clients ADD CONSTRAINT clients_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);
ALTER TABLE clients ADD CONSTRAINT clients_name_check CHECK ((length(TRIM(BOTH FROM name)) > 0));
ALTER TABLE clients ADD CONSTRAINT clients_phone_check CHECK ((length(TRIM(BOTH FROM phone)) > 0));
ALTER TABLE clients ADD CONSTRAINT clients_status_check CHECK ((status = ANY (ARRAY['active'::text, 'inactive'::text, 'blacklisted'::text])));
ALTER TABLE collateral ADD CONSTRAINT collateral_pkey PRIMARY KEY (id);
ALTER TABLE collateral ADD CONSTRAINT collateral_loan_id_fkey FOREIGN KEY (loan_id) REFERENCES loans(id) ON DELETE CASCADE;
ALTER TABLE collateral ADD CONSTRAINT collateral_condition_check CHECK ((condition = ANY (ARRAY['Excellent'::text, 'Good'::text, 'Fair'::text, 'Poor'::text])));
ALTER TABLE collateral ADD CONSTRAINT collateral_status_check CHECK ((status = ANY (ARRAY['held'::text, 'released'::text, 'seized'::text])));
ALTER TABLE collateral ADD CONSTRAINT collateral_value_check CHECK ((value >= (0)::numeric));
ALTER TABLE company_transactions ADD CONSTRAINT company_transactions_pkey PRIMARY KEY (id);
ALTER TABLE company_transactions ADD CONSTRAINT company_transactions_division_id_fkey FOREIGN KEY (division_id) REFERENCES divisions(id) ON DELETE RESTRICT;
ALTER TABLE company_transactions ADD CONSTRAINT company_transactions_amount_check CHECK ((amount > (0)::numeric));
ALTER TABLE company_transactions ADD CONSTRAINT company_transactions_category_check CHECK ((category = ANY (ARRAY['income'::text, 'expense'::text, 'commitment'::text, 'retained_earnings'::text])));
ALTER TABLE company_transactions ADD CONSTRAINT company_transactions_status_check CHECK ((status = ANY (ARRAY['posted'::text, 'pending'::text, 'paid'::text, 'cancelled'::text])));
ALTER TABLE division_budgets ADD CONSTRAINT division_budgets_division_id_period_key UNIQUE (division_id, period);
ALTER TABLE division_budgets ADD CONSTRAINT division_budgets_pkey PRIMARY KEY (id);
ALTER TABLE division_budgets ADD CONSTRAINT division_budgets_division_id_fkey FOREIGN KEY (division_id) REFERENCES divisions(id) ON DELETE CASCADE;
ALTER TABLE divisions ADD CONSTRAINT divisions_name_key UNIQUE (name);
ALTER TABLE divisions ADD CONSTRAINT divisions_pkey PRIMARY KEY (id);
ALTER TABLE loans ADD CONSTRAINT loans_pkey PRIMARY KEY (id);
ALTER TABLE loans ADD CONSTRAINT loans_client_id_fkey FOREIGN KEY (client_id) REFERENCES clients(id) ON DELETE RESTRICT;
ALTER TABLE loans ADD CONSTRAINT loans_principal_check CHECK ((principal > (0)::numeric));
ALTER TABLE loans ADD CONSTRAINT loans_rate_check CHECK ((rate >= (0)::numeric));
ALTER TABLE loans ADD CONSTRAINT loans_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'submitted'::text, 'assessed'::text, 'approved'::text, 'disbursed'::text, 'active'::text, 'overdue'::text, 'cleared'::text, 'restructured'::text, 'rejected'::text])));
ALTER TABLE loans ADD CONSTRAINT loans_weeks_check CHECK (((weeks >= 1) AND (weeks <= 104)));
ALTER TABLE management_requests ADD CONSTRAINT management_requests_pkey PRIMARY KEY (id);
ALTER TABLE management_requests ADD CONSTRAINT management_requests_division_id_fkey FOREIGN KEY (division_id) REFERENCES divisions(id);
ALTER TABLE management_requests ADD CONSTRAINT management_requests_amount_check CHECK ((amount >= (0)::numeric));
ALTER TABLE management_requests ADD CONSTRAINT management_requests_request_type_check CHECK ((request_type = ANY (ARRAY['project'::text, 'purchase'::text, 'expenditure'::text, 'investment'::text, 'other'::text])));
ALTER TABLE management_requests ADD CONSTRAINT management_requests_required_role_check CHECK ((required_role = ANY (ARRAY['manager'::text, 'admin'::text])));
ALTER TABLE management_requests ADD CONSTRAINT management_requests_status_check CHECK ((status = ANY (ARRAY['submitted'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text])));
ALTER TABLE mobile_money_reconciliations ADD CONSTRAINT mobile_money_reconciliations_pkey PRIMARY KEY (id);
ALTER TABLE mobile_money_reconciliations ADD CONSTRAINT mobile_money_reconciliations_wallet_id_fkey FOREIGN KEY (wallet_id) REFERENCES mobile_money_wallets(id) ON DELETE CASCADE;
ALTER TABLE mobile_money_wallets ADD CONSTRAINT mobile_money_wallets_account_number_key UNIQUE (account_number);
ALTER TABLE mobile_money_wallets ADD CONSTRAINT mobile_money_wallets_pkey PRIMARY KEY (id);
ALTER TABLE policy ADD CONSTRAINT policy_pkey PRIMARY KEY (id);
ALTER TABLE policy ADD CONSTRAINT policy_id_check CHECK ((id = 1));
ALTER TABLE policy ADD CONSTRAINT policy_min_cover_check CHECK ((min_cover > (0)::numeric));
ALTER TABLE project_closure_requests ADD CONSTRAINT project_closure_requests_pkey PRIMARY KEY (id);
ALTER TABLE project_closure_requests ADD CONSTRAINT project_closure_requests_project_id_fkey FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE;
ALTER TABLE project_closure_requests ADD CONSTRAINT project_closure_requests_status_check CHECK ((status = ANY (ARRAY['submitted'::text, 'approved'::text, 'rejected'::text])));
ALTER TABLE project_documents ADD CONSTRAINT project_documents_pkey PRIMARY KEY (id);
ALTER TABLE project_documents ADD CONSTRAINT project_documents_project_id_fkey FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE;
ALTER TABLE project_documents ADD CONSTRAINT project_documents_task_id_fkey FOREIGN KEY (task_id) REFERENCES project_tasks(id) ON DELETE SET NULL;
ALTER TABLE project_documents ADD CONSTRAINT project_documents_status_check CHECK ((status = ANY (ARRAY['required'::text, 'uploaded'::text])));
ALTER TABLE project_expenses ADD CONSTRAINT project_expenses_expense_ref_key UNIQUE (expense_ref);
ALTER TABLE project_expenses ADD CONSTRAINT project_expenses_payment_ref_key UNIQUE (payment_ref);
ALTER TABLE project_expenses ADD CONSTRAINT project_expenses_pkey PRIMARY KEY (id);
ALTER TABLE project_expenses ADD CONSTRAINT project_expenses_project_id_fkey FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE;
ALTER TABLE project_expenses ADD CONSTRAINT project_expenses_request_id_fkey FOREIGN KEY (request_id) REFERENCES management_requests(id);
ALTER TABLE project_expenses ADD CONSTRAINT project_expenses_amount_check CHECK ((amount > (0)::numeric));
ALTER TABLE project_expenses ADD CONSTRAINT project_expenses_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text, 'paid'::text])));
ALTER TABLE project_notifications ADD CONSTRAINT project_notifications_pkey PRIMARY KEY (id);
ALTER TABLE project_notifications ADD CONSTRAINT project_notifications_project_id_fkey FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE;
ALTER TABLE project_stages ADD CONSTRAINT project_stages_project_id_stage_no_key UNIQUE (project_id, stage_no);
ALTER TABLE project_stages ADD CONSTRAINT project_stages_pkey PRIMARY KEY (id);
ALTER TABLE project_stages ADD CONSTRAINT project_stages_project_id_fkey FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE;
ALTER TABLE project_stages ADD CONSTRAINT project_stages_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'in_progress'::text, 'completed'::text])));
ALTER TABLE project_task_comments ADD CONSTRAINT project_task_comments_pkey PRIMARY KEY (id);
ALTER TABLE project_task_comments ADD CONSTRAINT project_task_comments_task_id_fkey FOREIGN KEY (task_id) REFERENCES project_tasks(id) ON DELETE CASCADE;
ALTER TABLE project_tasks ADD CONSTRAINT project_tasks_pkey PRIMARY KEY (id);
ALTER TABLE project_tasks ADD CONSTRAINT project_tasks_project_id_fkey FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE;
ALTER TABLE project_tasks ADD CONSTRAINT project_tasks_stage_id_fkey FOREIGN KEY (stage_id) REFERENCES project_stages(id) ON DELETE CASCADE;
ALTER TABLE project_tasks ADD CONSTRAINT project_tasks_completion_pct_check CHECK (((completion_pct >= 0) AND (completion_pct <= 100)));
ALTER TABLE project_tasks ADD CONSTRAINT project_tasks_priority_check CHECK ((priority = ANY (ARRAY['high'::text, 'medium'::text, 'low'::text])));
ALTER TABLE project_tasks ADD CONSTRAINT project_tasks_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'in_progress'::text, 'completed'::text, 'blocked'::text])));
ALTER TABLE project_template_documents ADD CONSTRAINT project_template_documents_template_id_folder_document_name_key UNIQUE (template_id, folder, document_name);
ALTER TABLE project_template_documents ADD CONSTRAINT project_template_documents_pkey PRIMARY KEY (id);
ALTER TABLE project_template_documents ADD CONSTRAINT project_template_documents_template_id_fkey FOREIGN KEY (template_id) REFERENCES project_templates(id) ON DELETE CASCADE;
ALTER TABLE project_template_stages ADD CONSTRAINT project_template_stages_pkey PRIMARY KEY (template_id, stage_no);
ALTER TABLE project_template_stages ADD CONSTRAINT project_template_stages_template_id_fkey FOREIGN KEY (template_id) REFERENCES project_templates(id) ON DELETE CASCADE;
ALTER TABLE project_template_tasks ADD CONSTRAINT project_template_tasks_template_id_stage_no_sort_order_key UNIQUE (template_id, stage_no, sort_order);
ALTER TABLE project_template_tasks ADD CONSTRAINT project_template_tasks_pkey PRIMARY KEY (id);
ALTER TABLE project_template_tasks ADD CONSTRAINT project_template_tasks_template_id_stage_no_fkey FOREIGN KEY (template_id, stage_no) REFERENCES project_template_stages(template_id, stage_no) ON DELETE CASCADE;
ALTER TABLE project_template_tasks ADD CONSTRAINT project_template_tasks_priority_check CHECK ((priority = ANY (ARRAY['high'::text, 'medium'::text, 'low'::text])));
ALTER TABLE project_templates ADD CONSTRAINT project_templates_pkey PRIMARY KEY (id);
ALTER TABLE projects ADD CONSTRAINT projects_pkey PRIMARY KEY (id);
ALTER TABLE projects ADD CONSTRAINT projects_division_id_fkey FOREIGN KEY (division_id) REFERENCES divisions(id) ON DELETE RESTRICT;
ALTER TABLE projects ADD CONSTRAINT projects_request_id_fkey FOREIGN KEY (request_id) REFERENCES management_requests(id);
ALTER TABLE projects ADD CONSTRAINT projects_completion_pct_check CHECK (((completion_pct >= 0) AND (completion_pct <= 100)));
ALTER TABLE projects ADD CONSTRAINT projects_status_check CHECK ((status = ANY (ARRAY['planned'::text, 'in_progress'::text, 'delayed'::text, 'completed'::text, 'on_hold'::text, 'pending_closure'::text])));
ALTER TABLE repayment_schedule ADD CONSTRAINT repayment_schedule_loan_id_installment_no_key UNIQUE (loan_id, installment_no);
ALTER TABLE repayment_schedule ADD CONSTRAINT repayment_schedule_pkey PRIMARY KEY (id);
ALTER TABLE repayment_schedule ADD CONSTRAINT repayment_schedule_loan_id_fkey FOREIGN KEY (loan_id) REFERENCES loans(id) ON DELETE CASCADE;
ALTER TABLE repayment_schedule ADD CONSTRAINT repayment_schedule_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'partial'::text, 'paid'::text, 'overdue'::text])));
ALTER TABLE repayments ADD CONSTRAINT repayments_receipt_key UNIQUE (receipt);
ALTER TABLE repayments ADD CONSTRAINT repayments_pkey PRIMARY KEY (id);
ALTER TABLE repayments ADD CONSTRAINT repayments_loan_id_fkey FOREIGN KEY (loan_id) REFERENCES loans(id) ON DELETE CASCADE;
ALTER TABLE repayments ADD CONSTRAINT repayments_amount_check CHECK ((amount > (0)::numeric));
ALTER TABLE repayments ADD CONSTRAINT repayments_method_check CHECK ((method = ANY (ARRAY['Cash'::text, 'Mobile money'::text, 'Bank transfer'::text, 'Other'::text])));
ALTER TABLE request_approval_rules ADD CONSTRAINT request_approval_rules_pkey PRIMARY KEY (id);
ALTER TABLE request_approval_rules ADD CONSTRAINT request_approval_rules_division_id_fkey FOREIGN KEY (division_id) REFERENCES divisions(id) ON DELETE CASCADE;
ALTER TABLE request_approval_rules ADD CONSTRAINT request_approval_rules_approver_role_check CHECK ((approver_role = ANY (ARRAY['manager'::text, 'admin'::text])));
ALTER TABLE request_approval_rules ADD CONSTRAINT request_approval_rules_check CHECK (((max_amount IS NULL) OR (max_amount >= min_amount)));
ALTER TABLE settings ADD CONSTRAINT settings_pkey PRIMARY KEY (id);
ALTER TABLE settings ADD CONSTRAINT settings_repayment_frequency_check CHECK ((repayment_frequency = ANY (ARRAY['weekly'::text, 'biweekly'::text, 'monthly'::text])));
ALTER TABLE shareholder_transactions ADD CONSTRAINT shareholder_transactions_pkey PRIMARY KEY (id);
ALTER TABLE shareholder_transactions ADD CONSTRAINT shareholder_transactions_shareholder_id_fkey FOREIGN KEY (shareholder_id) REFERENCES shareholders(id) ON DELETE RESTRICT;
ALTER TABLE shareholder_transactions ADD CONSTRAINT shareholder_transactions_amount_check CHECK ((amount > (0)::numeric));
ALTER TABLE shareholder_transactions ADD CONSTRAINT shareholder_transactions_tx_type_check CHECK ((tx_type = ANY (ARRAY['share_capital'::text, 'shareholder_loan'::text, 'loan_repayment'::text, 'dividend'::text])));
ALTER TABLE shareholders ADD CONSTRAINT shareholders_full_name_key UNIQUE (full_name);
ALTER TABLE shareholders ADD CONSTRAINT shareholders_pkey PRIMARY KEY (id);
ALTER TABLE shareholders ADD CONSTRAINT shareholders_ownership_pct_check CHECK (((ownership_pct >= (0)::numeric) AND (ownership_pct <= (100)::numeric)));
ALTER TABLE staff ADD CONSTRAINT staff_pkey PRIMARY KEY (user_id);
ALTER TABLE staff ADD CONSTRAINT staff_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE staff ADD CONSTRAINT staff_role_check CHECK ((role = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text, 'client'::text])));
ALTER TABLE targets ADD CONSTRAINT targets_pkey PRIMARY KEY (month);
ALTER TABLE targets ADD CONSTRAINT targets_collections_check CHECK ((collections >= (0)::numeric));
ALTER TABLE targets ADD CONSTRAINT targets_disbursements_check CHECK ((disbursements >= (0)::numeric));
ALTER TABLE targets ADD CONSTRAINT targets_month_check CHECK ((month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'::text));
ALTER TABLE targets ADD CONSTRAINT targets_new_clients_check CHECK ((new_clients >= 0));

-- ----------------------------------------------------------------------------
-- INDEXES (pkey / unique-constraint indexes are created by the constraints
-- above; listed here for completeness of the live state)
-- ----------------------------------------------------------------------------

CREATE UNIQUE INDEX assets_liabilities_pkey ON public.assets_liabilities USING btree (id);
CREATE UNIQUE INDEX audit_log_pkey ON public.audit_log USING btree (id);
CREATE INDEX idx_audit_log_created_at ON public.audit_log USING btree (created_at DESC);
CREATE INDEX idx_audit_log_table_record ON public.audit_log USING btree (table_name, record_id);
CREATE UNIQUE INDEX branches_code_key ON public.branches USING btree (code);
CREATE UNIQUE INDEX branches_name_key ON public.branches USING btree (name);
CREATE UNIQUE INDEX branches_pkey ON public.branches USING btree (id);
CREATE UNIQUE INDEX cashbook_entries_pkey ON public.cashbook_entries USING btree (id);
CREATE UNIQUE INDEX client_communications_pkey ON public.client_communications USING btree (id);
CREATE UNIQUE INDEX clients_pkey ON public.clients USING btree (id);
CREATE UNIQUE INDEX idx_clients_nrc_unique ON public.clients USING btree (lower(TRIM(BOTH FROM nrc_number))) WHERE ((nrc_number IS NOT NULL) AND (TRIM(BOTH FROM nrc_number) <> ''::text));
CREATE INDEX collateral_loan_idx ON public.collateral USING btree (loan_id);
CREATE UNIQUE INDEX collateral_pkey ON public.collateral USING btree (id);
CREATE UNIQUE INDEX company_transactions_pkey ON public.company_transactions USING btree (id);
CREATE UNIQUE INDEX division_budgets_division_id_period_key ON public.division_budgets USING btree (division_id, period);
CREATE UNIQUE INDEX division_budgets_pkey ON public.division_budgets USING btree (id);
CREATE UNIQUE INDEX divisions_name_key ON public.divisions USING btree (name);
CREATE UNIQUE INDEX divisions_pkey ON public.divisions USING btree (id);
CREATE INDEX loans_client_idx ON public.loans USING btree (client_id);
CREATE UNIQUE INDEX loans_pkey ON public.loans USING btree (id);
CREATE UNIQUE INDEX management_requests_pkey ON public.management_requests USING btree (id);
CREATE UNIQUE INDEX mobile_money_reconciliations_pkey ON public.mobile_money_reconciliations USING btree (id);
CREATE UNIQUE INDEX mobile_money_wallets_account_number_key ON public.mobile_money_wallets USING btree (account_number);
CREATE UNIQUE INDEX mobile_money_wallets_pkey ON public.mobile_money_wallets USING btree (id);
CREATE UNIQUE INDEX policy_pkey ON public.policy USING btree (id);
CREATE UNIQUE INDEX project_closure_one_open ON public.project_closure_requests USING btree (project_id) WHERE (status = 'submitted'::text);
CREATE UNIQUE INDEX project_closure_requests_pkey ON public.project_closure_requests USING btree (id);
CREATE UNIQUE INDEX project_documents_pkey ON public.project_documents USING btree (id);
CREATE UNIQUE INDEX project_expenses_expense_ref_key ON public.project_expenses USING btree (expense_ref);
CREATE UNIQUE INDEX project_expenses_payment_ref_key ON public.project_expenses USING btree (payment_ref);
CREATE UNIQUE INDEX project_expenses_pkey ON public.project_expenses USING btree (id);
CREATE UNIQUE INDEX project_notifications_pkey ON public.project_notifications USING btree (id);
CREATE UNIQUE INDEX project_stages_pkey ON public.project_stages USING btree (id);
CREATE UNIQUE INDEX project_stages_project_id_stage_no_key ON public.project_stages USING btree (project_id, stage_no);
CREATE UNIQUE INDEX project_task_comments_pkey ON public.project_task_comments USING btree (id);
CREATE UNIQUE INDEX project_tasks_pkey ON public.project_tasks USING btree (id);
CREATE UNIQUE INDEX project_template_documents_pkey ON public.project_template_documents USING btree (id);
CREATE UNIQUE INDEX project_template_documents_template_id_folder_document_name_key ON public.project_template_documents USING btree (template_id, folder, document_name);
CREATE UNIQUE INDEX project_template_stages_pkey ON public.project_template_stages USING btree (template_id, stage_no);
CREATE UNIQUE INDEX project_template_tasks_pkey ON public.project_template_tasks USING btree (id);
CREATE UNIQUE INDEX project_template_tasks_template_id_stage_no_sort_order_key ON public.project_template_tasks USING btree (template_id, stage_no, sort_order);
CREATE UNIQUE INDEX project_templates_pkey ON public.project_templates USING btree (id);
CREATE UNIQUE INDEX projects_pkey ON public.projects USING btree (id);
CREATE UNIQUE INDEX projects_request_id_key ON public.projects USING btree (request_id) WHERE (request_id IS NOT NULL);
CREATE UNIQUE INDEX repayment_schedule_loan_id_installment_no_key ON public.repayment_schedule USING btree (loan_id, installment_no);
CREATE UNIQUE INDEX repayment_schedule_pkey ON public.repayment_schedule USING btree (id);
CREATE INDEX repayments_date_idx ON public.repayments USING btree (paid_on);
CREATE INDEX repayments_loan_idx ON public.repayments USING btree (loan_id);
CREATE UNIQUE INDEX repayments_pkey ON public.repayments USING btree (id);
CREATE UNIQUE INDEX repayments_receipt_key ON public.repayments USING btree (receipt);
CREATE UNIQUE INDEX request_approval_rules_pkey ON public.request_approval_rules USING btree (id);
CREATE UNIQUE INDEX settings_pkey ON public.settings USING btree (id);
CREATE UNIQUE INDEX shareholder_transactions_pkey ON public.shareholder_transactions USING btree (id);
CREATE UNIQUE INDEX shareholders_full_name_key ON public.shareholders USING btree (full_name);
CREATE UNIQUE INDEX shareholders_pkey ON public.shareholders USING btree (id);
CREATE UNIQUE INDEX staff_pkey ON public.staff USING btree (user_id);
CREATE UNIQUE INDEX targets_pkey ON public.targets USING btree (month);

-- ----------------------------------------------------------------------------
-- ROW LEVEL SECURITY POLICIES
-- Helper: public.current_staff_role() (below); private.is_staff()/is_admin()
-- live in schema "private" and are not captured in this snapshot.
-- ----------------------------------------------------------------------------

CREATE POLICY assets_read_leadership ON public.assets_liabilities AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY assets_write_leadership ON public.assets_liabilities AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY audit_log_select_leadership ON public.audit_log AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY branches_admin_write ON public.branches AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY branches_read_auth ON public.branches AS PERMISSIVE FOR SELECT TO authenticated
  USING (true);
CREATE POLICY cashbook_staff_insert ON public.cashbook_entries AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])));
CREATE POLICY cashbook_staff_select ON public.cashbook_entries AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])));
CREATE POLICY comms_staff_all ON public.client_communications AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY clients_delete_admin ON public.clients AS PERMISSIVE FOR DELETE TO authenticated
  USING ((current_staff_role() = 'admin'::text));
CREATE POLICY clients_insert_staff ON public.clients AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])));
CREATE POLICY clients_select_staff_or_own ON public.clients AS PERMISSIVE FOR SELECT TO authenticated
  USING (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])) OR (user_id = auth.uid())));
CREATE POLICY clients_update_staff ON public.clients AS PERMISSIVE FOR UPDATE TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])));
CREATE POLICY collateral_delete_admin ON public.collateral AS PERMISSIVE FOR DELETE TO authenticated
  USING ((current_staff_role() = 'admin'::text));
CREATE POLICY collateral_insert_staff ON public.collateral AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])));
CREATE POLICY collateral_select_staff ON public.collateral AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY collateral_update_leadership ON public.collateral AS PERMISSIVE FOR UPDATE TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])));
CREATE POLICY company_tx_read_leadership ON public.company_transactions AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])));
CREATE POLICY company_tx_write_leadership ON public.company_transactions AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY budgets_read_staff ON public.division_budgets AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY budgets_write_leadership ON public.division_budgets AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY divisions_read_staff ON public.divisions AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY divisions_write_leadership ON public.divisions AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY loans_delete_admin ON public.loans AS PERMISSIVE FOR DELETE TO authenticated
  USING ((current_staff_role() = 'admin'::text));
CREATE POLICY loans_insert_staff ON public.loans AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])));
CREATE POLICY loans_select_staff_or_own ON public.loans AS PERMISSIVE FOR SELECT TO authenticated
  USING (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])) OR (EXISTS ( SELECT 1
   FROM clients c
  WHERE ((c.id = loans.client_id) AND (c.user_id = auth.uid()))))));
CREATE POLICY loans_update_staff ON public.loans AS PERMISSIVE FOR UPDATE TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY mgmt_req_delete_admin ON public.management_requests AS PERMISSIVE FOR DELETE TO authenticated
  USING ((current_staff_role() = 'admin'::text));
CREATE POLICY mgmt_req_insert_staff ON public.management_requests AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])) AND (status = 'submitted'::text)));
CREATE POLICY mgmt_req_read_staff ON public.management_requests AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY mm_rec_read_staff ON public.mobile_money_reconciliations AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])));
CREATE POLICY mm_rec_write_staff ON public.mobile_money_reconciliations AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])));
CREATE POLICY mm_wallets_read_staff ON public.mobile_money_wallets AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])));
CREATE POLICY mm_wallets_write_leadership ON public.mobile_money_wallets AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'cashier'::text])));
CREATE POLICY policy_read ON public.policy AS PERMISSIVE FOR SELECT TO authenticated
  USING (( SELECT private.is_staff() AS is_staff));
CREATE POLICY policy_write ON public.policy AS PERMISSIVE FOR UPDATE TO authenticated
  USING (( SELECT private.is_admin() AS is_admin))
  WITH CHECK (( SELECT private.is_admin() AS is_admin));
CREATE POLICY closure_read_staff ON public.project_closure_requests AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY pdocs_read_staff ON public.project_documents AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY pdocs_write_staff ON public.project_documents AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY exp_insert_staff ON public.project_expenses AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])) AND (status = 'pending'::text) AND (requested_by_user_id = auth.uid())));
CREATE POLICY exp_read_staff ON public.project_expenses AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY notif_read_staff ON public.project_notifications AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY stages_read_staff ON public.project_stages AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY stages_write_staff ON public.project_stages AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY comments_insert_staff ON public.project_task_comments AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY comments_read_staff ON public.project_task_comments AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY tasks_read_staff ON public.project_tasks AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY tasks_write_staff ON public.project_tasks AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])));
CREATE POLICY tpl_docs_read_staff ON public.project_template_documents AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY tpl_docs_write_admin ON public.project_template_documents AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY tpl_stages_read_staff ON public.project_template_stages AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY tpl_stages_write_admin ON public.project_template_stages AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY tpl_tasks_read_staff ON public.project_template_tasks AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY tpl_tasks_write_admin ON public.project_template_tasks AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY tpl_read_staff ON public.project_templates AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY tpl_write_admin ON public.project_templates AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY projects_read_staff ON public.projects AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY projects_write_leadership ON public.projects AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text])));
CREATE POLICY schedule_staff_read ON public.repayment_schedule AS PERMISSIVE FOR SELECT TO authenticated
  USING (((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])) OR (EXISTS ( SELECT 1
   FROM (loans l
     JOIN clients c ON ((c.id = l.client_id)))
  WHERE ((l.id = repayment_schedule.loan_id) AND (c.user_id = auth.uid()))))));
CREATE POLICY schedule_staff_write ON public.repayment_schedule AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY repayments_delete ON public.repayments AS PERMISSIVE FOR DELETE TO authenticated
  USING (( SELECT private.is_admin() AS is_admin));
CREATE POLICY repayments_insert ON public.repayments AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (( SELECT private.is_staff() AS is_staff));
CREATE POLICY repayments_read ON public.repayments AS PERMISSIVE FOR SELECT TO authenticated
  USING (( SELECT private.is_staff() AS is_staff));
CREATE POLICY repayments_update ON public.repayments AS PERMISSIVE FOR UPDATE TO authenticated
  USING (( SELECT private.is_staff() AS is_staff))
  WITH CHECK (( SELECT private.is_staff() AS is_staff));
CREATE POLICY approval_rules_read_staff ON public.request_approval_rules AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY approval_rules_write_admin ON public.request_approval_rules AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY settings_admin_write ON public.settings AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY settings_read_auth ON public.settings AS PERMISSIVE FOR SELECT TO authenticated
  USING (true);
CREATE POLICY sh_tx_read_leadership ON public.shareholder_transactions AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY sh_tx_write_admin ON public.shareholder_transactions AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY shareholders_read_leadership ON public.shareholders AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));
CREATE POLICY shareholders_write_admin ON public.shareholders AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY staff_admin_delete ON public.staff AS PERMISSIVE FOR DELETE TO authenticated
  USING ((current_staff_role() = 'admin'::text));
CREATE POLICY staff_admin_insert ON public.staff AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY staff_admin_update ON public.staff AS PERMISSIVE FOR UPDATE TO authenticated
  USING ((current_staff_role() = 'admin'::text))
  WITH CHECK ((current_staff_role() = 'admin'::text));
CREATE POLICY staff_select_own_or_leadership ON public.staff AS PERMISSIVE FOR SELECT TO authenticated
  USING (((user_id = auth.uid()) OR (current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text]))));
CREATE POLICY staff_self_read ON public.staff AS PERMISSIVE FOR SELECT TO authenticated
  USING ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY targets_select_staff ON public.targets AS PERMISSIVE FOR SELECT TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text])));
CREATE POLICY targets_write_admin ON public.targets AS PERMISSIVE FOR ALL TO authenticated
  USING ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])))
  WITH CHECK ((current_staff_role() = ANY (ARRAY['admin'::text, 'manager'::text])));

-- ----------------------------------------------------------------------------
-- FUNCTIONS (public schema)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assign_client_id()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'CL-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.client_id_seq')::text, 4, '0');
  end if;
  new.updated_at := now();
  return new;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.assign_loan_id()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'TVL-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.loan_id_seq')::text, 4, '0');
  end if;
  new.updated_at := now();
  return new;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.assign_management_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text;
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'REQ-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.management_request_id_seq')::text, 3, '0');
  end if;
  if tg_op = 'INSERT' then
    new.requested_by_user_id := coalesce(new.requested_by_user_id, auth.uid());
    -- Pick the most specific active rule that covers this request.
    select r.approver_role into v_role
    from public.request_approval_rules r
    where r.is_active
      and (r.request_type is null or r.request_type = new.request_type)
      and (r.division_id is null or r.division_id = new.division_id)
      and new.amount >= r.min_amount
      and (r.max_amount is null or new.amount <= r.max_amount)
    order by (r.request_type is not null) desc, (r.division_id is not null) desc, r.min_amount desc
    limit 1;
    new.required_role := coalesce(v_role, 'admin');
  end if;
  new.updated_at := now();
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.assign_project_id()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'TRI-PROJ-' || lpad(nextval('public.tri_proj_seq')::text, 3, '0');
  end if;
  new.updated_at := now();
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.assign_receipt_no()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.receipt is null or trim(new.receipt) = '' then
    new.receipt := 'RCP-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.receipt_seq')::text, 6, '0');
  end if;
  return new;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.check_repayment_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  total numeric;
  paid numeric;
begin
  select round(l.principal * (1 + l.rate / 100.0 * l.weeks), 2) into total from public.loans l where l.id = new.loan_id;
  select coalesce(sum(r.amount), 0) into paid from public.repayments r where r.loan_id = new.loan_id and r.id is distinct from new.id;
  if paid + new.amount > total + 0.005 then
    raise exception 'Payment of % is more than the balance of % on loan %', new.amount, round(total - paid, 2), new.loan_id using errcode = 'check_violation';
  end if;
  return new;
end $function$
;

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
  if v_role not in ('admin','manager') then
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
end $function$
;

CREATE OR REPLACE FUNCTION public.create_project_from_template(p_template_id text, p_name text, p_owner text, p_sponsor text, p_division text, p_department text, p_objective text, p_budget numeric, p_due_date date)
 RETURNS projects
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$
;

CREATE OR REPLACE FUNCTION public.current_staff_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role
  from public.staff
  where user_id = auth.uid()
    and is_active = true
  limit 1;
$function$
;

CREATE OR REPLACE FUNCTION public.decide_management_request(p_id text, p_decision text, p_comment text DEFAULT NULL::text)
 RETURNS management_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text := public.current_staff_role();
  v_req public.management_requests;
  v_name text;
begin
  if p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected';
  end if;

  select * into v_req from public.management_requests where id = p_id for update;
  if not found then
    raise exception 'Request not found';
  end if;
  if v_req.status <> 'submitted' then
    raise exception 'Request % is already %', p_id, v_req.status;
  end if;
  if v_req.requested_by_user_id = auth.uid() then
    raise exception 'You cannot approve or reject your own request';
  end if;
  if v_role is null or not (v_role = 'admin' or (v_role = 'manager' and v_req.required_role = 'manager')) then
    raise exception 'Your role is not allowed to decide this request (requires %)', v_req.required_role;
  end if;

  select full_name into v_name from public.staff where user_id = auth.uid() limit 1;

  update public.management_requests
  set status = p_decision,
      decided_by = coalesce(v_name, 'Unknown'),
      decided_by_user_id = auth.uid(),
      decided_at = now(),
      decision_comment = nullif(trim(coalesce(p_comment, '')), ''),
      updated_at = now()
  where id = p_id
  returning * into v_req;

  return v_req;
end $function$
;

CREATE OR REPLACE FUNCTION public.decide_project_closure(p_id bigint, p_decision text, p_comment text DEFAULT NULL::text)
 RETURNS project_closure_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$
;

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
end $function$
;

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
$function$
;

CREATE OR REPLACE FUNCTION public.log_audit_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_old jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) else null end;
  v_new jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) else null end;
  v_rec_id text := coalesce(
    v_new ->> 'id',
    v_old ->> 'id',
    v_new ->> 'user_id',
    v_old ->> 'user_id',
    v_new ->> 'month',
    v_old ->> 'month'
  );
  v_uid uuid := auth.uid();
  v_email text := nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'email', '');
  v_role text;
begin
  if v_uid is not null then
    select role into v_role from public.staff where user_id = v_uid limit 1;
  end if;

  insert into public.audit_log (
    table_name, record_id, action, old_data, new_data, actor_id, actor_email, actor_role
  ) values (
    tg_table_name, v_rec_id, tg_op, v_old, v_new, v_uid, v_email, v_role
  );

  return coalesce(new, old);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.mark_project_expense_paid(p_id bigint, p_receipt_path text DEFAULT NULL::text)
 RETURNS project_expenses
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$
;

CREATE OR REPLACE FUNCTION public.notify_project_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$
;

CREATE OR REPLACE FUNCTION public.prevent_repayment_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  raise exception 'Posted repayments cannot be edited or deleted; use a reversal entry.';
end;
$function$
;

CREATE OR REPLACE FUNCTION public.project_build_from_template(p_project_id text, p_template_id text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$
;

CREATE OR REPLACE FUNCTION public.project_expense_fill_refs()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.expense_ref is null then
    new.expense_ref := 'EXP-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.project_expense_ref_seq')::text, 3, '0');
  end if;
  if new.request_id is null then
    select request_id into new.request_id from public.projects where id = new.project_id;
  end if;
  return new;
end $function$
;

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
$function$
;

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
end $function$
;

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
$function$
;

CREATE OR REPLACE FUNCTION public.sync_project_progress()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$
;

-- ----------------------------------------------------------------------------
-- TRIGGERS
-- ----------------------------------------------------------------------------

CREATE TRIGGER repayments_limit BEFORE INSERT OR UPDATE ON public.repayments FOR EACH ROW EXECUTE FUNCTION check_repayment_limit();
CREATE TRIGGER trg_audit_clients AFTER INSERT OR DELETE OR UPDATE ON public.clients FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_loans AFTER INSERT OR DELETE OR UPDATE ON public.loans FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_repayments AFTER INSERT OR DELETE OR UPDATE ON public.repayments FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_collateral AFTER INSERT OR DELETE OR UPDATE ON public.collateral FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_targets AFTER INSERT OR DELETE OR UPDATE ON public.targets FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_staff AFTER INSERT OR DELETE OR UPDATE ON public.staff FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_assign_client_id BEFORE INSERT OR UPDATE ON public.clients FOR EACH ROW EXECUTE FUNCTION assign_client_id();
CREATE TRIGGER trg_assign_loan_id BEFORE INSERT OR UPDATE ON public.loans FOR EACH ROW EXECUTE FUNCTION assign_loan_id();
CREATE TRIGGER trg_assign_receipt_no BEFORE INSERT ON public.repayments FOR EACH ROW EXECUTE FUNCTION assign_receipt_no();
CREATE TRIGGER trg_prevent_repayment_mutation BEFORE DELETE OR UPDATE ON public.repayments FOR EACH ROW EXECUTE FUNCTION prevent_repayment_mutation();
CREATE TRIGGER trg_audit_branches AFTER INSERT OR DELETE OR UPDATE ON public.branches FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_settings AFTER INSERT OR DELETE OR UPDATE ON public.settings FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_cashbook_entries AFTER INSERT OR DELETE OR UPDATE ON public.cashbook_entries FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_assign_project_id BEFORE INSERT OR UPDATE ON public.projects FOR EACH ROW EXECUTE FUNCTION assign_project_id();
CREATE TRIGGER trg_audit_shareholders AFTER INSERT OR DELETE OR UPDATE ON public.shareholders FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_shareholder_transactions AFTER INSERT OR DELETE OR UPDATE ON public.shareholder_transactions FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_divisions AFTER INSERT OR DELETE OR UPDATE ON public.divisions FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_division_budgets AFTER INSERT OR DELETE OR UPDATE ON public.division_budgets FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_company_transactions AFTER INSERT OR DELETE OR UPDATE ON public.company_transactions FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_assets_liabilities AFTER INSERT OR DELETE OR UPDATE ON public.assets_liabilities FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_projects AFTER INSERT OR DELETE OR UPDATE ON public.projects FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_project_tasks AFTER INSERT OR DELETE OR UPDATE ON public.project_tasks FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_mobile_money_wallets AFTER INSERT OR DELETE OR UPDATE ON public.mobile_money_wallets FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_mobile_money_reconciliations AFTER INSERT OR DELETE OR UPDATE ON public.mobile_money_reconciliations FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_assign_management_request BEFORE INSERT OR UPDATE ON public.management_requests FOR EACH ROW EXECUTE FUNCTION assign_management_request();
CREATE TRIGGER trg_audit_request_approval_rules AFTER INSERT OR DELETE OR UPDATE ON public.request_approval_rules FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_management_requests AFTER INSERT OR DELETE OR UPDATE ON public.management_requests FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_sync_project_progress AFTER INSERT OR DELETE OR UPDATE ON public.project_tasks FOR EACH ROW EXECUTE FUNCTION sync_project_progress();
CREATE TRIGGER trg_notify_task AFTER INSERT OR UPDATE OF assignee, status ON public.project_tasks FOR EACH ROW EXECUTE FUNCTION notify_project_event();
CREATE TRIGGER trg_notify_expense AFTER INSERT ON public.project_expenses FOR EACH ROW EXECUTE FUNCTION notify_project_event();
CREATE TRIGGER trg_notify_closure AFTER INSERT OR UPDATE OF status ON public.project_closure_requests FOR EACH ROW EXECUTE FUNCTION notify_project_event();
CREATE TRIGGER trg_notify_document AFTER UPDATE OF status ON public.project_documents FOR EACH ROW EXECUTE FUNCTION notify_project_event();
CREATE TRIGGER trg_audit_project_stages AFTER INSERT OR DELETE OR UPDATE ON public.project_stages FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_project_documents AFTER INSERT OR DELETE OR UPDATE ON public.project_documents FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_project_expenses AFTER INSERT OR DELETE OR UPDATE ON public.project_expenses FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER trg_audit_project_closure_requests AFTER INSERT OR DELETE OR UPDATE ON public.project_closure_requests FOR EACH ROW EXECUTE FUNCTION log_audit_event();
CREATE TRIGGER project_expense_fill_refs BEFORE INSERT ON public.project_expenses FOR EACH ROW EXECUTE FUNCTION project_expense_fill_refs();

-- ----------------------------------------------------------------------------
-- VIEWS
-- ----------------------------------------------------------------------------

CREATE VIEW public.v_loan_summary AS
 SELECT l.id,
    l.client_id,
    c.name AS client_name,
    c.phone AS client_phone,
    l.loan_date,
    l.principal,
    l.rate,
    l.weeks,
    l.status,
    l.branch,
    round((l.principal * ((1)::numeric + ((l.rate / 100.0) * (l.weeks)::numeric))), 2) AS total_due,
    round(((l.principal * (l.rate / 100.0)) * (l.weeks)::numeric), 2) AS interest_total,
    COALESCE(l.penalty_accrued, (0)::numeric) AS penalty_accrued,
    COALESCE(r.paid, (0)::numeric) AS paid,
    GREATEST((0)::numeric, ((round((l.principal * ((1)::numeric + ((l.rate / 100.0) * (l.weeks)::numeric))), 2) + COALESCE(l.penalty_accrued, (0)::numeric)) - COALESCE(r.paid, (0)::numeric))) AS outstanding
   FROM ((loans l
     LEFT JOIN clients c ON ((c.id = l.client_id)))
     LEFT JOIN ( SELECT repayments.loan_id,
            sum(repayments.amount) AS paid
           FROM repayments
          GROUP BY repayments.loan_id) r ON ((r.loan_id = l.id)));

CREATE VIEW public.v_interest_income AS
 SELECT to_char((loan_date)::timestamp with time zone, 'YYYY-MM'::text) AS month,
    count(*) AS loans_count,
    sum(principal) AS total_principal,
    sum(round(((principal * (rate / 100.0)) * (weeks)::numeric), 2)) AS projected_interest,
    sum(COALESCE(penalty_accrued, (0)::numeric)) AS penalties
   FROM loans l
  WHERE (status <> ALL (ARRAY['draft'::text, 'rejected'::text]))
  GROUP BY (to_char((loan_date)::timestamp with time zone, 'YYYY-MM'::text))
  ORDER BY (to_char((loan_date)::timestamp with time zone, 'YYYY-MM'::text)) DESC;

CREATE VIEW public.v_shareholder_summary AS
 WITH totals AS (
         SELECT COALESCE(sum(
                CASE
                    WHEN (shareholder_transactions.tx_type = 'share_capital'::text) THEN shareholder_transactions.amount
                    ELSE (0)::numeric
                END), (0)::numeric) AS total_capital
           FROM shareholder_transactions
        )
 SELECT s.id,
    s.full_name,
    s.ownership_pct,
    s.email,
    s.phone,
    s.joined_on,
    s.notes,
    COALESCE(sum(
        CASE
            WHEN (t.tx_type = 'share_capital'::text) THEN t.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS share_capital_contributed,
        CASE
            WHEN (totals.total_capital > (0)::numeric) THEN round(((COALESCE(sum(
            CASE
                WHEN (t.tx_type = 'share_capital'::text) THEN t.amount
                ELSE (0)::numeric
            END), (0)::numeric) / totals.total_capital) * (100)::numeric), 2)
            ELSE (0)::numeric
        END AS funding_pct,
    COALESCE(sum(
        CASE
            WHEN (t.tx_type = 'shareholder_loan'::text) THEN t.amount
            WHEN (t.tx_type = 'loan_repayment'::text) THEN (- t.amount)
            ELSE (0)::numeric
        END), (0)::numeric) AS shareholder_loan_balance,
    COALESCE(sum(
        CASE
            WHEN (t.tx_type = 'dividend'::text) THEN t.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS dividends_paid
   FROM ((shareholders s
     CROSS JOIN totals)
     LEFT JOIN shareholder_transactions t ON ((t.shareholder_id = s.id)))
  GROUP BY s.id, s.full_name, s.ownership_pct, s.email, s.phone, s.joined_on, s.notes, totals.total_capital
  ORDER BY s.ownership_pct DESC, s.full_name;

-- end of snapshot
