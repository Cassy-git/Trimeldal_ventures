# G-03 Remediation Specification: Loan Disbursement and Expense Payment Separation

Date: 2026-12-13
Branch: `org-stage-3` (development only)
Status: **PENDING MANAGEMENT APPROVAL** (specification only; no migration or application code has been written)
Related: G-03 in [phase2-final-management-decisions.md](./phase2-final-management-decisions.md); GATE 6; test harness `supabase/tests/run-031-035-rollback-g03.js`

## 1. Purpose

This specification defines the required behaviour for the four G-03 checks that failed against the migrated schema (E1, E2, L1 and L3), and for the approver-not-disburser schema limitation.

Status: implemented locally on `org-stage-3` in migration `036_g03_remediation.sql` with rollback `supabase/rollback/036_rollback_g03_remediation.sql`. Nothing is applied to production. The implementation is not yet committed, and management has not yet ratified the schema change and legacy handling (section 7).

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

### Implementation design (migration 036)

- **Forgeable markers replaced by server-issued tokens.** The earlier writers (010, 016, 035) and the 002/011 paths trusted `set_config('app.<x>_writer')`. Any authenticated user can call `set_config`, so the markers could be forged (probes P1, P6, P7 showed a manager and a cashier activating a loan and overwriting `actual_spend`). In 036, `public.write_tokens` has RLS enabled, no policies and no grants. `issue_write_token(purpose)` (SECURITY DEFINER, executable by no client role) inserts a row and sets `app.write_token.<purpose>` for the transaction only. `write_token_valid(purpose)` (SECURITY DEFINER, executable by `authenticated` and `service_role`, not `anon`) returns true only when the setting matches a row with the same purpose and `issued_at = now()`. Clients can learn whether a token exists in their own transaction, but cannot create one.
- **Loan approval.** `loans.approved_by_user_id uuid` is written from `auth.uid()` on approval (section 4). Self-approval is refused (SA-1). Direct changes to `status = 'active'` are refused unless a `disburse_loan` token is valid (DA-1, P1, P7).
- **`created_by` is immutable after insert (CB).** Without this, any staff member could re-attribute a loan to bypass L1. The trigger refuses any change to `created_by` on update.
- **Expense `actual_spend`.** Only a valid `spend` token permits a change (P6). Under RLS, `project_expenses` has no UPDATE policy, so a direct client update of an expense to `paid` changes nothing (P3).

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

### Phase 4 financial authority corrections (migration 039)

- **FA1 Loan approval requires an approval position.** `approve_loan` checks `private.can_decide_step('manager')`. A direct `approved` update needs the `approve_loan` token. Admin status alone grants no approval authority.
- **FA2 Execution is separated from approval.** `disburse_loan` allows `manager` and `cashier` only. `mark_project_expense_paid` requires the catalogue permission `finance.expenses.pay` (checked with `has_permission()`), so Admin, loan officers and unassigned staff are refused. Management must assign the permission to a finance position or a named staff member. The approver, originator and requester remain refused.
- **FA3 Paid-expense reversal is two-step and independent.** `request_expense_reversal` is followed by `approve_expense_reversal`. The approver must differ from the reversal requester, the expense requester and the expense approver. `reverse_project_expense` refuses every caller.
- Rollback of 039 restores the 036 bodies. It is guarded by `tvl.confirm_rollback_data_loss` when reversal records or `REVERSAL_REQUEST` audit rows exist.
- Test result: `run-031-035-rollback-g03.js` 61 PASS, 0 FAIL, including refusal tests for admin approval, admin disbursement, direct approval, payment without the permission, and permission expiry and revocation. `run-010-011.js` 44 of 44 PASS (T12 covers the two-step reversal). `run-039-rollback-history.js` 6 PASS (rollback refusal without confirmation, history kept as NOT VALID, new REVERSAL_REQUEST refused, reapply). `live-rollback-test-016.sql` ALL PASS (manual, always rolled back; not run by the harness).

## 4. Schema limitation: approver-not-disburser

The rule "the approver of a loan must not disburse it" could not be enforced with the original schema:

- `loans.approved_by` is `text` (000 line 74; 002 line 118). It holds a name, not a user id, so comparing it to `auth.uid()` is unreliable.

Implemented in 036 (design pending ratification, section 7):
- `loans.approved_by_user_id uuid` is added. The guard trigger writes it from `auth.uid()` whenever status changes to `approved`. A client cannot set it: the trigger overwrites any client-supplied value on approval, and a forged approver on insert is refused by RLS (probe P5).
- `disburse_loan` refuses when `approved_by_user_id` is null or equals `auth.uid()` (AD-1, and fail-closed for null).
- The legacy `approved_by` text column is kept for display and is not used for any control.

