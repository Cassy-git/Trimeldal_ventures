# Phase 2: Target Architecture Design (for management review)

Date: 2026-12-13
Status: **DEVELOPMENT STAGE – PHASE 2 CLOSED, PHASE 3 CLOSED (VERIFIED ITEMS; DEFERRED ITEMS RECORDED), PHASE 4 IN PROGRESS (STEPS 1–5 SIGNED OFF; STEPS 6–7 NOT STARTED) – NOT FOR PRODUCTION**

Migrations 031–045 are implemented on the `org-stage-3` development branch and tested in the embedded PostgreSQL suite (local PostgreSQL 19 only; no hosted Supabase). Latest targeted results (Phase 4): `run-044-management-authority.js` X1–X10 11/11 PASS; `run-045-enterprise-money.js` E1–E9 9/9 PASS; `run-039` RB1–RB5 PASS; `run-043` A1–A4 PASS. Earlier results recorded at migrations 031–037: `run-031-035-rollback-g03.js` 61 PASS, 0 FAIL; `run-010-011.js` 44 PASS, exit 0; `run-039-rollback-history.js` 6 PASS, 0 FAIL; `live-rollback-test-016.sql` ALL PASS (manual, always rolled back); `run-038-identity.js` 13 PASS, 0 FAIL; `run-037-delegations.js` 33 PASS, 0 FAIL; `run-integrity.js` 19 PASS, 0 FAIL.

Phase 3 deferred (not completed): division-scoped RLS isolation (requires a management decision on the no-seat policy and D-11 position-to-division mapping); staging deployment (blocked by D-12); hosted Supabase verification of RLS, grants and default privileges. Verified in Phase 3: loans without a recorded approver are refused by `disburse_loan` (tests L1-null and RB36-6); missing position division grants no access because no division-based grant exists yet. The earlier "43 PASS at `48597d3`" figure was verified against Git history in a temporary worktree (43 PASS, 0 FAIL) and is superseded by the current run. Migration 030 is in `supabase/migrations/superseded/` and is not applied.

- 031: permission catalogue, seat and person grants, `has_permission()`.
- 032: audit accountability fields and append-only protection.
- 033: nullable `positions.division_id`, no backfill.
- 034: project write guards for review findings V1–V4.
- 035: permission grant hardening for review findings V5–V8.
- 036: G-03 remediation (server-issued write tokens, loan approval guard, `disburse_loan`, token-based expense payment, `approved_by_user_id`). See [g03-remediation-specification.md](./g03-remediation-specification.md).
- 037: delegations of authority (`delegations` table, guard trigger, RLS, `has_delegated_permission()`). Delegated authority is folded into `has_permission()`.
- 038: identity and access control. Admin approval bypass and vacant-seat role fallback removed; approvals fail closed.
- 039: financial authority. Two-step expense approval and payment; `reverse_project_expense` retired.
- 040: permission grant hardening, with grantor binding.
- 041: `has_division_access()`, fail-closed. Not activated for division RLS (D-11 pending).
- 042: least-privilege grants.
- 043: audit triggers on seven authority tables.
- 044: management authority and separation of duties (repayment permission, seat-based reversal, loan hard delete removed, audited `cancel_loan`).
- 045: enterprise money writes routed through permission-gated RPCs (`finance.records.write`); direct client writes removed.

Migrations 031–045 have not been merged into `main`, applied to either Supabase project, or deployed. Migrations 027–029 are on `main` (028 applied live per DEC-007).

**Technical review:** [phase2-technical-review.md](./phase2-technical-review.md). All high-severity findings (V1–V4) are fixed on the branch. V5–V8 are fixed on the branch, with D-06 pending approval. See [phase2-security-retest-report.md](./phase2-security-retest-report.md) and the [management review pack](./phase2-management-review-pack.md).

**Production restriction:** No production deployment or live use until management approves D-06 and the open items in the retest report are closed.

The remaining architecture phases, including full RLS replacement, approval workflows, delegation and frontend integration, are still outstanding.
Input: [phase1-existing-system-audit.md](./phase1-existing-system-audit.md) (findings S1–S13, proposed corrections 1–8).

Principles carried from the blueprint: no record deletion; `employee_no` immutable; the database is authoritative for every permission and approval; production is not changed during testing; no hardcoded names, roles or thresholds in code.

---

## 1. Proposed database ERD

Existing tables are shown with their current role. New tables are marked **(new)**. Existing business tables gain `division_id` and `department_id` columns (**altered**).

