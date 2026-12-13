# Enterprise database ERD (Phase 3)

Generated from the catalog after applying all 35 migrations in `supabase/migrations` (000–037) on an empty embedded PostgreSQL.
Regenerate with `node supabase/tests/generate-erd.js`. Do not edit by hand.

Tables: 46. Foreign keys: 48.

```mermaid
erDiagram
  assets_liabilities {
    bigint id PK
    text item_type
    text name
    text division_id FK
    numeric_14_2_ value
    date acquired_on
    text status
    text notes
    timestamp_with_time_zone created_at
  }
  audit_log {
    bigint id PK
    text table_name
    text record_id
    text action
    jsonb old_data
    jsonb new_data
    uuid actor_id
    text actor_email
    text actor_role
    timestamp_with_time_zone created_at
    text reason
    text entity_type
    text business_process_type
    inet ip
    uuid actor_staff_id
    uuid actor_position_id
    uuid actor_department_id
  }
  branches {
    bigint id PK
    text name
    text code
    text address
    boolean is_active
    timestamp_with_time_zone created_at
  }
  cashbook_entries {
    bigint id PK
    date entry_date
    text entry_type
    numeric_14_2_ amount
    text method
    text reference
    text description
    text branch
    text created_by
    timestamp_with_time_zone created_at
  }
  client_communications {
    bigint id PK
    text client_id FK
    text loan_id
    text channel
    text message
    text logged_by
    timestamp_with_time_zone created_at
  }
  clients {
    text id PK
    text name
    text phone
    text nrc
    text occupation
    text address
    text kin
    text kin_phone
    text notes
    date joined
    timestamp_with_time_zone created_at
    text nrc_number
    text next_of_kin_name
    text next_of_kin_phone
    text next_of_kin_rel
    text status
    text id_doc_path
    numeric_14_2_ monthly_income
    text branch
    uuid user_id FK
    uuid created_by
    timestamp_with_time_zone updated_at
  }
  collateral {
    uuid id PK
    text loan_id FK
    text type
    text description
    numeric_14_2_ value
    date valued_on
    text condition
    text location
    timestamp_with_time_zone created_at
    text status
    text photo_path
    timestamp_with_time_zone released_at
    text released_by
    text release_notes
  }
  company_transactions {
    bigint id PK
    date tx_date
    text division_id FK
    text category
    text account_name
    numeric_14_2_ amount
    text method
    text status
    text reference
    text description
    text recorded_by
    timestamp_with_time_zone created_at
  }
  delegations {
    uuid id PK
    uuid delegator_staff_id FK
    uuid delegate_staff_id FK
    text permission_code FK
    text reason
    date effective_start
    date effective_end
    uuid granted_by FK
    timestamp_with_time_zone revoked_at
    uuid revoked_by FK
    text revoke_reason
    timestamp_with_time_zone created_at
  }
  departments {
    uuid id PK
    text name
    text status
    timestamp_with_time_zone created_at
  }
  division_budgets {
    bigint id PK
    text division_id FK
    text period
    numeric_14_2_ budget_income
    numeric_14_2_ budget_expense
    text target_notes
    timestamp_with_time_zone created_at
  }
  divisions {
    text id PK
    text name
    text manager_name
    text description
    boolean is_active
    timestamp_with_time_zone created_at
  }
  loans {
    text id PK
    text client_id FK
    date loan_date
    numeric_14_2_ principal
    integer weeks
    numeric_6_2_ rate
    text purpose
    text notes
    uuid created_by
    timestamp_with_time_zone created_at
    text status
    text assessed_by
    timestamp_with_time_zone assessed_at
    text assessment_notes
    integer risk_score
    text approved_by
    timestamp_with_time_zone approved_at
    text disbursed_by
    timestamp_with_time_zone disbursed_at
    text disbursement_method
    text disbursement_ref
    text branch
    text parent_loan_id
    boolean agreement_accepted
    numeric_14_2_ penalty_accrued
    timestamp_with_time_zone updated_at
    uuid approved_by_user_id
  }
  management_requests {
    text id PK
    text title
    text request_type
    text division_id FK
    numeric_14_2_ amount
    text description
    text requested_by
    uuid requested_by_user_id
    text required_role
    text status
    text decided_by
    uuid decided_by_user_id
    timestamp_with_time_zone decided_at
    text decision_comment
    timestamp_with_time_zone created_at
    timestamp_with_time_zone updated_at
    text category
    text priority
    date needed_by
    text justification
    jsonb attachments
    text second_required_role
    integer current_step
    text first_decided_by
    uuid first_decided_by_user_id
    timestamp_with_time_zone first_decided_at
  }
  mobile_money_reconciliations {
    bigint id PK
    bigint wallet_id FK
    date rec_date
    numeric_14_2_ system_balance
    numeric_14_2_ actual_balance
    numeric_14_2_ variance
    text notes
    text reconciled_by
    timestamp_with_time_zone created_at
  }
  mobile_money_wallets {
    bigint id PK
    text provider
    text account_name
    text account_number
    numeric_14_2_ opening_balance
    numeric_14_2_ current_balance
    timestamp_with_time_zone last_reconciled_at
    boolean is_active
    timestamp_with_time_zone created_at
  }
  notification_reads {
    uuid user_id PK
    text item_key PK
    timestamp_with_time_zone read_at
  }
  people_processes {
    uuid id PK
    text staff_name
    text process_type
    text status
    date effective_date
    boolean is_primary
    text visibility
    text comments
    jsonb payload
    timestamp_with_time_zone initiated_on
    date due_date
    timestamp_with_time_zone completed_on
    text initiated_by
  }
  permission_catalog {
    text code PK
    text description
    timestamp_with_time_zone created_at
  }
  policy {
    integer id PK
    numeric_6_2_ min_cover
  }
  position_assignments {
    uuid id PK
    uuid position_id FK
    uuid staff_id FK
    text kind
    date effective_start
    date effective_end
    uuid authorised_by FK
    text reason
    timestamp_with_time_zone created_at
  }
  position_permissions {
    uuid id PK
    uuid position_id FK
    text permission_code FK
    uuid granted_by FK
    text reason
    timestamp_with_time_zone created_at
  }
  positions {
    uuid id PK
    text title
    uuid supervisory_org_id FK
    uuid department_id FK
    uuid reports_to_position_id FK
    boolean is_approver
    text status
    timestamp_with_time_zone created_at
    text division_id FK
  }
  project_closure_requests {
    bigint id PK
    text project_id FK
    text submitted_by
    uuid submitted_by_user_id
    timestamp_with_time_zone submitted_at
    jsonb checklist
    text outstanding_issues
    numeric_14_2_ expenditure_total
    text status
    text decided_by
    uuid decided_by_user_id
    timestamp_with_time_zone decided_at
    text decision_comment
  }
  project_documents {
    bigint id PK
    text project_id FK
    text folder
    text document_name
    boolean is_required
    text status
    bigint task_id FK
    text file_path
    text uploaded_by
    timestamp_with_time_zone uploaded_at
    timestamp_with_time_zone created_at
  }
  project_expenses {
    bigint id PK
    text project_id FK
    text description
    text payee
    numeric_14_2_ amount
    text status
    text requested_by
    uuid requested_by_user_id
    text decided_by
    uuid decided_by_user_id
    timestamp_with_time_zone decided_at
    text decision_comment
    timestamp_with_time_zone paid_at
    text receipt_path
    timestamp_with_time_zone created_at
    text expense_ref
    text payment_ref
    text request_id FK
    timestamp_with_time_zone reversed_at
    text reversed_by
    text reversal_reason
    uuid reversal_requested_by_user_id
    text reversal_requested_by
    timestamp_with_time_zone reversal_requested_at
    text reversal_request_reason
    uuid reversal_approved_by_user_id
    timestamp_with_time_zone reversal_approved_at
  }
  project_notifications {
    bigint id PK
    text project_id FK
    text kind
    text message
    timestamp_with_time_zone created_at
  }
  project_stages {
    bigint id PK
    text project_id FK
    integer stage_no
    text name
    text status
    date due_date
    timestamp_with_time_zone completed_at
    timestamp_with_time_zone created_at
  }
  project_task_comments {
    bigint id PK
    bigint task_id FK
    text author
    text body
    timestamp_with_time_zone created_at
  }
  project_tasks {
    bigint id PK
    text project_id FK
    text title
    text assignee
    date due_date
    text status
    integer completion_pct
    timestamp_with_time_zone created_at
    bigint stage_id FK
    text department
    text priority
    date start_date
    text expected_output
    integer sort_order
    timestamp_with_time_zone updated_at
  }
  project_template_documents {
    bigint id PK
    text template_id FK
    text folder
    text document_name
    boolean is_required
    integer sort_order
  }
  project_template_stages {
    text template_id PK,FK
    integer stage_no PK
    text name
  }
  project_template_tasks {
    bigint id PK
    text template_id FK
    integer stage_no FK
    integer sort_order
    text title
    text expected_output
    text responsible_role
    text department
    text priority
  }
  project_templates {
    text id PK
    text name
    text category
    text description
    boolean is_active
    timestamp_with_time_zone created_at
  }
  projects {
    text id PK
    text name
    text division_id FK
    text description
    text owner_name
    numeric_14_2_ budget
    numeric_14_2_ actual_spend
    date start_date
    date due_date
    integer completion_pct
    text status
    text doc_path
    timestamp_with_time_zone created_at
    timestamp_with_time_zone updated_at
    text request_id FK
    text template_id
    text sponsor
    text objective
    text department
    timestamp_with_time_zone closed_at
    text closed_by
  }
  repayment_schedule {
    bigint id PK
    text loan_id FK
    integer installment_no
    date due_date
    numeric_14_2_ principal_due
    numeric_14_2_ interest_due
    numeric_14_2_ penalty_due
    numeric_14_2_ total_due
    numeric_14_2_ paid_amount
    text status
  }
  repayments {
    uuid id PK
    text loan_id FK
    date paid_on
    numeric_14_2_ amount
    text method
    text receipt
    text received_by
    text note
    uuid created_by
    timestamp_with_time_zone created_at
    boolean is_reversal
    uuid reversal_of_id
    text reversal_reason
    text reversed_by
    timestamp_with_time_zone reversed_at
  }
  request_approval_rules {
    bigint id PK
    text request_type
    text division_id FK
    numeric_14_2_ min_amount
    numeric_14_2_ max_amount
    text approver_role
    boolean is_active
    timestamp_with_time_zone created_at
    text rule_type
    numeric_14_2_ limit_amount
    text second_approver_role
    uuid designated_user_id
  }
  settings {
    text id PK
    text company_name
    numeric_6_2_ default_rate
    integer default_weeks
    text repayment_frequency
    numeric_6_2_ penalty_rate
    integer grace_days
    numeric_6_2_ min_collateral_coverage
    numeric_14_2_ officer_approval_limit
    numeric_14_2_ manager_approval_limit
    timestamp_with_time_zone updated_at
  }
  shareholder_transactions {
    bigint id PK
    text shareholder_id FK
    date tx_date
    text tx_type
    numeric_14_2_ amount
    text method
    text reference
    text notes
    text recorded_by
    timestamp_with_time_zone created_at
  }
  shareholders {
    text id PK
    text full_name
    numeric_5_2_ ownership_pct
    text email
    text phone
    date joined_on
    boolean is_active
    text notes
    timestamp_with_time_zone created_at
  }
  staff {
    uuid user_id PK,FK
    text full_name
    text role
    timestamp_with_time_zone created_at
    text email
    boolean is_active
    text branch
    timestamp_with_time_zone updated_at
    text phone
    text address
    date dob
    text gender
    text nationality
    text em_name
    text em_rel
    text em_phone
    text pref_name
    text title
    text work_phone
    text work_email
    text work_address
    uuid staff_id
    text employee_no
    text status
    text status_reason
    timestamp_with_time_zone status_changed_at
    uuid status_changed_by
  }
  staff_permissions {
    uuid id PK
    uuid staff_id FK
    text permission_code FK
    uuid granted_by FK
    text reason
    date effective_start
    date effective_end
    timestamp_with_time_zone created_at
  }
  supervisory_orgs {
    uuid id PK
    text name
    uuid parent_org_id FK
    text status
    date effective_start
    date effective_end
    timestamp_with_time_zone created_at
  }
  targets {
    text month PK
    numeric_14_2_ disbursements
    numeric_14_2_ collections
    integer new_clients
  }
  write_tokens {
    uuid id PK
    text purpose
    timestamp_with_time_zone issued_at
  }
  divisions ||--o{ assets_liabilities : "division_id -> id"
  clients ||--o{ client_communications : "client_id -> id"
  users ||--o{ clients : "user_id -> id"
  loans ||--o{ collateral : "loan_id -> id"
  divisions ||--o{ company_transactions : "division_id -> id"
  staff ||--o{ delegations : "delegate_staff_id -> staff_id"
  staff ||--o{ delegations : "delegator_staff_id -> staff_id"
  staff ||--o{ delegations : "granted_by -> staff_id"
  permission_catalog ||--o{ delegations : "permission_code -> code"
  staff ||--o{ delegations : "revoked_by -> staff_id"
  divisions ||--o{ division_budgets : "division_id -> id"
  clients ||--o{ loans : "client_id -> id"
  divisions ||--o{ management_requests : "division_id -> id"
  mobile_money_wallets ||--o{ mobile_money_reconciliations : "wallet_id -> id"
  staff ||--o{ position_assignments : "authorised_by -> staff_id"
  positions ||--o{ position_assignments : "position_id -> id"
  staff ||--o{ position_assignments : "staff_id -> staff_id"
  staff ||--o{ position_permissions : "granted_by -> staff_id"
  permission_catalog ||--o{ position_permissions : "permission_code -> code"
  positions ||--o{ position_permissions : "position_id -> id"
  departments ||--o{ positions : "department_id -> id"
  divisions ||--o{ positions : "division_id -> id"
  positions ||--o{ positions : "reports_to_position_id -> id"
  supervisory_orgs ||--o{ positions : "supervisory_org_id -> id"
  projects ||--o{ project_closure_requests : "project_id -> id"
  projects ||--o{ project_documents : "project_id -> id"
  project_tasks ||--o{ project_documents : "task_id -> id"
  projects ||--o{ project_expenses : "project_id -> id"
  management_requests ||--o{ project_expenses : "request_id -> id"
  projects ||--o{ project_notifications : "project_id -> id"
  projects ||--o{ project_stages : "project_id -> id"
  project_tasks ||--o{ project_task_comments : "task_id -> id"
  projects ||--o{ project_tasks : "project_id -> id"
  project_stages ||--o{ project_tasks : "stage_id -> id"
  project_templates ||--o{ project_template_documents : "template_id -> id"
  project_templates ||--o{ project_template_stages : "template_id -> id"
  project_template_stages ||--o{ project_template_tasks : "template_id,stage_no -> template_id,stage_no"
  divisions ||--o{ projects : "division_id -> id"
  management_requests ||--o{ projects : "request_id -> id"
  loans ||--o{ repayment_schedule : "loan_id -> id"
  loans ||--o{ repayments : "loan_id -> id"
  divisions ||--o{ request_approval_rules : "division_id -> id"
  shareholders ||--o{ shareholder_transactions : "shareholder_id -> id"
  users ||--o{ staff : "user_id -> id"
  staff ||--o{ staff_permissions : "granted_by -> staff_id"
  permission_catalog ||--o{ staff_permissions : "permission_code -> code"
  staff ||--o{ staff_permissions : "staff_id -> staff_id"
  supervisory_orgs ||--o{ supervisory_orgs : "parent_org_id -> id"
```

