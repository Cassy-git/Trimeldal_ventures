# Phase 2 Independent Technical Review: Migrations 031, 032, 033

Branch reviewed: `org-stage-3` (commit `7e0f27b`)
Scope: permission model, audit accountability, budget protection, migration safety, regression, security.
Method: embedded Postgres harness with the repo migration sequence (029 applied; 030 excluded because it sits in `superseded/`). Probes ran under simulated `authenticated`, `service_role` and superuser roles. The repo was not changed by the review. Live Supabase was not touched.

Limitation: the embedded Postgres harness does not reproduce hosted Supabase Auth, the live `staff_role_check` contents, or the live policy and grant state. Those are listed as open items.

Management decisions and the D-11/D-13/D-16 recommendations are consolidated in [phase2-management-decision-document.md](./phase2-management-decision-document.md). Nothing there is approved unless `DECISIONS.md` records it.

## 1. Recommendation

**Phase 2 should not proceed to live.** It can continue on `org-stage-3` as a local build. Four security gaps must be fixed or formally accepted before the migrations go anywhere near production. The main one is that budget changes can still bypass the D-01 permission check through INSERT, DELETE and the template RPC.

## 2. Verified working

| Area | Probe | Result |
|---|---|---|
| Scope | Loan officer seat grants `loans.read` but not `loans.disburse` | PASS |
| Multiple positions | Holder with two seats gets the union of permissions | PASS |
| Acting | Active acting seat grants permission | PASS |
| Acting | Expired acting seat grants nothing | PASS |
| Expiry | Expired substantive seat, future-dated seat, inactive position, expired staff grant all grant nothing | PASS |
| Uniqueness | Second open substantive appointment on the same seat is refused (`position_one_current_substantive`) | PASS |
| RLS | Loan officer self-grant on `staff_permissions` refused | PASS |
| RLS | Loan officer seat grant on `position_permissions` refused | PASS |
| RLS | Manager write to `position_assignments` refused | PASS |
| RLS | Loan officer self-update of `staff.role` silently filtered (role unchanged) | PASS |
| Role constraint | Role `requester` rejected by `staff_role_check` | PASS (see section 5) |
| Audit | Authenticated INSERT, UPDATE, DELETE, TRUNCATE on `audit_log` refused | PASS |
| Audit | Superuser UPDATE, DELETE, TRUNCATE on `audit_log` blocked by append-only trigger | PASS |
| Audit | Budget UPDATE writes an audit row with `actor_staff_id` and `actor_position_id` set to the acting manager and seat | PASS |
| Budget | Loan officer budget UPDATE refused by trigger | PASS |
| Budget | Manager with no seat budget UPDATE refused | PASS (corrected in this rerun) |
| Budget | Manager with seat grant budget UPDATE succeeds | PASS |
| Budget | Cashier with `projects.edit_budget` grant: UPDATE matches 0 rows (RLS filters; no error) | PASS as protection, but the grant is inert (see V6) |
| Budget | `create_project_from_template` refuses cashier and loan officer | PASS |
| Migration | Migration 030 is not in the active folder | PASS |

## 3. Security vulnerabilities

Severity: High (H), Medium (M), Low (L).

**V1 (H). Budget bypass on INSERT.** A loan officer inserted a project with `budget = 9999` and it was stored. The 031 trigger is `BEFORE UPDATE` only. `projects_write_leadership` is `for all` (`003_company_enterprise.sql:346–350`), so loan officers and managers can insert with any budget. The client also inserts budgets directly (`js/enterprise.js` ~430).
*Fix:* add a `BEFORE INSERT` branch to `enforce_project_budget_permission` that checks `projects.edit_budget` when `NEW.budget` is set. Consider a separate insert policy.

**V2 (H). Budget bypass on DELETE.** A loan officer deleted a project. This is not a budget change, but it bypasses the write restriction on project records. Any `projects.edit_budget`-less role with write access can remove a project and its audit trail context.
*Fix:* split `projects_write_leadership` into per-command policies and restrict DELETE to admin, or to a named permission.

