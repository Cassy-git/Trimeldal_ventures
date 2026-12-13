# Phase 3 Readiness Assessment

Status: **PLANNING ONLY – PHASE 2 OPEN – PHASE 3 NOT AUTHORISED**

Branch: `org-stage-3` (development). Nothing in this document is applied, deployed or merged.

This assessment is a planning document. It does not approve decisions. The management direction for R, N and G items is recorded as APPROVED DIRECTION in `DECISIONS.md` DEC-009, within the scope limits stated there. Phase 2 exit gates are not satisfied. Checks that have not been run are marked **NOT VERIFIED**.

Related documents: [phase2-final-management-decisions.md](./phase2-final-management-decisions.md) (exit gates in section 8), [phase2-management-closure-report.md](./phase2-management-closure-report.md), [phase2-target-architecture.md](./phase2-target-architecture.md), [phase2-technical-review.md](./phase2-technical-review.md), [phase2-d11-d13-registers.md](./phase2-d11-d13-registers.md), `DECISIONS.md`.

---

## 1. Status of Phase 2 work

| Area | Status | Evidence |
|---|---|---|
| Seven existing divisions and display names | Verified against migrations and seeds. Live database NOT VERIFIED | `supabase/migrations/003_company_enterprise.sql` lines 195–201 |
| Current division managers | Operational assignments only. Formal confirmation pending | Dashboard; `DECISIONS.md` lines 163, 165, 167, 169 |
| Organisational structure (D-11) | Mapping principle approved. Actual mapping PENDING MANAGEMENT APPROVAL | `DECISIONS.md` lines 21, 46, 48 |
| Mobile Money placement (N-02) | APPROVED DIRECTION (DEC-009). Creation on hold until a `mobile_money` slug is approved | Section 3 of the decision schedule |
| Prime Finance placement (N-03) | APPROVED DIRECTION (DEC-009), conditional. PENDING MANAGEMENT APPROVAL until defined | Section 3 of the decision schedule |
| D-12 staging | OPEN. Local-only interim use | `DECISIONS.md` line 22 |
| D-13 permission enforcement | NOT database-enforced. `has_permission()` has no division scope | `supabase/migrations/031_permission_model.sql` |
| D-16 audit retention | Approved: indefinite | `DECISIONS.md` line 26 |
| DEC-006 general retention | Approved baseline (10 years). Legal review PENDING | `DECISIONS.md` line 173 |
| Self-approval controls | Code reviewed. Live NOT VERIFIED | Decision schedule section 3c |
| Loan disbursement approval gap | Identified in code. Not fixed. Live NOT VERIFIED | `supabase/migrations/002_full_lending_system.sql` lines 294–345 |
| Expense payment separation gap | Identified in code. Not fixed. Live NOT VERIFIED | `supabase/migrations/011_audit_coverage.sql` lines 255–279 |
| Technical verification (RLS, grants, functions, triggers, staff roles, migration history) | NOT VERIFIED | Section 4 below |
| Rollback scripts for migrations 031–035 | Local drafts exist in `supabase/rollback/` (untracked); tested only in embedded PostgreSQL; not verified against remote | No remote verification; migration history not reconciled |
| Production backup evidence and owner sign-off (D-18) | PENDING OWNER ACTION | `DECISIONS.md` |

---

## 2. Decisions that must be approved before Phase 3

Management approval is required for each item. No item below is approved by this document.