Legacy handling (not yet approved): loans approved before 036 have no `approved_by_user_id`. Their disbursement is refused until an authorised person re-approves them. Rolling back 036 drops the column and therefore the approver record; the rollback refuses without `tvl.confirm_rollback_data_loss = on` when approver values exist (test RB36-1).

Unresolved blocker: the division mapping (D-11 / G-06) is pending, so division-scoped permissions are not implemented (`positions.division_id` is null everywhere, migration 033). This is outside G-03 and is not invented here.


## 5. Tests

Harness: `supabase/tests/run-031-035-rollback-g03.js` (embedded PostgreSQL, not Supabase). Current result: 54 PASS, 0 FAIL (includes migration 039 controls and rollback/reapply through 039). The four original failures are now PASS. The assertions were not changed to achieve this; the setup of L1/L2 changed (loans are created as submitted and approved by an authorised user, because approval now records the approver from `auth.uid()`).

| Check | Status | Notes |
|---|---|---|
| E1 | PASS | Requester payment refused |
| E2 | PASS | Approver payment refused |
| E3 | PASS (keep) | Independent cashier payment allowed |
| L1 | PASS | Originator disbursement refused |
| L2 | PASS (keep) | Independent disbursement of approved loan allowed |
| L3 | PASS | Non-approved loan disbursement refused |
| E4, E5, L1-null | PASS | Null approver or requester id refused (fail closed) |
| AP-1, AD-1, SA-1, DA-1 | PASS | Approver recorded from `auth.uid()`; approver cannot disburse; self-approval refused; direct `active` refused |
| P1, P7, P6 | PASS | Forged `app.loan_writer` / `app.spend_writer` cannot activate a loan or change `actual_spend` |
| CB | PASS | `created_by` cannot be changed after insert |
| P3 | PASS | Direct client UPDATE of an expense to `paid` changes nothing |
| RB36-1 to RB36-6 | PASS | 036 rollback refused without confirmation when approver data exists; rollback with confirmation; reapply succeeds; a legacy approval without an approver id stays fail-closed |

`run-010-011.js`: 43 PASS, 0 FAIL. The same commit `48597d3` also gives 43 PASS, 0 FAIL when run in a clean worktree. T1 now checks `app.write_token.spend` (transaction-local) instead of the retired marker.

## 6. Risks

- Narrowing L3 may stop a live workflow that relies on disbursing non-approved loans. Check the application before implementing.
- Fail-closed rules may block legacy records. Management must decide on exceptions before implementation.
- Loans approved before 036 and expenses with null user ids cannot be disbursed or paid until re-approved or corrected (section 3 and section 4). This is a deliberate fail-closed choice that needs an operational decision.
- Rolling back 036 drops `approved_by_user_id`. Approver history is lost unless backed up first. The rollback is guarded by `tvl.confirm_rollback_data_loss`.
- Rolling back migrations 034 or 035 reopens findings V1–V8 ([phase3-readiness-assessment.md](./phase3-readiness-assessment.md)). Remediation must not depend on those rollbacks.
- Tests run on embedded PostgreSQL, not Supabase's hosted version. Hosted behaviour (RLS, grants, default privileges) is not yet verified.

## 7. Approvals

| Item | Approver | Status |
|---|---|---|
| Payer separation (E1, E2) | Management (G-03) | IMPLEMENTED LOCALLY (036); PENDING MANAGEMENT RATIFICATION |
| Originator separation (L1) and created_by immutability (CB) | Management (G-03) | IMPLEMENTED LOCALLY (036); PENDING MANAGEMENT RATIFICATION |
| Status restriction (L3) | Management (G-03) | IMPLEMENTED LOCALLY (036); PENDING MANAGEMENT RATIFICATION |
| Token-based write authorisation (replaces forgeable markers) | Management (G-03) | IMPLEMENTED LOCALLY (036); PENDING MANAGEMENT RATIFICATION |
| Legacy-record exceptions (open decisions in sections 3 and 6) | Management | PENDING MANAGEMENT DECISION |
| `approved_by_user_id` schema change (section 4) | Management | IMPLEMENTED LOCALLY (036); PENDING MANAGEMENT RATIFICATION |

Phase 2 remains OPEN. Phase 3 remains NOT AUTHORISED. Nothing here is applied to production.