**V3 (H). Budget bypass through `create_project_from_template`** (`007_project_management.sql:384–392`). A manager with no seat, or no grant, created a project with an arbitrary budget. The function checks only the role, not `projects.edit_budget`. This is the same class of bypass as D-01/D-05.
*Fix:* require `has_permission(auth.uid(), 'projects.edit_budget')` when a budget is supplied, or always set budget to the template default for non-holders. Same check needed in `create_project_from_request` (006:176) (not yet probed).

**V4 (H). Service-role exemption.** The trigger returns early when `auth.uid() is null`. The service-role probe with no JWT subject changed the budget. Supabase service-role JWTs have no `sub`, so any server-side service-role call bypasses D-01. No `service_role` key is present in `js/` or `index.html`, but the exemption is still a policy gap.
*Fix:* exempt only when `current_setting('request.jwt.claim.role', true) = 'service_role'` is explicitly intended, and document it. Otherwise remove the exemption and require a named system path.

**V5 (M). Admin exemption conflicts with D-06 (no bypass).** The trigger lets any active admin change budgets without a seat. The probe `admin_update_no_seat` succeeded.
*Decision needed:* confirm whether admin bypass is intended (see section 7). If not, remove it.

**V6 (M). Acting and grant-based budget rights are inert for some roles.** `projects` RLS is role-based (`projects_write_leadership`). A cashier with a `projects.edit_budget` grant updated 0 rows. Acting appointments and grants therefore cannot reach roles that the projects write policy excludes.
*Fix:* either make project write RLS permission-based, or document that grants only extend roles that already have write access. The behaviour is safe but misleading.

**V7 (M). `granted_by` is not bound to the caller.** An admin inserted a grant with `granted_by` set to another staff member.
*Fix:* default `granted_by` from `auth.uid()` via a trigger and reject mismatches, or drop the column from client control.

**V8 (M). Permission map is readable by all authenticated users.** Any authenticated user read 9 rows from `position_permissions` and `staff_permissions`. This exposes the full authority model to every employee.
*Fix:* restrict SELECT on the grant tables to admin plus the staff member's own rows, or accept and document.

## 4. Failed tests

No probe failed against its expected result. The following probes confirm a gap, not a test failure: V1, V2, V3, V4, V5, V7 and V8 above. The seatless manager budget probe passed on this rerun. An earlier run had shown it allowed; that was a harness seeding error that has since been corrected.

## 5. Missing functionality and mismatches

- **T23 role mismatch.** The T23 setup used role `staff`, which `staff_role_check` rejects. The repo constraint (031, `staff_role_check`) accepts `staff`, not `requester`. The user note said to use `requester`, which is also rejected. The role value to use needs confirming against the live constraint (see section 7).
- **Staff read of projects.** The `staff` role reads 0 project rows (`projects_read_staff`, `003:346`, allows only admin, manager, loan_officer, cashier). Whether this is intended under D-03 is unconfirmed.
- **Regression tests not run here.** Loan operations, project creation through the UI, staff management, existing approvals and dashboards were covered only by the embedded suite (T1–T36), not by browser testing. Browser testing is needed before live.
- **Rollback.** Migrations 031–035 have no down scripts. Rollback would mean dropping the new tables, triggers and columns by hand. Rollback scripts should be written before live (see closure report, section C).

## 6. Migration safety

- 030 is in `supabase/migrations/superseded/` and is not picked up by the runner (non-recursive). It cannot be applied by the normal sequence. Confirm the live `schema_migrations` history does not contain a 030 entry (S7).
- 031 contains the staff role constraint. If the live constraint differs from the repo, 031 will fail on apply or silently change allowed roles. Check the live constraint before applying.
- 032 revokes EXECUTE on `log_audit_event` from app roles. Any client code calling it directly will break. Search `js/` before applying.
- 032 append-only triggers fire for superuser too. Any future data repair on `audit_log` must go through a documented procedure.
- 033 only adds a nullable column, so it is low risk.

## 7. Production risks and management decisions

Decision status (recorded in `DECISIONS.md`; see [phase2-management-closure-report.md](./phase2-management-closure-report.md)):