## Foreign key list

| From (child) | To (parent) | Columns |
|---|---|---|
| assets_liabilities | divisions | division_id -> id |
| client_communications | clients | client_id -> id |
| clients | users | user_id -> id |
| collateral | loans | loan_id -> id |
| company_transactions | divisions | division_id -> id |
| delegations | staff | delegate_staff_id -> staff_id |
| delegations | staff | delegator_staff_id -> staff_id |
| delegations | staff | granted_by -> staff_id |
| delegations | permission_catalog | permission_code -> code |
| delegations | staff | revoked_by -> staff_id |
| division_budgets | divisions | division_id -> id |
| loans | clients | client_id -> id |
| management_requests | divisions | division_id -> id |
| mobile_money_reconciliations | mobile_money_wallets | wallet_id -> id |
| position_assignments | staff | authorised_by -> staff_id |
| position_assignments | positions | position_id -> id |
| position_assignments | staff | staff_id -> staff_id |
| position_permissions | staff | granted_by -> staff_id |
| position_permissions | permission_catalog | permission_code -> code |
| position_permissions | positions | position_id -> id |
| positions | departments | department_id -> id |
| positions | divisions | division_id -> id |
| positions | positions | reports_to_position_id -> id |
| positions | supervisory_orgs | supervisory_org_id -> id |
| project_closure_requests | projects | project_id -> id |
| project_documents | projects | project_id -> id |
| project_documents | project_tasks | task_id -> id |
| project_expenses | projects | project_id -> id |
| project_expenses | management_requests | request_id -> id |
| project_notifications | projects | project_id -> id |
| project_stages | projects | project_id -> id |
| project_task_comments | project_tasks | task_id -> id |
| project_tasks | projects | project_id -> id |
| project_tasks | project_stages | stage_id -> id |
| project_template_documents | project_templates | template_id -> id |
| project_template_stages | project_templates | template_id -> id |
| project_template_tasks | project_template_stages | template_id,stage_no -> template_id,stage_no |
| projects | divisions | division_id -> id |
| projects | management_requests | request_id -> id |
| repayment_schedule | loans | loan_id -> id |
| repayments | loans | loan_id -> id |
| request_approval_rules | divisions | division_id -> id |
| shareholder_transactions | shareholders | shareholder_id -> id |
| staff | users | user_id -> id |
| staff_permissions | staff | granted_by -> staff_id |
| staff_permissions | permission_catalog | permission_code -> code |
| staff_permissions | staff | staff_id -> staff_id |
| supervisory_orgs | supervisory_orgs | parent_org_id -> id |
