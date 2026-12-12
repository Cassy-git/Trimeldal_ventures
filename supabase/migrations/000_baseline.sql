-- 000_baseline.sql
-- Baseline for the tables that migrations 001-011 assume already exist.
-- Source: docs/live-schema-2026-12-11.sql (catalog export of Supabase project
-- trimeldal-loans, ref ajcayoluzoythuguhifk, taken 2026-12-12). Not a pg_dump.
-- Scope: staff, clients, loans, collateral, repayments, policy, targets, with
-- their constraints, non-constraint indexes and RLS enablement. Policies,
-- functions and triggers for these tables are created by 001-011.
-- Apply to an EMPTY database only. See DEC-001.

create sequence if not exists public.client_seq;
create sequence if not exists public.loan_seq;
create sequence if not exists public.receipt_seq start 100001;

CREATE TABLE IF NOT EXISTS public.clients (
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

CREATE TABLE IF NOT EXISTS public.collateral (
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

CREATE TABLE IF NOT EXISTS public.loans (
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

CREATE TABLE IF NOT EXISTS public.policy (
  id integer NOT NULL DEFAULT 1,
  min_cover numeric(6,2) NOT NULL DEFAULT 125
);
ALTER TABLE public.policy ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.repayments (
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

CREATE TABLE IF NOT EXISTS public.staff (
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

CREATE TABLE IF NOT EXISTS public.targets (
  month text NOT NULL,
  disbursements numeric(14,2) NOT NULL DEFAULT 0,
  collections numeric(14,2) NOT NULL DEFAULT 0,
  new_clients integer NOT NULL DEFAULT 0
);
ALTER TABLE public.targets ENABLE ROW LEVEL SECURITY;

-- constraints
ALTER TABLE public.clients ADD CONSTRAINT clients_pkey PRIMARY KEY (id);
ALTER TABLE public.collateral ADD CONSTRAINT collateral_pkey PRIMARY KEY (id);
ALTER TABLE public.loans ADD CONSTRAINT loans_pkey PRIMARY KEY (id);
ALTER TABLE public.policy ADD CONSTRAINT policy_pkey PRIMARY KEY (id);
ALTER TABLE public.repayments ADD CONSTRAINT repayments_receipt_key UNIQUE (receipt);
ALTER TABLE public.repayments ADD CONSTRAINT repayments_pkey PRIMARY KEY (id);
ALTER TABLE public.staff ADD CONSTRAINT staff_pkey PRIMARY KEY (user_id);
ALTER TABLE public.targets ADD CONSTRAINT targets_pkey PRIMARY KEY (month);
ALTER TABLE public.clients ADD CONSTRAINT clients_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);
ALTER TABLE public.collateral ADD CONSTRAINT collateral_loan_id_fkey FOREIGN KEY (loan_id) REFERENCES public.loans(id) ON DELETE CASCADE;
ALTER TABLE public.loans ADD CONSTRAINT loans_client_id_fkey FOREIGN KEY (client_id) REFERENCES public.clients(id) ON DELETE RESTRICT;
ALTER TABLE public.repayments ADD CONSTRAINT repayments_loan_id_fkey FOREIGN KEY (loan_id) REFERENCES public.loans(id) ON DELETE CASCADE;
ALTER TABLE public.staff ADD CONSTRAINT staff_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE public.clients ADD CONSTRAINT clients_name_check CHECK ((length(TRIM(BOTH FROM name)) > 0));
ALTER TABLE public.clients ADD CONSTRAINT clients_phone_check CHECK ((length(TRIM(BOTH FROM phone)) > 0));
ALTER TABLE public.clients ADD CONSTRAINT clients_status_check CHECK ((status = ANY (ARRAY['active'::text, 'inactive'::text, 'blacklisted'::text])));
ALTER TABLE public.collateral ADD CONSTRAINT collateral_condition_check CHECK ((condition = ANY (ARRAY['Excellent'::text, 'Good'::text, 'Fair'::text, 'Poor'::text])));
ALTER TABLE public.collateral ADD CONSTRAINT collateral_status_check CHECK ((status = ANY (ARRAY['held'::text, 'released'::text, 'seized'::text])));
ALTER TABLE public.collateral ADD CONSTRAINT collateral_value_check CHECK ((value >= (0)::numeric));
ALTER TABLE public.loans ADD CONSTRAINT loans_principal_check CHECK ((principal > (0)::numeric));
ALTER TABLE public.loans ADD CONSTRAINT loans_rate_check CHECK ((rate >= (0)::numeric));
ALTER TABLE public.loans ADD CONSTRAINT loans_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'submitted'::text, 'assessed'::text, 'approved'::text, 'disbursed'::text, 'active'::text, 'overdue'::text, 'cleared'::text, 'restructured'::text, 'rejected'::text])));
ALTER TABLE public.loans ADD CONSTRAINT loans_weeks_check CHECK (((weeks >= 1) AND (weeks <= 104)));
ALTER TABLE public.policy ADD CONSTRAINT policy_id_check CHECK ((id = 1));
ALTER TABLE public.policy ADD CONSTRAINT policy_min_cover_check CHECK ((min_cover > (0)::numeric));
ALTER TABLE public.repayments ADD CONSTRAINT repayments_amount_check CHECK ((amount > (0)::numeric));
ALTER TABLE public.repayments ADD CONSTRAINT repayments_method_check CHECK ((method = ANY (ARRAY['Cash'::text, 'Mobile money'::text, 'Bank transfer'::text, 'Other'::text])));
ALTER TABLE public.staff ADD CONSTRAINT staff_role_check CHECK ((role = ANY (ARRAY['admin'::text, 'manager'::text, 'loan_officer'::text, 'cashier'::text, 'client'::text])));
ALTER TABLE public.targets ADD CONSTRAINT targets_collections_check CHECK ((collections >= (0)::numeric));
ALTER TABLE public.targets ADD CONSTRAINT targets_disbursements_check CHECK ((disbursements >= (0)::numeric));
ALTER TABLE public.targets ADD CONSTRAINT targets_month_check CHECK ((month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'::text));
ALTER TABLE public.targets ADD CONSTRAINT targets_new_clients_check CHECK ((new_clients >= 0));

-- indexes
CREATE UNIQUE INDEX IF NOT EXISTS idx_clients_nrc_unique ON public.clients USING btree (lower(TRIM(BOTH FROM nrc_number))) WHERE ((nrc_number IS NOT NULL) AND (TRIM(BOTH FROM nrc_number) <> ''::text));
CREATE INDEX IF NOT EXISTS collateral_loan_idx ON public.collateral USING btree (loan_id);
CREATE INDEX IF NOT EXISTS loans_client_idx ON public.loans USING btree (client_id);
CREATE INDEX IF NOT EXISTS repayments_date_idx ON public.repayments USING btree (paid_on);
CREATE INDEX IF NOT EXISTS repayments_loan_idx ON public.repayments USING btree (loan_id);