| Ref | Decision | Recommendation | Approver | Status |
|---|---|---|---|---|
| N-01 | Name of the Loans division | Trimeldal Loans (existing display name) | Management | APPROVED DIRECTION (DEC-009) |
| N-02 | Placement of Mobile Money | Independent division, subject to approval | Management | APPROVED DIRECTION (DEC-009). Creation on hold |
| N-03 | Placement of Prime Finance | Business unit under Trimeldal Loans, conditional | Management | APPROVED DIRECTION (DEC-009), conditional. Prime Finance placement stays PENDING MANAGEMENT APPROVAL until defined |
| N-04 | Lending finance versus corporate Finance and Administration | Separate operations | Management | APPROVED DIRECTION (DEC-009) |
| N-05 | HR and Legal structure | Departments under Corporate | Management | APPROVED DIRECTION (DEC-009) |
| N-06 | D-13 permission enforcement | Database-enforced division-scoped permissions | Management | APPROVED DIRECTION (DEC-009). Not enforced until migration and tests exist |
| N-07 | Temporary division access | Maximum 30 days, subject to approval (separate from D-10) | Management | APPROVED DIRECTION (DEC-009) |
| N-08 | Data retention per record class | Obtain legal advice before fixing periods | Management with counsel | APPROVED DIRECTION (DEC-009). Counsel review PENDING OWNER ACTION (O-05) |
| N-09 | Audit archive | Secure, access-controlled archive | Management | APPROVED DIRECTION (DEC-009) |
| N-10 | Hosting location and statutory position under Data Protection Act No. 3 of 2021, s.70 | Verify the region and the legal position with counsel | Owner with counsel | NOT VERIFIED |
| G-01 | Dual role of the Acting CEO and divisional manager | Confirm in writing; route items Fridah raises to the alternate | Management | APPROVED DIRECTION (DEC-009). Alternate not named (OPEN) |
| G-02 | Three-person separation for money flows (requester, approver, payer or disburser) | Adopt as a rule for expenditure and loans | Management | APPROVED DIRECTION (DEC-009) |
| G-03 | Database enforcement of G-02 | New migration, with tests written first | Management, then owner | APPROVED DIRECTION (DEC-009). Migration on hold |
| G-04 | Cashier role split (raising versus paying) | Split once cashier seats are approved | Management | APPROVED DIRECTION (DEC-009) |
| G-05 | Concentration of holdings (Castrol) | Name a second approver for affected money flows | Management | APPROVED DIRECTION (DEC-009). Second approver not named (OPEN) |
| G-06 | Division-manager links | Confirm each as a formal appointment, or use seats only | Management | APPROVED DIRECTION (DEC-009). Per-division choice OPEN |
| G-07 | "Finance Officer" term | Define as a seat, or drop the term | Management | OPEN. NOT APPROVED |

Already approved and not re-opened: D-01 to D-10, D-13 ("None until listed", `DECISIONS.md` line 23), D-14, D-15, D-16 ("Keep audit indefinitely; remove demo before production", line 26), DEC-006 baseline (legal review pending), and the D-11 principle. Their wording is in `DECISIONS.md` and is not changed by this document.

---

## 3. Technical blockers that must be resolved

| # | Blocker | Current state | Resolution required | Owner |
|---|---|---|---|---|
| B-1 | Live RLS policies | NOT VERIFIED | Read-only verification (section 4.1) | Owner authorises |
| B-2 | Grants and SECURITY DEFINER functions | NOT VERIFIED | Read-only verification (section 4.2) | Owner authorises |
| B-3 | Audit triggers | NOT VERIFIED | Read-only verification (section 4.4) | Owner authorises |
| B-4 | `staff_role_check` constraint (T23) | NOT VERIFIED | Read-only verification (section 4.5) | Owner authorises |
| B-5 | Remote migration history | NOT VERIFIED | Read-only verification (section 4.6) | Owner authorises |
| B-6 | Rollback scripts 031–035 | Missing | Write and review scripts. Do not apply | Development, then owner approval |
| B-7 | Production backup evidence and owner sign-off | PENDING OWNER ACTION (D-18) | Evidence and sign-off | Owner |
| B-8 | D-13 division-scoped enforcement | Not implemented | Design and approval (section 5.1) | Management, then development |
| B-9 | Loan disbursement originator and approval check | Gap in code | Remediation specification and tests (section 5.2) | Management, then development |
| B-10 | Expense payment requester check | Gap in code | Remediation specification and tests (section 5.3) | Management, then development |

---

## 4. Technical verification plan

No check in this section has been run. Each one needs the authorisation shown. All live checks are read-only. Any check that cannot be completed safely stays NOT VERIFIED.

### 4.0 Safe method

- Do not use `supabase db dump --linked`. It hung for about eight minutes earlier and was stopped (O-04).
- The owner runs a fixed list of read-only queries in the Supabase SQL editor against production. The owner shares the outputs. No credentials are given to development.
- Each query must be a `SELECT` against system catalogues, with no writes and no `SET ROLE`.
- Results are recorded with the date, the query text, and the person who ran it.

### 4.1 RLS policies

- List RLS status per table in the `public` schema (`pg_class.relrowsecurity`, `relforcerowsecurity`).
- List every policy (`pg_policies`: name, command, roles, `qual`, `with_check`).
- Confirm that tables in the migrations (loans, clients, collateral, projects, expenses, approvals) have RLS enabled.
- Confirm that no policy grants writes to `client` or unscoped roles.
- Pass criterion: the live set matches the policies in the repository migrations. Any difference is a finding.