```mermaid
erDiagram
    STAFF ||--o{ POSITION_ASSIGNMENTS : "holds (substantive or acting)"
    POSITIONS ||--o{ POSITION_ASSIGNMENTS : "seat held by"
    POSITIONS }o--|| SUPERVISORY_ORGS : "belongs to"
    POSITIONS }o--o| DEPARTMENTS : "belongs to"
    POSITIONS }o--o| POSITIONS : "reports to"
    SUPERVISORY_ORGS }o--o| SUPERVISORY_ORGS : "parent"
    POSITIONS ||--o{ POSITION_PERMISSIONS : "grants"
    STAFF ||--o{ STAFF_PERMISSIONS : "explicit grant (cross-division)"
    PERMISSION_CATALOG ||--o{ POSITION_PERMISSIONS : "code"
    PERMISSION_CATALOG ||--o{ STAFF_PERMISSIONS : "code"
    STAFF ||--o{ DELEGATIONS : "delegator / delegate"
    APPROVAL_WORKFLOWS ||--o{ APPROVAL_RULES : "amount bands"
    APPROVAL_WORKFLOWS ||--o{ APPROVAL_STEPS : "versioned steps"
    APPROVAL_WORKFLOWS ||--o{ APPROVAL_INSTANCES : "snapshot at submission"
    APPROVAL_INSTANCES ||--o{ APPROVAL_INSTANCE_STEPS : "frozen route"
    APPROVAL_INSTANCE_STEPS ||--o{ APPROVAL_ACTIONS : "decisions (append-only)"
    APPROVAL_ACTIONS }o--o| DELEGATIONS : "acted under"
    MANAGEMENT_REQUESTS ||--o| APPROVAL_INSTANCES : "governed by"
    PROJECT_EXPENSES ||--o| APPROVAL_INSTANCES : "governed by"
    DIVISIONS ||--o{ MANAGEMENT_REQUESTS : "owns"
    DEPARTMENTS ||--o{ POSITIONS : "functional"
    STAFF ||--o{ AUDIT_LOG : "actor"
    POSITIONS ||--o{ AUDIT_LOG : "actor position at time of action"

    STAFF {
        uuid staff_id PK
        uuid user_id "Supabase Auth, unique"
        text employee_no "immutable, TRI-EMP-###"
        text role "platform role only (see decision D-03)"
        text status
        boolean is_demo "demo accounts, staging only"
    }
    POSITIONS {
        uuid id PK
        text title
        uuid supervisory_org_id FK
        uuid department_id FK
        uuid reports_to_position_id FK
        boolean is_approver
        uuid division_id "new, nullable"
        text status
    }
    POSITION_ASSIGNMENTS {
        uuid id PK
        uuid position_id FK
        uuid staff_id FK
        text kind "substantive | acting"
        date effective_start
        date effective_end
        uuid authorised_by FK
        text reason
    }
    PERMISSION_CATALOG {
        text code PK "e.g. loans.record_repayment"
        text description
        text category
        text scope_type "division | department | organisation | self"
    }
    POSITION_PERMISSIONS {
        uuid id PK
        uuid position_id FK
        text permission_code FK
        text scope "own | division | department | organisation"
        date effective_start
        date effective_end
    }
    STAFF_PERMISSIONS {
        uuid id PK
        uuid staff_id FK
        text permission_code FK
        text scope
        uuid division_id
        uuid department_id
        uuid granted_by FK
        text reason
        date effective_start
        date effective_end
    }
    DELEGATIONS {
        uuid id PK
        uuid delegator_position_id FK
        uuid delegate_staff_id FK
        text scope_permission_code FK
        numeric max_amount
        date effective_start
        date effective_end
        uuid authorised_by FK
        text status
    }
    APPROVAL_WORKFLOWS {
        uuid id PK
        text name
        text request_type
        int version
        date effective_start
        date effective_end
    }
    APPROVAL_RULES {
        uuid id PK
        uuid workflow_id FK
        numeric min_amount
        numeric max_amount
        text rule_type "standard | acting_cap | alternate_ceo_authority"
        boolean is_active
    }
    APPROVAL_STEPS {
        uuid id PK
        uuid workflow_id FK
        int step_no
        uuid required_position_id FK
        text on_vacant "escalate | hold"
    }
    APPROVAL_INSTANCES {
        uuid id PK
        text subject_type "management_request | project_expense"
        text subject_id
        uuid workflow_id FK
        int workflow_version
        uuid submitted_by_staff_id FK
        uuid submitted_by_position_id FK
        numeric amount
        text status
    }
    APPROVAL_INSTANCE_STEPS {
        uuid id PK
        uuid instance_id FK
        int step_no
        uuid required_position_id FK "frozen at submission"
        text status
    }
    APPROVAL_ACTIONS {
        uuid id PK
        uuid instance_step_id FK
        uuid actor_staff_id FK
        uuid actor_position_id FK
        uuid delegation_id FK
        text action "approve | reject | return"
        text comment
        timestamptz created_at
    }
    AUDIT_LOG {
        bigint id PK
        timestamptz created_at
        uuid actor_staff_id
        uuid actor_position_id
        uuid actor_department_id
        text actor_role
        text action
        text entity
        text entity_ref
        jsonb old_data
        jsonb new_data
    }
```

Notes on the ERD:
- `management_requests` and `project_expenses` keep their current primary keys. Approval state moves to `approval_instances`, while `management_requests.status` remains as a read model updated by the engine.
- `approval_history` (blueprint 3.3) is a **view** over `approval_actions` joined to `audit_log`, not a separate table, so history is not written twice.
- `permission_groups` (blueprint 3.2) is **not proposed** unless management asks for it (decision D-09). Position-level grants already cover the same need with fewer tables.
- `access_policies` (blueprint 3.2) is replaced by the RLS helper functions in section 5, which keep the rules in code the database can test.

---

## 2. Organisational structure and reporting architecture

**Existing and kept:** `departments`, `divisions`, `supervisory_orgs` (tree, with cycle trigger), `positions` (permanent seats, can be vacant), `position_assignments` (substantive or acting), `v_current_staff_org` and `v_org_chart`.

**Reporting lines.** Reporting is read from `positions.reports_to_position_id`. The supervisory tree groups seats for approval and display. Two structures are kept separate on purpose: the tree answers "who is above whom", and the department field answers "which cost centre does this seat belong to".

**Vacancy.** A seat with no current substantive or acting assignment is vacant. The system must show it on the chart and route approvals per the vacancy rule in section 6.

**Division ownership (new, addresses S8).** `positions.division_id` (nullable, text, matching `divisions.id`) defines the division a seat serves. Business records take the division from their owning seat or from the request.

**History.** Assignments are never deleted. A replaced holder gets `effective_end` set. The unique index `position_one_current_substantive` keeps one open substantive holder per seat. Historical appointments remain queryable (blueprint 9.4 item 7).

**Multiple seats.** One staff member may hold several seats at once (for example Fridah: CEO/MD and Business Operations Manager). Permissions are the union of the active seats, and the audit log records which seat was active for each action (see section 8).

**Transfers.** A transfer is an `effective_end` on the old assignment and a new assignment row, in one transaction, via a single RPC (`transfer_position_holder`). Reporting changes come from the seat move, not from editing staff rows.

**Chart.** `v_org_chart` is the only source for the chart. The frontend does not compute reporting lines.

---

## 3. Position and appointment architecture

| Concept | Representation | Rule |
|---|---|---|
| Permanent seat | `positions` row | Exists regardless of holder. |
| Substantive holder | `position_assignments.kind = 'substantive'`, `effective_end` null | At most one open per seat (existing unique index). |
| Acting holder | `kind = 'acting'`, fixed term | Max 90 days, hard end date, `authorised_by` not self (existing checks). Overlap with the same seat forbidden (`position_acting_no_overlap`). |
| Vacant seat | No open assignment | Shown on chart; routing rule applies (section 6). |
| Multiple seats | Several open assignments for one staff member | Permissions are the union, subject to each seat's own scope. |
| Demo employees | `staff.is_demo = true`, employee numbers `TRI-EMP-901..910` | Staging only. Must be removed or disabled before production (section 11). |

**Acting authority.** An acting holder receives the seat's permissions and approver status for the window only. Acting authority is capped by the `acting_cap` rule (value 25,000 is seeded in migration 022 and awaits confirmation, decision D-02). Acting authority never exceeds the substantive holder's own permissions.

**Appointment authority.** Creating or ending an assignment requires `org.manage_appointments` on the organisation scope (default: CEO and admin; decision D-04). The authoriser may not be the appointee.

---

## 4. Centralised permissions matrix

### 4.1 Permission model

- A **permission** is a code in `permission_catalog` (for example `loans.disburse`, `loans.record_repayment`, `projects.edit_budget`, `approvals.decide`, `audit.read`, `org.manage_appointments`, `tech.configure`).
- A **grant** is a row that gives a permission to a **seat** (`position_permissions`) or, for exceptions only, to a **person** (`staff_permissions`).
- Each grant has a **scope**: `self`, `division`, `department` or `organisation`. A grant with scope `division` works only for records whose `division_id` matches the seat's (or grant's) division. **Target design only: migrations 031–035 do not implement scope. Current `has_permission(text)` checks code and dates only (see [phase2-d11-d13-registers.md](./phase2-d11-d13-registers.md) A.3).**
- Grants have effective dates. Expired grants do nothing.
- Platform role (`staff.role`) is **not** a permission source. It only identifies the account type (decision D-03).