1. **D-02:** APPROVED. Acting cap K25,000 and alternate CEO threshold K50,000.
2. **D-05:** APPROVED. CEO authority granted per permission through the CEO position.
3. **D-06:** APPROVED. No admin business-RLS bypass. Break-glass access requires a reason and an audit record. Finding V5 (admin bypass on budget changes) is addressed in migration 035 per section 13. Live state NOT VERIFIED.
4. **D-14:** APPROVED. K50,000 alternative approval rule.
5. Loan officers cannot delete projects (V2). Recorded in `DECISIONS.md`. Live policy NOT VERIFIED.
6. The `staff` platform role does not read projects. Recorded in `DECISIONS.md`. Live policy NOT VERIFIED.
7. T23 role value: still OPEN. Must be checked against the live `staff_role_check` before any live change. NOT VERIFIED.
8. D-01, D-03, D-04, D-07 to D-10, D-15, D-16: APPROVED per Part 4 recommendations. D-13: APPROVED as a default restriction. Division-scoped enforcement is NOT implemented, and the enforcement choice (register B.4) is PENDING MANAGEMENT. D-11 draft mapping PENDING MANAGEMENT verification.

Other production risks:

- Live policies and grants have not been compared with the repo. Drift would change the outcome.
- Hosted Supabase Auth behaviour (JWT claims, `auth.uid()`) is not verified by the embedded suite.
- Migration history on live (S7) not yet checked, by instruction.

## 8. Recommended corrections (status)

1. V1 and V2 remediated in 034 (INSERT budget guard; project write policy split so DELETE is admin-only). Tested locally. Live NOT VERIFIED.
2. V3 remediated in 034 (template and request RPCs check `projects.edit_budget` when budget is set). Tested locally. Live NOT VERIFIED.
3. V4 remediated in 034 (narrowed the `auth.uid() is null` exemption). Tested locally. Live NOT VERIFIED.
4. V5 remediated in 035 (T43). D-06 approved (no admin bypass). Live verification NOT VERIFIED.
5. V7 remediated in 035 (T44).
6. V6 and V8 remediated in 035 (T45, T46).
7. Still open: the dedicated test for the request-based project creation RPC, and a consolidated retest of the RLS and permission-model integration. Owner and technical actions in the closure report.
8. Write rollback scripts for 031–035 (none exist; see [rollback gap analysis](./phase2-management-closure-report.md)).
9. Confirm the live constraint, live policies and migration history (S7) before applying anything.


## 9. Next steps

- Management decides items in section 7.
- Fixes are made on `org-stage-3` only, with tests first.
- No merge to `main`, no deployment, and no migrations applied to live until management reviews this report.

## 10. Remediation status (migration 034)

Implemented on `org-stage-3` in `034_project_write_guards.sql`, with tests T37–T41 in `run-010-011.js` (recorded in `TESTING.md`). Each new test failed before the migration and passes after it. The full embedded suite passes.

| Finding | Status | Change |
|---|---|---|
| V1 INSERT budget | Fixed (T37, T38) | Budget guard runs BEFORE INSERT as well as UPDATE. Zero-budget inserts are allowed. |
| V2 DELETE projects | Fixed (T39) | `projects_write_leadership` (FOR ALL) replaced by insert and update policies. Delete is admin-only. |
| V3 RPC budget bypass | Fixed (T40) | The RPCs insert with a budget, so the INSERT guard now applies. Covered for `create_project_from_template`. `create_project_from_request` uses the same path but has no dedicated probe yet. |
| V4 service_role exemption | Fixed (T41) | Exemption now only for a direct database-owner session with no API role in the JWT claims. service_role is refused. |

Behaviour changes to review:
- Managers creating a project from an approved request, or from a template with a budget, now need `projects.edit_budget`. Confirm this against D-05.
- Only admins can delete projects. Confirm this against the open question on loan officer deletes (section 7).
- Active admins no longer keep budget rights (V5 remediated, D-06 approved). Live state NOT VERIFIED.

## 11. Remediation status (migration 035)

Implemented on `org-stage-3` in `035_permission_grant_hardening.sql`, with tests T42–T46 in `run-010-011.js` (recorded in `TESTING.md`). T43–T46 fail without 035 and pass with it. T42 already passes after 034; it is kept as a regression guard for the request-based RPC.