### 4.2 Grants and SECURITY DEFINER functions

- List table privileges for `anon`, `authenticated` and `public` (`information_schema.role_table_grants`).
- List functions with `prosecdef = true` in `public` (`pg_proc`), with owner, `proconfig` (search_path) and execute grants.
- Confirm that functions 002 `disburse_loan`, 007 and 009–011 `mark_project_expense_paid` and the 031–035 functions match the repository definition.
- Confirm that each SECURITY DEFINER function sets a fixed `search_path`.
- Pass criterion: no unexpected SECURITY DEFINER function, and no execute grant to `anon` or `public`.

### 4.3 Audit triggers and append-only protection

- List triggers on audited tables (`information_schema.triggers`).
- Confirm the audit table rejects `UPDATE` and `DELETE` (trigger or policy, as in migration 032).
- Confirm the audit trigger is `AFTER` and covers insert, update and delete.
- Pass criterion: matches the repository. Any missing trigger is a finding.

### 4.4 Staff roles (`staff_role_check`)

- Read the live check constraint definition on `staff` (`pg_constraint`).
- Compare with migration 031 line 11: `ceo, admin, manager, loan_officer, cashier, client, staff`.
- Count rows with a role outside the list (should be zero).
- Pass criterion: constraint text matches and no row violates it.

### 4.5 Migration history

- Compare `supabase_migrations.schema_migrations` (or the equivalent table) with the repository migrations.
- Expected: 027–029 on `main`, 028 recorded as applied live (DEC-007). Nine remote-only entries are noted in section 5 of the decision schedule and must be explained.
- Confirm that 030 is not applied, and that 031–035 are not applied.
- Pass criterion: every remote entry is explained, and no unexpected migration is applied.

### 4.6 Seeds

- Confirm whether seeds 024, 025 and 026 were run (NOT VERIFIED). Check by counting rows in `org_units`, `positions` and reporting-line tables, without modifying them.

---

## 5. Technical remediation plan (specification only, not implemented)

### 5.1 D-13: division-scoped permission enforcement

- Current state: `has_permission()` in `031_permission_model.sql` checks permission codes and seat grants. It has no division scope.
- Proposed design (PENDING MANAGEMENT APPROVAL, N-06):
  - Add a division scope to grants (seat or person grant with `division_id`).
  - Make `has_permission(code, division_id)` check the scope. Keep the unscoped form for company-wide permissions.
  - Apply the scope in RLS on `loans`, `clients`, `collateral`, `projects` and expenses, using the division column confirmed in section 4.1.
  - Cross-division access defaults to none. Exceptions are registered and time-limited (N-07, maximum 30 days, subject to approval).
  - Log every grant, revoke and exception in the audit table.
- Dependencies: section 4.1 (RLS verified), G-03 decision, N-06 approval.
- Tests: scoped access allowed in-division, denied cross-division, denied after expiry, and logged.

### 5.2 Loan disbursement originator and approval check

- Current state: `disburse_loan` (002 lines 294–345) allows roles `admin`, `manager`, `cashier`. The status check allows `draft`, `submitted`, `assessed`, `approved`.
- Proposed specification:
  - Disbursement requires status `approved`, and the approval must be recorded.
  - The disburser must not be the loan originator or the approving officer.
  - Each refusal is logged.
- Tests: draft loan refused; approved loan by the originator refused; approved loan by a different authorised user allowed; refusal logged.

### 5.3 Expense payment requester check

- Current state: `mark_project_expense_paid` (011 lines 255–279) allows roles `admin`, `manager`, `cashier`. It has no check that the payer is not the requester.
- Proposed specification: the payer must not be the requester of the expense. The payer must not be the approver of the same expense. Each refusal is logged.
- Tests: requester refused; approver refused; third party allowed; refusal logged.

### 5.4 Separation of duties

- Apply G-02 and G-05 to money flows (expenditure and loans).
- Define the authority matrix for Acting CEO, Business Operations Manager, divisional manager, Finance (lending and corporate), Loan Officer, Cashier and Approver. This needs management approval (Gate 3).
- Do not assume a "Finance Officer" seat (G-07).

### 5.5 Audit integrity and access control