### 4.2 Proposed matrix (illustrative; management confirms each cell)

Scopes: O = organisation, D = division, Dp = department, S = self, — = none.

| Permission | CEO | Business Dev. Mgr | Acting CEO | Technology Officer | Finance Officer | Loan Officer | Cashier | Agro Officer | Estate Officer | Project Supervisor |
|---|---|---|---|---|---|---|---|---|---|---|
| `org.view_chart` | O | O | O | O | O | O | O | O | O | O |
| `org.manage_appointments` | O (D-04) | — | — | — | — | — | — | — | — | — |
| `approvals.decide` (manager tier) | O | D | per acting cap | — | — | — | — | — | — | — |
| `approvals.decide` (executive tier) | O | — | per acting cap (D-02) | — | — | — | — | — | — | — |
| `requests.submit` | S | S | S | S | S | S | S | S | S | S |
| `loans.disburse` | O (D-05) | — | — | — | — | D | — | — | — | — |
| `loans.record_repayment` | — | — | — | — | — | D | D | — | — | — |
| `finance.records.read` | O | — | O | — | D | — | — | — | — | — |
| `projects.edit_budget` | O | D | — | — | — | **pending D-01** | — | — | — | D |
| `tech.configure` | — | — | — | D | — | — | — | — | — | — |
| `agro.operate` | — | D | — | — | — | — | — | D | — | — |
| `estate.operate` | — | D | — | — | — | — | — | — | D | — |
| `audit.read` | O | — | O | — | — | — | — | — | — | — |

Notes:
- Cells marked "D-xx" depend on the decision listed in section 12. Nothing in this matrix is a final business rule.
- Cross-division access is only through an explicit `staff_permissions` row with a reason and an end date (blueprint 9.7). No grant is implied by seniority alone.
- The matrix is data. Changing a cell is an INSERT or UPDATE with audit, not a code change.

### 4.3 Seeded permission catalogue (proposed initial codes)

`org.view_chart`, `org.manage_appointments`, `requests.submit`, `approvals.decide`, `approvals.decide_executive`, `approvals.delegate`, `loans.disburse`, `loans.record_repayment`, `loans.read`, `finance.records.read`, `finance.records.write`, `projects.read`, `projects.edit_budget`, `projects.manage`, `tech.configure`, `agro.operate`, `estate.operate`, `audit.read`, `admin.break_glass` (D-06).

---

## 5. RLS security architecture

### 5.1 Helper library (SECURITY DEFINER, `search_path = public`, STABLE, no inline role lists)

| Function | Returns | Purpose |
|---|---|---|
| `current_staff_id()` | uuid | Staff row for `auth.uid()`. |
| `current_staff_role()` | text | Existing. Platform role only. Used for account-type checks, not for business access. |
| `holds_position(position_id)` | boolean | Open substantive or acting assignment for the caller. |
| `has_permission(code, division_id, department_id)` | boolean | **Target signature, not implemented.** Current 031 function is `has_permission(p_code text)`. Union of active seat grants and person grants, checked against scope. Ignores expired grants. |
| `can_access_division(division_id)` | boolean | Wraps `has_permission` with the division scope. |
| `can_decide_step(instance_step_id)` | boolean | Caller holds the step's required seat (or a valid delegation) and is not the submitter. |
| `is_authorised_delegate(permission_code, amount)` | boolean | Active delegation within scope and amount limit. |

Rules for the library:
- `EXECUTE` is granted to `authenticated` only. Revoked from `anon` and `PUBLIC`.
- Each function is unit-tested in the embedded suite and in staging before it is used in a policy.

### 5.2 Policy pattern

Every business table follows the same four policies, all calling helpers:
- `select`: `has_permission('<area>.read', division_id, department_id) or owner = current_staff_id()`
- `insert`: `has_permission('<area>.write', ...)`
- `update`: `has_permission('<area>.write', ...)` with `with check` repeating the same test.
- `delete`: no policy for ordinary users. Records are not deleted (blueprint rule).

Policies no longer list role text. Migration 030 (adding `ceo` to 57 role lists) is **superseded** by this pattern and should not be applied as written (see section 10, step M1).

### 5.3 Functions and RPCs (addresses S5)