| Finding | Status | Change |
|---|---|---|
| V5 admin budget bypass | Fixed on the branch. D-06 APPROVED (no admin bypass) (T43) | Admin exemption removed from the budget guard. Owner sessions with no API role are still exempt. |
| V6 inert budget grants | Fixed (T45) | Budget-grant holders outside the leadership roles can update the budget only. `mark_project_expense_paid` remains the controlled spend path. |
| V7 `granted_by` not bound (T44) | Fixed | Trigger requires `granted_by` = caller's staff id on insert and blocks changes on update. The service_role path is unbound and documented as a server-side path. |
| V8 readable permission map (T46) | Fixed | Position grants are visible to admins and seat holders. Staff grants are visible to admins and the grant's own staff member. |

Regression found and fixed during this change: the new scope trigger first blocked the cashier spend path (T1, T2, T4, T12). It now honours `app.spend_writer`, which is set by `mark_project_expense_paid`.

Residual risk: other RPCs that update `projects` (migrations 007, 009, 011) run as SECURITY DEFINER. A budget-grant holder could reach them if they are callable by that role. Review each one before go-live.

Still open: the live checks in sections 5 and 6, and the consolidated security retest report. D-06 sign-off is received.

## 12. Consolidated status (as of migration 035)

Section 7 and section 8 describe the findings as raised in the original review. This table gives their current status. Sections 10 and 11 hold the evidence.

| Finding | Severity | Status | Evidence | Remaining action |
|---|---|---|---|---|
| V1 INSERT budget bypass | High | Fixed on branch | T37, T38 (034) | Management review |
| V2 DELETE on projects | High | Fixed on branch | T39 (034) | None. Management decided loan officers cannot delete projects (`DECISIONS.md`, 2026-12-13) |
| V3 RPC budget bypass | High | Fixed on branch | T40 (034), T42 (035) | None for `create_project_from_template`. `create_project_from_request` is covered by T42. |
| V4 service_role budget exemption | High | Fixed on branch | T41 (034) | None |
| V5 admin budget bypass | Medium | Fixed on branch. D-06 approved (no admin bypass) | T43 (035) | Build the break-glass seat in M7 |
| V6 inert budget grants | Medium | Fixed on branch | T45 (035) | None |
| V7 `granted_by` not bound | Medium | Fixed on branch | T44 (035) | Server-side service_role path is unbound by design; document it in the runbook |
| V8 permission map readable by all | Medium | Fixed on branch | T46 (035) | None |

Outstanding, not part of V1–V8:

- Residual SECURITY DEFINER routines that update `projects` (migrations 007, 009, 011). Each needs a role gate review before go-live.
- Live policies, grants and migration history (S7) have not been checked against the repo.
- Hosted Supabase Auth (JWT claims, `auth.uid()`) is not verified by the embedded suite.
- No rollback scripts for 031–035.
- No browser regression tests for loan, project, staff and approval flows.
- T23 role value (`staff` or `requester`) is to be checked against the live `staff_role_check`.
- Open decisions: D-02, D-05, D-06, D-14, the project deletion question and the `staff` project read question (section 7).

## 13. Closure verification (2026-12-13)

Read-only, static review. No live change.

- **Residual SECURITY DEFINER routines (007, 009, 011).** Routines that update `projects`: `create_project_from_template`, `request_project_closure`, `decide_project_closure`, `mark_project_expense_paid`, and `sync_project_progress` (trigger). None lets a loan officer change `projects.budget`. All gate by legacy `public.current_staff_role()`, not `has_permission()`. Residual risk: medium. Move to seat-based gates in M7, with tests. Full table in [phase2-management-closure-report.md](./phase2-management-closure-report.md) section 4a.
- **T23 role value.** Repo: 020 allows `ceo, admin, manager, loan_officer, cashier, client`; 031 adds `staff`. No migration uses `requester`. Live constraint NOT VERIFIED.
- **Live migration history.** Read-only `supabase migration list` shows no remote match for local 000–035. Nine remote-only entries (2026-12-04 to 2026-12-12). Unexplained. Migration 028 is documented as applied but has no remote match. NOT VERIFIED.
- **Live RLS, grants, SECURITY DEFINER list, audit triggers.** NOT VERIFIED. The earlier full dump hung. Owner read-only queries are listed in the closure report, section 8B.
- **Rollback scripts 031–035.** Still do not exist.