- Audit records remain append-only (D-16, indefinite).
- Audit access is limited to the approved audit role. Export to the secure archive (N-09) is a separate approved process.

---

## 6. Implementation safeguards

### 6.1 Rollback strategy for migrations 031–035

- Current state: rollback scripts exist locally in `supabase/rollback/` and were tested only in embedded PostgreSQL. Restoring 034 or 035 would reopen findings V1–V8.
- Required before any deployment:
  - One rollback script per migration, written and reviewed before deployment.
  - Each script tested on a copy of the schema in the embedded suite, not on production.
  - A rule that a migration is not deployed without a tested rollback.
- Status: BLOCKED until scripts are written and approved (B-6).

### 6.2 Backup and recovery

- Full backup of production taken and verified before any migration (D-18).
- Restore test performed on a separate copy, with the result recorded.
- Owner signs off the backup evidence before deployment (Gate 8).
- Recovery time and recovery point objectives are to be set by management (not set in this document).

### 6.3 Automated testing

- Embedded PostgreSQL suite must pass before each migration is accepted (current baseline: 43 PASS, 0 FAIL at `48597d3`).
- New tests are added for 5.1, 5.2 and 5.3 before implementation.
- Tests cover each permission check and each refusal path.
- Tests run on every change to a migration or a function.

### 6.4 Deployment and production approval

- Deployment requires: Gates 1 to 10 passed, rollback script tested, backup verified, owner sign-off, and management authorisation (Gate 10).
- Passing the gates does not automatically authorise production deployment (exit-gate rule 5).
- No merge to `main` without a separate approval.
- Each deployment step is recorded with date, operator, and outcome.

---

## 7. Implementation dependencies

| Phase 3 stage | Depends on |
|---|---|
| S0 Prerequisites | Gates 1, 2, 7, 8 |
| S1 Live verification | S0 and owner authorisation (section 4) |
| S2 D-13 scoped permissions | S1, Gate 4, N-06 |
| S3 Loan and expense controls | S1, Gate 3, Gate 6, G-02 and G-03 |
| S4 Staff roles and seats | S1, Gate 2, G-04, G-06, G-07 |
| S5 Mobile Money and Prime Finance | Gate 2, N-02, N-03 |
| S6 Deployment | Gates 7, 8, 9, 10 |

---

## 8. Proposed Phase 3 implementation sequence

| Stage | Activity | Entry criteria | Exit criteria |
|---|---|---|---|
| S0 | Prerequisites: decisions, rollback scripts, backup evidence, test plan | Management decisions in progress | Gates 1, 2, 7, 8 satisfied |
| S1 | Live read-only verification | S0 exit; owner authorises read-only checks | Section 4 checks run and recorded; any finding logged |
| S2 | D-13 scoped permissions (design, tests, migration in the development branch) | S1 exit; Gate 4 | Tests pass; no live change |
| S3 | Loan disbursement and expense payment controls | S1 exit; Gates 3 and 6 | Tests for 5.2 and 5.3 pass |
| S4 | Staff roles, seats and reporting lines | S1 exit; Gates 2 and 3 | Seed changes reviewed; `staff_role_check` verified |
| S5 | Mobile Money and Prime Finance placement | N-02 and N-03 approved | Divisions or units recorded in `DECISIONS.md` |
| S6 | Deployment to production | Gates 1–10 satisfied; rollback tested; backup verified | Owner sign-off; management authorisation; post-deployment verification |

Each stage stops if its exit criteria are not met. The next stage does not start until management records approval.

---

## 9. Exit gates for Phase 2 and entry criteria for Phase 3

The gate table is in the decision schedule (section 8, "Phase 2 Exit Gates and Phase 3 Entry Criteria"). This document uses the same gate numbers. The two must agree.

| Gate | Phase 3 entry use |
|---|---|
| 1 | Required before S0 |
| 2 | Required before S0 and S4 |
| 3 | Required before S3 |
| 4 | Required before S2 |
| 5 | Required before S2 and S3 |
| 6 | Required before S3 |
| 7 | Required before S0 and S6 |
| 8 | Required before S0 and S6 |
| 9 | Required before S1 |
| 10 | Required before any Phase 3 stage starts |

---

## 10. Current position

**Phase 2 remains OPEN. Phase 3 implementation is NOT AUTHORISED.**

Nothing in this document starts Phase 3, applies a migration, changes production, deploys, or merges to `main`.
