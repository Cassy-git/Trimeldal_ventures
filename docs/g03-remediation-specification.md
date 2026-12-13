# G-03 Remediation Specification: Loan Disbursement and Expense Payment Separation

Date: 2026-12-13
Branch: `org-stage-3` (development only)
Status: **PENDING MANAGEMENT APPROVAL** (specification only; no migration or application code has been written)
Related: G-03 in [phase2-final-management-decisions.md](./phase2-final-management-decisions.md); GATE 6; test harness `supabase/tests/run-031-035-rollback-g03.js`

## 1. Purpose

This specification defines the required behaviour for the four G-03 checks that currently fail against the migrated schema: E1, E2, L1 and L3. It also records a schema limitation that prevents one G-03 rule from being tested. Nothing here is implemented. A future migration (proposed number 036, not created) would need separate approval.

The four failing checks are the expected evidence of the open gaps. They must not be weakened, skipped or edited to pass.

## 2. Current behaviour (evidence)

| Check | Rule | Observed result | Code evidence |
|---|---|---|---|
| E1 | A requester must not pay their own approved expense | Allowed | `mark_project_expense_paid` ([011_audit_coverage.sql](../supabase/migrations/011_audit_coverage.sql) from line 255) checks only the role (`admin`, `manager`, `cashier`) and that status is `approved`. It never reads `requested_by_user_id` |
| E2 | An approver must not pay the expense they approved | Allowed | Same function. It never reads `decided_by_user_id` |
| L1 | The loan originator must not disburse their own approved loan | Allowed | `disburse_loan` ([002_full_lending_system.sql](../supabase/migrations/002_full_lending_system.sql) lines 294–346) checks only the role and status. It never reads `loans.created_by` |
| L3 | Only approved loans may be disbursed | Allowed | Same function allows statuses `approved, submitted, assessed, draft` (lines 323–324) |

Both functions are defined only in the listed migrations. No later migration (031–035) redefines them.

Relevant columns that already exist:
- `project_expenses.requested_by_user_id uuid` (007 line 101).
- `project_expenses.decided_by_user_id uuid` (007 line 103; set by the approval RPC in 011 line 240).
- `loans.created_by uuid default auth.uid()` (002 line 74).

## 3. Required controls

### E1 and E2: payer separation (expense payment)

Required rule: the user who records payment must not be the requester or the approver of that expense.

Proposed behaviour (for approval):
1. Refuse payment when `auth.uid() = project_expenses.requested_by_user_id`.
2. Refuse payment when `auth.uid() = project_expenses.decided_by_user_id`.
3. Fail closed when `decided_by_user_id` is null on an approved expense. The payment is refused and the user is told that the approval record is incomplete.
4. Keep the existing role and status checks unchanged.
5. Write the refusal reason through the existing audit path. Do not add a new audit mechanism.

Open decision for management: whether approved expenses that predate the `decided_by_user_id` column (migration 007) should be paid through a documented exception, or re-approved. This is not decided.

### L1: originator separation (loan disbursement)

Required rule: the user who created the loan must not disburse it.

Proposed behaviour (for approval):
1. Refuse disbursement when `auth.uid() = loans.created_by`.
2. Fail closed when `loans.created_by` is null. The disbursement is refused until the record is corrected by an authorised person.
3. Keep the existing role check.

Open decision for management: whether loans with a null `created_by` (legacy rows) should be refused or handled through a documented exception.

### L3: status restriction (loan disbursement)

Required rule: only loans with approved status may be disbursed.

Proposed behaviour (for approval):
1. Allow only `status = 'approved'`.
2. Refuse `submitted`, `assessed` and `draft`.

Open decision for management: confirm that no current workflow relies on disbursing `submitted`, `assessed` or `draft` loans. This has not been checked against the application screens. Until it is, narrowing the list is a behaviour change.

## 4. Schema limitation: approver-not-disburser (not testable)

The rule "the approver of a loan must not disburse it" cannot be enforced or tested with the current schema:

- `loans.approved_by` is `text` (000 line 74; 002 line 118). It holds a name, not a user id.
- Comparing a name to `auth.uid()` is unreliable (names can be duplicated, changed or typed differently).
- Enforcing the rule needs a new column (for example `approved_by_user_id uuid`), written by the loan approval path, and a disbursement check against it.

Status: **unresolved**. Adding the column requires a schema change that management has not approved. The G-03 harness prints a NOTE and does not test this rule. No test has been written or weakened to cover it.

## 5. Tests that must pass before remediation is accepted

These are the existing G-03 checks in `supabase/tests/run-031-035-rollback-g03.js`. They must not be changed to make a failing check pass.

| Check | Must become | Notes |
|---|---|---|
| E1 | PASS | Requester payment refused |
| E2 | PASS | Approver payment refused |
| E3 | PASS (keep) | Independent cashier payment allowed |
| L1 | PASS | Originator disbursement refused |
| L2 | PASS (keep) | Independent disbursement of approved loan allowed |
| L3 | PASS | Non-approved loan disbursement refused |

Additional tests to add in the same change (after approval):
- E2 variant with `decided_by_user_id` null: refused (fail closed).
- L1 variant with `created_by` null: refused (fail closed).

## 6. Risks

- Narrowing L3 may stop a live workflow that relies on disbursing non-approved loans. Check the application before implementing.
- Fail-closed rules may block legacy records. Management must decide on exceptions before implementation.
- Until the approver-not-disburser column is approved, loan segregation of duties is incomplete (see section 4).
- Rolling back migrations 034 or 035 reopens findings V1–V8 ([phase3-readiness-assessment.md](./phase3-readiness-assessment.md)). Remediation must not depend on those rollbacks.

## 7. Approvals

| Item | Approver | Status |
|---|---|---|
| Payer separation (E1, E2) | Management (G-03) | PENDING MANAGEMENT APPROVAL |
| Originator separation (L1) | Management (G-03) | PENDING MANAGEMENT APPROVAL |
| Status restriction (L3) | Management (G-03) | PENDING MANAGEMENT APPROVAL |
| Legacy-record exceptions (open decisions in sections 3 and 6) | Management | PENDING MANAGEMENT APPROVAL |
| `approved_by_user_id` schema change (section 4) | Management | PENDING MANAGEMENT APPROVAL |

Phase 2 remains OPEN. Phase 3 remains NOT AUTHORISED. No remediation may start before the approvals above are recorded.