- Trigger-only SECURITY DEFINER functions (`log_audit_event`, `notify_project_event`, `project_expense_fill_refs`, `sync_project_progress`, `assign_management_request`) have EXECUTE revoked from `anon`, `authenticated` and `PUBLIC`. Triggers still fire (the table owner's trigger creation is the only requirement). Verified in tests before and after.
- Business RPCs check `has_permission` (or `can_decide_step`) **inside** the function body and raise on failure, even when the frontend would hide the button.
- Business RPCs use `SECURITY INVOKER` where RLS already covers the operation, to keep one enforcement point.

### 5.4 Admin and break-glass

- `admin` keeps platform administration (`approval_rules`, staff admin). Whether `admin` bypasses business RLS is **decision D-06**. Recommendation: no bypass. An emergency path (`admin.break_glass`) is a grant to a named seat, with mandatory reason and audit row.
- `admin_override_expense` (011) remains admin-only and is reviewed under D-06.

---

## 6. Approval workflow architecture

### 6.1 Definition (versioned)

- `approval_workflows` define a route per request type. Changing a route creates a new `version`. Old versions stay for history.
- `approval_rules` set amount bands per workflow. `rule_type` values:
  - `standard`: normal route by amount.
  - `acting_cap`: maximum amount an acting holder may approve (seeded 25,000, D-02).
  - `alternate_ceo_authority`: amounts above which the CEO's authority applies under the alternate rule (seeded 50,000, D-02).
- `approval_steps` list the required **seat** per step (`required_position_id`), not a role.

### 6.2 Submission snapshot (addresses S4)

On submission, `submit_request` (single RPC):
1. Resolves the workflow version and rule band for the amount.
2. Creates `approval_instances` with `workflow_version` and `submitted_by_staff_id` / `submitted_by_position_id`.
3. Copies every step into `approval_instance_steps` with the required **seat** frozen.
4. Records the initiating action in `audit_log`.

Later changes to workflows, rules or seat holders do not rewrite a submitted instance. The instance follows its frozen route. (Decision D-07 decides whether a frozen seat with a new holder is acceptable. Recommendation: yes, the seat is the approval authority; the holder is checked at decision time.)

### 6.3 Decision

`decide_step(instance_step_id, action, comment)` (single RPC):
1. Caller must be authenticated and not the submitter (`actor_staff_id <> submitted_by_staff_id`). **Self-approval is blocked in the database.** Check constraint and RPC both enforce it.
2. `can_decide_step` must pass: caller holds the frozen seat (or an active delegation covering the step's permission and amount).
3. Writes one `approval_actions` row (append-only) with `actor_position_id` and `delegation_id` if used.
4. Advances the next step, or closes the instance as approved or rejected.
5. Updates the business record's `status` (read model) in the same transaction.
6. Writes `audit_log`.

### 6.4 Vacancy and rejection

- **Vacant frozen seat** (D-08): `on_vacant = escalate` routes to the parent seat (`reports_to_position_id`). `hold` leaves the step pending and notifies the parent. Default proposed: escalate to parent; management confirms.
- **Rejected requests** keep the full instance and history. Resubmission creates a **new** instance linked to the earlier one (`resubmission_of`). It never reopens the old one.
- **Return for correction** (`return`) keeps the same instance and step, and does not change the amount without a new instance.

### 6.5 Thresholds

The three values in the database today (0–5,000 manager tier; 5,000–25,000 manager tier; 25,000+ admin tier, from 006 and 023) and the 25,000 acting cap and 50,000 alternate CEO rule (022) are **not confirmed by management**. They remain configuration rows, not code. The K50,000 threshold is pending confirmation (DEC-006). The design does not assume it.

### 6.6 Routing source

Routing reads `approval_steps` and `approval_rules`. The hardcoded logic in `approval_route` (audit section 3) is replaced. The browser does not compute the approver; it displays the instance's steps returned by RPC (addresses S1 part and `enterprise.js:481`).

---

## 7. Acting appointment and delegation architecture

### 7.1 Acting appointments
- Use `position_assignments` with `kind = 'acting'` (existing).
- Approver and permission effects start and end on the dates; no scheduled job is needed because checks read dates at decision time.
- Acting holder cannot exceed `acting_cap` (D-02). Acting cannot authorise their own appointment.
- Expiry is visible on the chart and in a notification 7 days before end (notification channel per section 9).

### 7.2 Delegations (new `delegations` table)
- Fields: delegator position, delegate staff, one `scope_permission_code` (for example `approvals.decide`), `max_amount`, effective dates, `authorised_by`, `status`.
- Rules:
  - Delegate cannot be the delegator.
  - No re-delegation (`delegations` cannot be the delegate's own grant source).
  - A delegation cannot grant a permission the delegator's seat lacks.
  - Maximum delegation duration: 30 days (D-10, APPROVED, "30 days; executive tier excluded"). This limit does not apply to temporary division access, which is a separate proposal (N-07, PENDING MANAGEMENT APPROVAL; see [phase2-final-management-decisions.md](./phase2-final-management-decisions.md)).
  - Delegated approval cannot approve a request the delegate submitted (self-approval rule).
- Each use writes `approval_actions.delegation_id` and `audit_log`, so reviewers see "approved by X on behalf of Y under delegation Z".

---

## 8. Audit and accountability architecture

### 8.1 Columns (addresses S6)

`audit_log` gains: `actor_staff_id`, `actor_position_id`, `actor_department_id`, `delegation_id`, `entity`, `entity_ref`, `action`. Existing `actor_id`, `actor_role`, `old_data`, `new_data` are kept.

Each row records: who (staff), which seat was active (position), which department, what (action, entity, ref), previous and new state, and timestamp. This meets blueprint 9.8.

### 8.2 Immutability (addresses S11)

- `REVOKE UPDATE, DELETE, TRUNCATE` on `audit_log` from `anon`, `authenticated`, `PUBLIC`.
- A `BEFORE UPDATE OR DELETE` trigger raises an exception as a second control, even for the owner role.
- No RLS delete policy. Verification is a test that attempts UPDATE and DELETE as `authenticated` and expects rejection.
- Status: **implemented in 032 and verified on the embedded suite.** T35 checks that UPDATE and DELETE raise the append-only error. TRUNCATE is checked by T7 (migration 012), which expects `authenticated` to be denied. Live policies and grants have not been inspected against the repo (review S7).

### 8.3 Writers

- Single writer function `log_audit_event` (SECURITY DEFINER, EXECUTE revoked from client roles per S5). Called only by triggers and the decision RPCs.
- Audit is written in the same transaction as the change, so a failed change leaves no audit row and a successful change always has one.

### 8.4 Reporting

- `v_approval_history` (view) for each instance.
- Management audit view (`audit.read` permission) for the Phase 9 demonstration (blueprint 9.11 item 9).

---

## 9. Frontend integration architecture

### 9.1 Principles
- The browser never decides authority. It renders what the backend returns and relies on the backend to reject everything else.
- No role lists in JavaScript (addresses S1 frontend part, S2, S10).

### 9.2 Contracts
- `my_context()` RPC returns: staff id, display name, platform role, active seats (position id, title, department, division, substantive or acting, end date), and the permission codes with scopes.
- `get_visible_nav()` derives sidebar items from permissions (blueprint 6.1). Replaces the role-driven tabs at `enterprise.js` lines 167, 231, 390–391, 468–469, 691.
- Approval buttons: `get_step_rights(instance_step_id)` returns whether the caller may decide. Replaces `canDecide` at `enterprise.js:481`.
- Dashboards: RPCs per dashboard, filtered by RLS (blueprint 6.2).
- Chart: `v_org_chart` only.

### 9.3 Hardcoded data (addresses S10)
- `enterprise.js:695` fallback manager name is replaced by a lookup of the current holder of the configured seat (for example "Business Operations Manager"), read from the database.
- `index.html:966` report title is read from a `settings` row (`report_title`), not typed in the UI.
- Default approver `'admin'` at `enterprise.js:510` is removed. An unmatched rule returns an error from the RPC.

### 9.4 Notifications
- Routed to the seat's current holder at the time of routing, and to the parent seat on escalation. Delivered through existing `project_notifications` / notification tables, with recipients chosen by the database (not by the browser).

### 9.5 Testing
- Each visible control has one browser check per role (blueprint 9.9). A control present in the browser but rejected by the backend is a defect.

---

## 10. Existing-to-proposed migration plan

Each step is a separate migration or change, reviewed and tested before the next. Each has a rollback. Nothing is applied to live until staging (or the embedded suite, where staging is blocked) has passed, and the owner has taken a backup.

| Step | Change | Addresses | Live impact | Rollback |
|---|---|---|---|---|
| **M0** | Management decisions in section 12 recorded in `DECISIONS.md`. | All decisions | None | n/a |
| **M1** | Hold **030** (CEO role parity) as written. Replace with the helper pattern in M5. Do not apply 030 live. | S2 | None | n/a |
| **M2** | Reconcile migration history: record how each live change was applied (`supabase migration repair`, no data change), so repo 000–029 and live match. Re-run the read-only inventory and compare. | S7 | Metadata only | Repair again |
| **M3** | Revoke EXECUTE on the five trigger-only SECURITY DEFINER functions from `anon` (then `authenticated`/`PUBLIC` after verification). Tests confirm triggers still fire. | S5 | Permission change only | Re-grant |
| **M4** | Extend `audit_log` with actor position and department columns; add append-only revoke and trigger; add verification tests. Keep existing columns. | S6, S11 | Additive | Drop new columns (keep data) |
| **M5** | Create `permission_catalog`, `position_permissions`, `staff_permissions`, `delegations`, helper functions. Seed codes. No policy change yet. Dual-check tests. | S1 (foundation) | Additive, no behaviour change | Drop new objects |
| **M6** | Add `division_id` and `department_id` to business tables and `positions`. Backfill from approved mapping (D-11). Nullable first, then `not null` once backfilled. | S8 | Additive, then constraint | Drop columns |
| **M7** | Replace policies table by table (`management_requests`, `project_expenses`, `projects`, `loans`, `repayments`, `clients`, `collateral`, `company_transactions`, `division_budgets`, etc.) with the helper pattern. Each table is its own migration with tests: old policy fails the new test, new policy passes. Resolves D-01 per decision. | S1, S2, S3, S8 | Access changes, staged per table | Restore prior policy from the migration file |
| **M8** | Approval tables (`approval_workflows`, `approval_rules`, `approval_steps`, `approval_instances`, `approval_instance_steps`, `approval_actions`), `submit_request` and `decide_step` RPCs. Existing `management_requests` rows: open requests migrated to an instance on the **current** route (one-off, recorded); closed requests keep their status and get a `legacy` instance marker. | S4 | Data migration, owner backup first | Keep old `approval_route` until verified; switch RPC by feature flag in the database (a settings row) |
| **M9** | Delegations RPCs and `approvals.delegate`. | Blueprint 3.3 | Additive | Drop |
| **M10** | Frontend: `my_context`, `get_visible_nav`, `get_step_rights`, removal of role lists and `canDecide`, hardcoded names replaced. Browser tests per role. | S1, S2, S10 | UI only | Revert commit |
| **M11** | Staging rehearsal: all of M3–M10 on the demo environment with demo employees (Phase 9). Demo report produced. | Phase 9 acceptance | Staging only | n/a |
| **M12** | Production: owner backup, management approval of the Phase 9 report, then apply M3–M10 in order, with the browser smoke test after each step. | Phase 10 | Production | Per step |

Ordering rule: M3 and M4 can go first because they reduce risk and do not change who can do what. Access changes (M7) and approval changes (M8) come only after the tests from M5 exist.

Items that must **not** be done: deleting audit or business rows, editing `employee_no`, re-running seeds 024–026 against live, or applying demo seed data to production (blueprint: "demo data must never accidentally enter production").

---

## 11. Environments

| Environment | Purpose | Status |
|---|---|---|
| Development | Programmer builds and tests against the embedded Postgres suite (`supabase/tests/run-010-011.js`). | Exists. Test suite must be reinstalled before the next run. |
| Staging / Demo | Separate Supabase project. Demo employees `TRI-EMP-901..910`, `is_demo = true`. Management tests here. | **Blocked**: free plan allows 2 active projects (decision D-12). |
| Production | Actual employees. No demo data. | Live `trimeldal-loans`. |

Demo accounts must be disabled or removed before production deployment. Production numbers must stay below 900 (existing staff format is `TRI-EMP-###`).

---

## 12. Decisions requiring management approval

These are **not assumed** in this design. Each must be answered before the relevant step.

| ID | Decision | Options | Recommendation | Needed before |
|---|---|---|---|---|
| D-01 | May loan officers change project budgets? (S3, T30 fails) | (a) No: restrict `projects.edit_budget` to CEO, BD Manager, Project Supervisor. (b) Yes: keep and update T30. | (a) | M7 |
| D-02 | Acting cap (seeded 25,000) and alternate CEO authority (seeded 50,000), and the acting overlap rule. | Confirm values, or change. | Confirm before any acting approval is enabled | M8 |
| D-03 | Platform roles for officers (Technology, Finance, Agro, Estate). `staff_role_check` allows `ceo, admin, manager, loan_officer, cashier, client` (the T23 note mentions `requester`, which must be checked on live). | (a) Add a generic `staff` platform role, with authority only from seats. (b) Keep mapping officers onto `loan_officer` / `cashier`. | (a), since authority comes from seats and the platform role is only an account type | M5 |
| D-04 | Who may create or end appointments (`org.manage_appointments`)? | CEO only; CEO and admin; board. | CEO and admin | M5 |
| D-05 | Does the CEO hold manager-level operational rights (030), and may the CEO disburse loans? | Yes/no per permission. | Confirm per permission in the matrix | M7 |
| D-06 | Does `admin` bypass business RLS, or only platform administration? Keep `admin_override_expense`? | No bypass plus break-glass seat; or keep bypass. | No bypass, break-glass with reason and audit | M7 |
| D-07 | Approval snapshot: frozen **seat**, or frozen **named person**? | Seat (holder checked at decision time) or person. | Seat | M8 |
| D-08 | Vacant seat in an approval route. | Escalate to parent seat, or hold. | Escalate to parent | M8 |
| D-09 | Include `permission_groups` (blueprint 3.2)? | Yes or no. | No, unless management needs named bundles | M5 |
| D-10 | Maximum delegation length and whether delegation may cover executive tier. | e.g. 30 days; executive excluded. | 30 days; executive excluded | M9 |
| D-11 | Division and department of existing records (backfill mapping). | Management supplies the mapping per record type and existing staff. | Supplied as a reviewed mapping file | M6 |
| D-12 | Staging project: pause or upgrade Supabase (plan limit of 2 active projects). | Pause an existing project, upgrade plan, or wait. | Owner decision | M11 |
| D-13 | Cross-division access: list of explicit grants (for example loan officer reads Agro records). | Management list. | None granted until listed | M7 |
| D-14 | K50,000 alternative approval rule (DEC-006). | Confirm, change, or drop. | Owner/management | M8 |
| D-15 | Resubmitted requests: new instance (recommended) or reopen. | New instance / reopen. | New instance | M8 |
| D-16 | Retention of audit log and demo data. | Retention period; demo cleanup date. | Keep audit indefinitely; demo removed before production | M4, M12 |
| D-17 | Myziel Chilambe login. | Owner creates Supabase login. | Pending Auth until owner acts (per executive instruction) | M10 |
| D-18 | Phase 10 sign-off: production backup and management approval. | Owner takes this responsibility. | Owner | M12 |

**Status (2026-12-13).** APPROVED: D-01, D-02, D-03, D-04, D-05, D-06, D-07, D-08, D-09, D-10, D-13, D-14, D-15, D-16. D-11 principle APPROVED, with the draft mapping PENDING MANAGEMENT verification. D-12 is OPEN (local-only staging in use until the owner decides). Loan officers cannot delete projects, and the `staff` platform role does not read projects (recorded in `DECISIONS.md`). PENDING OWNER ACTION: D-17, D-18. The authoritative record is `DECISIONS.md`. Register: [phase2-d11-d13-registers.md](./phase2-d11-d13-registers.md). Closure detail is in [phase2-management-closure-report.md](./phase2-management-closure-report.md). Decision recommendations for D-11, D-13 and D-16: [phase2-management-decision-document.md](./phase2-management-decision-document.md).

---

## 13. Phase 1 findings: how this design addresses each one

| # | Finding (from Phase 1) | Design response | Step |
|---|---|---|---|
| S1 | Role lists duplicated across RLS, RPCs and frontend | Helper library (5.1), policy pattern (5.2), frontend contracts (9.2), no role lists in JS | M5, M7, M10 |
| S2 | CEO parity missing in frontend and RLS | Authority from seats and permissions, not role text; CEO parity expressed as grants (4.2, D-05). 030 held. | M1, M7, M10 |
| S3 | Loan officer can change project budget (D-01) | Permission `projects.edit_budget`, decided by D-01 | M7 |
| S4 | Approval sequence not snapshotted | Snapshot at submission (6.2), append-only actions (6.3), seat frozen (D-07) | M8 |
| S5 | Five SECURITY DEFINER functions executable by `anon` | EXECUTE revoked; RPC checks inside bodies (5.3) | M3 |
| S6 | Audit rows do not record active position | Columns added (8.1) | M4 |
| S7 | Migration history mismatch | Reconciliation (M2) before any further live change | M2 |
| S8 | No department or division isolation | `division_id` and `department_id`, scoped permissions, explicit cross-division grants (5, 4, D-13) | M6, M7 |
| S9 | Officer roles missing from `staff_role_check` | Generic `staff` platform role, authority from seats (D-03) | M5 |
| S10 | Hardcoded names in UI | Lookups and `settings` row (9.3) | M10 |
| S11 | Audit log immutability not verified | Revoke plus trigger plus test (8.2). Verification first. | M4 |
| S12 | `docs/audit-and-roadmap.md` predates 027–030 | Superseded by Phase 1 and Phase 2 docs. Mark as superseded in M0. | M0 |
| S13 | Mojibake in `docs/org-architecture-design.md` section 9 | Re-check and fix in M0 (documentation only). | M0 |

Proposed corrections 1–8 from Phase 1 are covered: 1 (helpers and platform role), 2 (division and department), 3 (snapshot), 4 (delegations and permission catalogue), 5 (revoke anon), 6 (actor position and append-only), 7 (no role lists in frontend), 8 (migration reconciliation).

---

## 14. Test strategy for the target design

- **Embedded suite** (`supabase/tests/run-010-011.js`): one test per helper, per policy, per decision rule, per delegation rule and per audit rule. Each correction is written to fail before the change and pass after.
- **Isolation tests**: check `rowCount` on UPDATE, because RLS returns zero rows without an error (see existing finding notes in TESTING.md).
- **Browser tests**: one check per role per visible control, on staging, then a smoke test on production after each live step.
- **Acceptance**: the Phase 9 criteria (blueprint 9.12) are met on staging before M12.

---

## 15. What this design does not do

- It does not choose business thresholds, approval routes, or cross-division access. Those are listed in section 12.
- It does not change the live database, the repository migrations, or `index.html` / `js/*.js`.
- It does not replace the existing demo tests (T28–T31). They remain and are extended in M5–M9.

---

## 16. Next actions (after review)

1. Management answers section 12 (at minimum D-01, D-02, D-03, D-07, D-12).
2. Approve M0–M2 (documentation, reconciliation). These are safe to start.
3. Approve M3–M4 (security hardening, no behaviour change).
4. Phase 3 onward begins only after items 1–3 are approved.

## 17. Phase 4 Step 1: identity and access control (status)

Migration `038_identity_access_control.sql` with rollback `supabase/rollback/038_rollback_identity_access_control.sql`.

Implemented:
- `staff.status` (active / suspended / terminated) with reason, timestamp and actor. `is_active` is derived from status.
- Audited `set_staff_status` (admin-only; no self-change; terminated is final; reason of at least 10 characters).
- Hard delete of staff blocked (policy dropped, DELETE revoked, trigger always raises).
- `current_staff_role()` returns `'none'` instead of NULL for unknown or inactive users, so guards fail closed.
- Approval authority is positions-only (`private.can_decide_step` requires active status and an approver seat). The Admin bypass and vacant-seat role fallback are removed from the approval, expense, override and closure functions.
- Acting-approver cap is one rule, `private.acting_cap_breached`, used by management requests, expense approval and budget override. Admin and CEO status are not exemptions. The alternate-CEO exemption on management requests is unchanged.
- `delegations_insert` allows only the delegator to create a delegation. Admin may still revoke, as a safety control.
- Rollback round trip: a terminated leaver stays `terminated` after reapply. The 038 backfill maps inactive staff to `terminated` when a `TERMINATE` audit row exists, otherwise `suspended`.
- Sign-in shows distinct suspended and terminated messages (`index.html`).

Financial authority (migration `039_financial_authority.sql`, rollback `supabase/rollback/039_rollback_financial_authority.sql`):
- FA1 Loan approval: `approve_loan(p_loan_id)` requires an active holder of the `manager` approval position. The originator is refused. A direct update to `approved` is refused unless the server-issued `approve_loan` write token is valid. Admin status alone grants no approval authority.
- FA2 Execution separated from approval: `disburse_loan` keeps the role gate (`manager` and `cashier` only). `mark_project_expense_paid` is authorised by the catalogue permission `finance.expenses.pay` (Phase 4 Step 2), checked with `has_permission()`. It is granted only through a position or a dated staff grant, never by role. Admin, loan officers and any other role without a grant are refused. The approver, the originator and the expense requester are refused for payment. A null approver or requester is refused (fail closed).
- FA3 Two-step paid-expense reversal: `request_expense_reversal` (manager or cashier, reason of at least 10 characters) and `approve_expense_reversal` (manager seat holder). The approver must differ from the requester of the reversal, the requester of the expense and the approver of the expense. `reverse_project_expense` now refuses every caller. Audit action `REVERSAL_REQUEST` is added to the `audit_log` action check.
- Open for management: whether `manager` should keep execution rights, or a dedicated cashier role should be enforced; whether the Disburse button should remain hidden from Admin (the UI now does this).

Phase 5 requirement (documented, not yet implemented):
- Delegated approval (037 `approvals.delegate`) is not wired into `private.can_decide_step`. Until Phase 5 implements it, unsupported delegated approvals fail closed.

Evidence:
- `run-038-identity.js`: 13 PASS, 0 FAIL (I1–I10, I12–I14; there is no test I11 in the file, so the numbering has a gap). I12 admin delegation refusal, I13 acting cap on expense approval and override, I14 rollback and reapply with terminated leaver preserved.
- `run-010-011.js`: 44 of 44 PASS (T1–T21 updated for position-based approval).
- `run-031-035-rollback-g03.js`, `run-037-delegations.js`, `run-integrity.js`: exit 0.

Known limitations and open items:
- Execution roles (manager, cashier) for payment and disbursement, and the two-step reversal, are implemented in 039 and await management confirmation.
- Delegated approval (037) is not yet wired into `can_decide_step`; Phase 5.
- MFA and server-side session expiry depend on Supabase configuration and are not testable locally.
- Hosted Supabase unverified; staging blocked by D-12. Division scoping awaits D-11.
- Approver-not-disburser: closed in 036/039 by `approved_by_user_id` (set from `auth.uid()`, refused by `disburse_loan`, tests AD-1 and RB36-6). Legacy loans with no approver id stay fail-closed until re-approved. Remaining residue is display-only: the text `approved_by` field is not used for authorisation.

### Phase 4 Step 2: central permission engine (status)

Migration `040_delegation_grantor_binding.sql`, rollback `supabase/rollback/040_rollback_delegation_grantor_binding.sql`.
- Gap closed: `delegations.granted_by` could name any staff member. For signed-in callers the trigger `delegations_bind_grantor` now requires `granted_by` to be the delegator (the signed-in staff member), mirroring `bind_permission_grantor` in 035. Database-owner sessions are unchanged.
- Admin cannot create a delegation in another delegator's name (RLS from 038, tested as D6c).
- `has_permission()` has no admin clause. Every catalogue code it checks is in `permission_catalog`: `projects.edit_budget`, `approvals.delegate`, `finance.expenses.pay`.
- Rollback 037 also drops the 040 function, so the rollback order is safe. Rolling back 040 removes only the grantor check and reapplication restores it (RB4).

Evidence:
- `run-037-delegations.js`: 33 PASS, 0 FAIL (D6b, D6c and RB4 added for this step).
- `run-038-identity.js`: 13 PASS, 0 FAIL. `run-integrity.js`: 19 PASS, 0 FAIL.

Open for management (not changed in this step):
- Expense reversal approval is position-based by decision: `approve_expense_reversal` requires `private.can_decide_step('manager', auth.uid())` and an independent approver. It is deliberately not gated by `finance.expenses.pay`. Request is role-gated (manager or cashier).
- Management must grant `finance.expenses.pay` through a position or dated staff grant before any existing cashier or manager can record payments. Seed data grants none.

### Phase 4 Step 3: database security and division isolation (status)

Migration `041_division_access_helper.sql`, rollback `supabase/rollback/041_rollback_division_access_helper.sql`.
- Added `private.user_division_ids(uuid)` and `public.has_division_access(text)`. Division access comes only from a current position (`v_current_staff_org`) whose `positions.division_id` is set. It is fail-closed: a null division, an unmapped position, a vacant seat, an expired assignment, a suspended or terminated holder, an unknown user and anon all get `false`. Admin status grants nothing.
- Grants: both functions are revoked from `public` and `anon`. `has_division_access` is granted to `authenticated` only.
- Rollback drops only the two functions. No table, policy or data changes, so no data-loss guard is needed.
- Tested in `supabase/tests/run-041-division.js` (D1–D7): own division allowed, other division denied, unmapped holder denied, null argument denied, admin without a position denied, expired assignment denied, unknown user and anon denied, suspension removes access at once, and rollback then reapplication keeps the behaviour.

Deferred (not completed in this step, needs management sign-off):
- D-11 mapping is pending. The proposal is in `docs/phase2-d11-d13-registers.md` Part A. No division assignments have been made. Unmapped positions stay denied.
- Existing RLS policies on projects, loans and expenses are NOT yet wired to `has_division_access`. Live rows have no division mapping, so wiring now would lock out current users. Wiring is a separate change after D-11 is approved.
- Legacy role-string policies (migrations 001–006, 029) are unchanged, per the Step 3 scope decision.

Security review and fixes (migration `042_least_privilege_grants.sql`, rollback `supabase/rollback/042_rollback_least_privilege_grants.sql`):
- Finding: `authenticated` held TRUNCATE on every public table through Supabase default privileges. TRUNCATE bypasses RLS. Fixed by revoking TRUNCATE from `public`, `anon` and `authenticated` (audit_log excluded; already append-only).
- Finding: 16 trigger-only functions were executable by PUBLIC, and so by `anon` and `authenticated`. Fixed by revoking EXECUTE. Trigger firing does not need caller EXECUTE privilege.
- Checked with no gap found: no SECURITY DEFINER function lacks a pinned `search_path`; every public table has RLS enabled; `anon` has no table privileges; `audit_log` rejects direct writes from `authenticated`.
- Data-preservation risk: none. Only privileges change. Rollback re-opens the two findings and should be used only for a controlled reversal.
- Tested in `supabase/tests/run-042-grants.js` (G1–G4): TRUNCATE denied (catalog and functional), trigger functions not executable by anon or authenticated, audit_log direct write denied, and rollback then reapplication restores and re-removes the grants with row counts preserved.
- Not changed (management decision needed): Admin has `for all` policies on org tables from migration 019 (`*_admin_write`). Admin can therefore write positions and assignments directly. Database triggers still enforce the position and assignment rules. Narrowing this to RPCs is a separate decision.
- Not changed (deferred): the RLS wiring for `has_division_access` (blocked on D-11) and the legacy role-string policies.

Audit coverage for authority tables (migration `043_audit_authority_tables.sql`, rollback `supabase/rollback/043_rollback_audit_authority_tables.sql`):
- Finding: `positions`, `position_assignments`, `position_permissions`, `staff_permissions`, `permission_catalog`, `supervisory_orgs` and `departments` had no audit trigger. Admin's direct writes on these tables (kept by management direction) were therefore unaudited.
- Fixed by attaching the generic `trg_audit_<table>` trigger (`log_audit_event`) to those seven tables. Admin's access is unchanged; only audit rows are added. The migration uses drop-then-create so it reapplies cleanly after the G-03 rollback sequence.
- Known weakness: `log_audit_event` takes `record_id` from `id`, so composite-key tables (`position_permissions`, `staff_permissions`) log a null `record_id`. Old and new row values are still recorded.
- Other tables without an audit trigger (`repayment_schedule`, project templates and notifications, `client_communications`, `notification_reads`, `people_processes`, `policy`) are not changed. Scope needs a management decision.
- Tested in `supabase/tests/run-043-audit.js` (A1–A4): all seven triggers attached, Admin insert audited with the correct actor, update audited as UPDATE, and rollback removes the triggers while keeping audit rows, with reapplication restoring them.

Step 3 closing audit (catalog check on the full migration set, local PostgreSQL 19):
- All 46 public tables have RLS enabled. No table gives `anon` any privilege. `authenticated` has no TRUNCATE. `write_tokens` and `audit_log` have no client DML. `policy` has RLS with no policies, so it is default-deny.
- No SECURITY DEFINER function is executable by `anon`. 41 definer functions exist, and their internal role and position checks are unchanged.
- No critical gap found. Medium gaps recorded as deferred: `repayment_schedule` (financial, writable by staff roles), `client_communications`, `notification_reads`, `project_notifications`, `project_task_comments`, `project_templates` family and `people_processes`, which have no audit trigger. `people_processes` also matches staff to rows by `full_name` text, not by staff id. The fix is a future audit migration and an identity review. Neither is a Step 3 blocker.

Step 3 status: **CLOSED FOR DEVELOPMENT** with the deferrals above. D-11 mapping and division-specific RLS remain pending management approval. No hosted Supabase test has been run.

### Phase 4 Step 4: management authority and separation of duties (status)

Migration `044_management_authority_separation.sql`, rollback `supabase/rollback/044_rollback_management_authority.sql`.
- Review finding: the approval RPCs (`decide_management_request`, `decide_project_expense`, `admin_override_expense`, `decide_project_closure`, `approve_loan`, `disburse_loan`, `approve_expense_reversal`) already use position-based authority with no Admin role bypass. No change was needed for them.
- Gap fixed: `record_repayment` allowed the `admin` role to record cash repayments. Admin is now removed. Manager, loan officer and cashier keep execution authority.
- Gap fixed: `reverse_repayment` allowed the `admin` or `manager` role to reverse repayments with no approval. It now requires `private.can_decide_step('manager', auth.uid())`, the same approver-seat check used for other approvals. Admin status and a manager without an approver seat are refused.
- Gap fixed: the `cashbook_staff_insert` policy let Admin insert ledger rows directly. Admin is removed. Manager and cashier keep direct insert access, as before.
- Admin's organisational write access (migration 019) is unchanged. Admin still cannot approve or execute financial transactions.
- Account history and audit rows are not altered. The rollback restores the 002 definitions exactly.
- Repayment recording uses the central permission engine: `record_repayment` checks `public.has_permission('loans.record_repayment')`. The permission is granted explicitly to positions or named staff. Admin and the role string alone grant nothing. Repayment recording is restricted to authorised operational staff.
- Loan hard delete removed: the `loans_delete_admin` policy (migration 003) is dropped and DELETE is revoked from `anon` and `authenticated`. Loan records are preserved.
- New audited cancellation RPC `public.cancel_loan(p_loan_id, p_reason)`. It requires a current approver-position holder, a non-empty reason, a status of draft, submitted, assessed or approved (before disbursement), and no repayments. It sets status `cancelled` (added to `loans_status_check`) and writes an explicit `CANCEL` audit row with the reason (added to `audit_log_action_check`). The generic loan audit trigger also records the update.
- Tested in `supabase/tests/run-044-management-authority.js` (X1–X10): Admin refused on record, reverse, direct ledger insert and cancellation; manager without the grant refused on record; cashier with the grant records; approver-seat holder passes the reversal and cancellation gates; manager without a seat and cashier refused on cancel; Admin DELETE on loans denied and the loan preserved; cancellation blocked for empty reason and for loans with repayments; cancellation audited and not repeatable; rollback restores Admin's access and reapplication removes it again.
- Rollback refuses to run while cancelled loans or `CANCEL` audit rows exist, so cancellation records are never dropped.

Operational impact (management to confirm before go-live):
- Castrol Chilambe (Admin, per migration 001) can no longer record repayments or reverse them. Repayment recording needs the `loans.record_repayment` grant on a position or named staff (for example a cashier seat). Reversal and cancellation need an approver seat.
- Live position grants of `loans.record_repayment` must be set up before go-live. Until then, repayment recording fails closed for everyone except staff who hold the grant.
- Reversal approval is a single approver-seat check, as agreed for approvals. It does not yet enforce a second person separate from the original recorder. Two-person repayment reversal is not agreed and is not implemented.

Deferred (needs management decision, not changed in this step):
- The two-person rule for repayment reversal is not introduced. It stays deferred until formally approved.
- Admin's direct write policies on org tables (019) remain, per Step 3 direction.
- D-11 mapping and division-specific RLS remain pending.

Step 4 status: **DEVELOPMENT COMPLETE, PENDING MANAGEMENT SIGN-OFF**. Regression run on local PostgreSQL 19: 037, 038, 039, 041, 042, 043, 044 and integrity suites all pass. No hosted Supabase test has been run. Nothing is pushed or deployed.

### Phase 4 Step 5: API and transaction security (status)

Migration `045_enterprise_money_authority.sql`, rollback `supabase/rollback/045_rollback_enterprise_money_authority.sql`, test `supabase/tests/run-045-enterprise-money.js` (E1–E9).

- Audit result: all public and private functions were checked for grants, SECURITY DEFINER and search_path. No function is executable by PUBLIC or anon. Helpers that take a user id are not executable by client roles. Every authenticated-callable RPC has a seat, permission or role gate. `write_audit_decision` and `issue_write_token` are not executable by authenticated.
- Gap fixed: `js/enterprise.js` wrote balance-changing rows straight to PostgREST. Under 003 RLS, any admin, manager or cashier could insert company transactions, create wallets with an opening balance, or overwrite a wallet balance through a reconciliation PATCH, with no permission check. Audit triggers (003) already logged these writes, so the gap was authority, not audit.
- Fix: three security-definer RPCs, each gated by `has_permission('finance.records.write')` (existing catalogue entry, granted explicitly, no automatic Admin grant):
  - `record_company_transaction`: validates amount > 0 and a non-blank description. `recorded_by` comes from the session, not the client.
  - `create_mobile_money_wallet`: validates opening balance >= 0 and a non-blank account number.
  - `reconcile_mobile_money_wallet`: locks the wallet, refuses inactive or unknown wallets and negative actuals, writes the reconciliation and sets the balance in one transaction.
- Direct INSERT, UPDATE and DELETE on `company_transactions`, `mobile_money_wallets` and `mobile_money_reconciliations` are removed for `anon` and `authenticated`. Read policies are unchanged. `enterprise.js` now calls the RPCs at the four write sites (company transaction, division transaction, wallet creation, reconciliation).
- Tested (E1–E9, 9/9 pass): Admin and a manager without the grant are refused on all three RPCs; direct table writes by a cashier are refused; the cashier with the grant records, creates, and reconciles; validation refuses bad input; wallet creation writes an audit row; reconciliation records variance and sets the balance; reads are unchanged.

Operational impact (management to confirm before go-live):
- Live position grants of `finance.records.write` must be set up. No migration grants it, so until then these three actions fail closed for everyone. Admin receives no automatic grant.
- Existing cashiers and managers lose direct write access to these tables. Their work now goes through the RPCs and needs the grant.

Deferred (not changed in this step):
- `assets_liabilities` and `division_budgets` still accept direct writes from leadership roles. They do not change balances, so they are outside this fix.
- `projects` `completion_pct` is still PATCHed directly. It is not a balance and is governed by the 034/035 project write guards.
- Division-scoped checks on these RPCs are not added. D-11 mapping and division RLS remain pending management approval.
- `api/daily-report.js` (service-role route) and `vercel.json` were checked only for their auth gate, not in depth. A full review is still open.
- Hosted Supabase and MFA testing remain untested.

Step 5 status: **SIGNED OFF by management (development). Targeted run: 045 (E1–E9) passes, 41 migrations applied.** Sign-off does not cover go-live. The operational impact above must be complete before production. Nothing is pushed or deployed.

