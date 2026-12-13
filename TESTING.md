# Smoke Test Checklist

Run this checklist after any change to `index.html`, `js/*.js` or `supabase/migrations/*.sql`.
Use a staff account with the `admin` role, and a `manager` account for the approval steps.

Record each run with the date, tester, and result (pass / fail / bug link).

## A. Database checks (SQL Editor, read-only)

Run after applying a migration. Each check should match the expected value.

| Check | Query | Expected |
|---|---|---|
| Migrations 006 and 007 RPCs exist | `select count(*) from pg_proc where proname in ('decide_management_request','create_project_from_request','create_project_from_template','request_project_closure','decide_project_expense');` | 5 |
| Active template | `select id, is_active from project_templates;` | `company-registration`, `true` |
| TRI-PROJ-001 tasks | `select count(*) from project_tasks where project_id = 'TRI-PROJ-001';` | 12 |
| TRI-PROJ-001 stages | `select count(*) from project_stages where project_id = 'TRI-PROJ-001';` | 6 |

## B. Happy path (signed in)

Each step should succeed and leave an audit entry.

1. **Request**: Open `#/requests`, submit a request under 5,000 ZMW. It gets a `REQ-YYYY-NNN` reference.
2. **Approve**: Sign in as the manager and approve it. Check that the status changes.
3. **Create project**: From the approved request, create a project. Check that it gets a `TRI-PROJ-NNN` reference.
4. **Template project**: Open `#/projects`, click **+ New from Template**, and choose Company Registration. Check that 6 stages and 12 tasks are created.
5. **Upload document**: On the project page, upload a PDF and a PNG to a document folder. Check that both appear and open.
6. **Expense**: Record an expense against the project budget. Check that it is pending.
7. **Approve expense**: Approve it as a different user. Check that the submitter cannot approve their own expense.
8. **Pay**: Mark the approved expense as paid with a receipt path.
9. **Closure**: Submit a closure request with the checklist. Check that the project does not close automatically.
10. **Verify**: As management, verify the closure. Check that the project status becomes completed.

## C. Negative checks

- Upload a file with an unsupported type. It should be rejected or not offered.
- Try to record spending through the legacy "Save Progress" field. Record the result here until the field is removed (Phase 1.1).
- Exceed a project budget. The overrun should be blocked unless an admin overrides it.
- Sign in as a `cashier` or `client` and confirm project management actions are hidden or refused.

## D. Recording results

| Date | Tester | Section | Result | Bug |
|---|---|---|---|---|
| 2026-12-11 | Castrol (submit), Fridah (approve, pay) | B.1-B.2 | Pass (request REQ-2026-002 linked) | |
| 2026-12-11 | Fridah | B.7 | Pass: self-approval blocked; approval by a different user worked | |
| 2026-12-11 | Fridah | B.8 | Partial: EXP-2026-005 paid as PAY-2026-003. No receipt path was recorded because "Mark paid" shows no receipt field. | Gap: receipt path not captured. Fixed in code (optional receipt upload on Mark paid, View receipt link); re-test B.8 with a receipt. |
| 2026-12-11 | Fridah | B.8 re-test | Pending: skipped after the production reset, which removed all projects and expenses. Re-test once a project has an approved expense. | Open |
| 2026-12-11 | Eng | 0.2 TRI-PROJ-001 task count | Not verifiable: the project was removed by the production reset. Verify by building a fresh project from the template. | Open |
| 2026-12-11 | Pass (guard) | B.9 closure: Castrol clicked Submit for closure on TRI-PROJ-003. The app blocked it: "8 required document(s) are still missing." No closure request was created (Required documents 1 of 9). | Partly done |
| 2026-12-11 | Pass | B.5 upload | Documents uploaded to the project folder and opened (user-reported). | |
| 2026-12-11 | Pass | B.9 closure | Closure request for TRI-PROJ-003 submitted after the required documents were uploaded. | |
| 2026-12-11 | Pass | B.10 verify | Closure verified by management; project status is completed (user-reported). | |
| 2026-12-11 | Pass (partial) | Bell approve: REQ-2026-003 approved from the bell as Fridah (user-reported). Reject from bell, read marking and Overdue still open. Badge reappeared on reload, so read state may not persist. | Re-check the badge after reload. | Partly done |
| 2026-12-11 | Skipped | Bell reject: REQ-2026-004 "TEST - smoke test - bell reject" (300 ZMW) was submitted by Castrol and left at status submitted. Skipped at the user's request. Fridah's tab was signed out by a reload. | Leave REQ-2026-004 as a TEST record, or cancel it if it's not needed. |
| 2026-12-11 | Unknown | Unexplained records | 150 ZMW expense (EXP-2026-001) was marked paid with no visible approval. Also EXP-2026-003 "transportation" 2,000 and EXP-2026-004 "logding" 5,000 on TRI-PROJ-003, origin unknown. | Control failure: investigate. These rows were deleted in the production reset below, with no backup, so the evidence is lost. |
| 2026-12-11 | Admin | Production data reset | Transactional tables truncated in one transaction (17 tables present; people_processes and notification_reads not in the live DB). Wallet and budget balances set to zero, rows kept. Post-reset counts: expenses, projects, closure requests, management requests, cashbook, shareholder transactions, shareholders and company transactions all 0. No backup taken (user decision). Storage files cleared separately. | Done |

## E. Migration 010 and 011 tests (local Postgres)

Applied from empty (`000_baseline.sql`, then `001`-`011`) on an embedded PostgreSQL with a small shim for `auth`, `storage` and the Supabase roles. Runner: `supabase/tests/run-010-011.js`. Last run 2026-12-12: all pass.

| ID | Migration | Test | Status | Result / notes |
|---|---|---|---|---|
| T1 | 010 | Spend-write token is single-use and transaction-bound; not readable after commit (replaces the retired `app.spend_writer` flag, see 036) | PASS | `run-010-011.js`: token empty after commit |
| T2 | 010 | Flag survives `SECURITY DEFINER` call to `mark_project_expense_paid` | PASS | actual_spend became 100 after paying a 100 expense |
| T3 | 010 | Direct UPDATE of `projects.actual_spend` rejected for `authenticated` and `service_role` | PASS | Also rejected for postgres |
| T4 | 011 | APPROVE/REJECT/PAY/VERIFY write audit rows with `reason` | PASS | Rows written for each action, with the reason |
| T5 | 011 | `admin_override_expense`: admin only, reason â‰¥10 chars, | PASS | Non-admin, short reason, within-budget and anon were refused; the admin override wrote one OVERRIDE row |
| T6 | 011 | Over-budget `decide_project_expense` refused for all roles | PASS | Refused for admin and manager; the expense stayed pending |
| T7 | 013 | anon cannot read the three reporting views or truncate `audit_log`; authenticated still reads the views | PASS | Verified locally; 013 applied to live 2026-12-12 |
| T8 | 013 | Regression guard: anon holds no privilege on any public table, view or sequence; every view has `security_invoker` | PASS | Verified locally; fails the run if a later migration re-opens anon access |
| T9 | 014 | Deactivated staff fail `private.is_staff()` and `private.is_admin()`; active staff still pass | PASS | Verified locally; 014 applied to live 2026-12-12 |
| T10 | 015 | anon cannot execute any non-trigger function in public | PASS | Verified locally; 015 not applied to live |
| T11 | 016 | Return for rework needs a comment; only the requester resubmits; approver role recomputed; RETURN and RESUBMIT audited | PASS | Verified locally; 016 applied to live 2026-12-12 |
| T12 | 016 | Paid expenses cannot be edited or deleted; only an admin reverses with a reason (10+ chars); spend recalculated; REVERSE audited | PASS | Verified locally; 016 applied to live 2026-12-12 |
| T13 | 017 | New request form: non-'other' requests need amount > 0 and a justification (20+ chars); category/priority/attachments constrained | PASS | Verified locally |
| T14 | 018 | Staff get permanent `staff_id` and sequential `TRI-EMP-NNN` numbers; both are immutable | PASS | Verified locally; 018 applied to live 2026-12-12 |
| T15 | 019 | Supervisory org cycles blocked; one open substantive holder per seat; acting needs end date, max 90 days, not self-authorised | PASS | Verified locally; 019 applied to live 2026-12-12 |
| T16 | 019 | Staff read the org chart; requesters cannot write it; anon cannot read it | PASS | Verified locally; 019 applied to live 2026-12-12 |
| T17 | 020 | Acting windows on one seat cannot overlap; a window starting after the previous one ends is allowed | PASS | Verified locally; 020 applied to live 2026-12-12 |
| T18 | 020 | `ceo` role accepted; `v_org_chart` shows a vacant seat with `is_vacant = true`; anon cannot read it | PASS | Verified locally; 020 applied to live 2026-12-12 |
| T19 | 021 | Signed-in users can only SELECT `v_org_chart` (no write grants) | PASS | Verified locally; 021 applied to live 2026-12-12 |
| T20 | 022 | `request_approval_rules` has `acting_cap` (25000) and `alternate_ceo_authority` (50000) rules; unknown `rule_type` refused; `APPOINT` audit action allowed | PASS | Verified locally; applied to live 2026-12-12 |
| T21 | 023 | Tier bands (5,000 / 5,001 / 25,000 / 25,001); two-step approval; one person holding both steps is skipped; same person cannot approve both steps; acting approver refused above 25,000; alternate CEO authority approves up to 50,000 as OVERRIDE and refuses above | PASS | Verified locally; applied to live 2026-12-12 |
| T22 | 027 | Manager refused a write to `position_assignments`; CEO allowed | PASS | Verified locally; 027 applied to live 2026-12-13 |
| T23 | 028 | Approver-position holder (loan_officer role) approves a manager step; a manager with no position is refused once the seat is filled | PASS | Verified locally; 028 applied to live 2026-12-13 |
| T24 | 029 | CEO can read and submit management requests (fixes Castrol's REQ-2026-010 not showing for Fridah) | PASS | Verified locally; 029 applied to live 2026-12-13 |
| T25–T27 | 030 (retired) | Former CEO role-parity tests. Migration 030 is superseded (`supabase/migrations/superseded/`, DEC-008). CEO project access now comes from a seat grant (see T32–T36) | Retired | Not applied to live; never applied |
| T28 | Phase 9 | Ten demo staff (TRI-EMP-901..910) each have a distinct auth identity | PASS | Embedded DB only; no hosted demo Auth users yet |
| T29 | Phase 9 | Acting approver seat holder approves a manager-tier request; self-approval refused | PASS | Embedded DB only |
| T30 | 031 | Cashier refused `decide_project_expense`; loan officer refused a budget change (`projects.edit_budget` required, D-01); budget unchanged | PASS | Embedded DB only. Was FAIL before 031 (open defect D-01) |
| T31 | Phase 9 | Audit row for approval records actor, role `manager`, old and new data | PASS | Embedded DB only |
| T32 | 031 | `has_permission('projects.edit_budget')`: true for seat holder with seat grant, false without; true for active acting seat, false for expired; true for active dated grant, false for expired | PASS | Embedded DB only |
| T33 | 031 | Seat holder can change budget; holder of an expired grant cannot (budget ends at 1200) | PASS | Embedded DB only |
| T34 | 032 | Budget audit row records `actor_staff_id`, `actor_position_id` (the seat), `actor_role` | PASS | Embedded DB only |
| T35 | 032 | `audit_log` UPDATE and DELETE are refused with "append-only", even for the superuser | PASS | Embedded DB only |
| T36 | 032 | `log_audit_event()` not executable by anon, authenticated or PUBLIC | PASS | Embedded DB only |
| T37 | 034 | Loan officer INSERT of a project with a budget is refused (review V1); nothing stored | PASS | Embedded DB only. Was FAIL before 034 |
| T38 | 034 | Loan officer INSERT of a project with zero budget is allowed (template default) | PASS | Embedded DB only |
| T39 | 034 | Loan officer DELETE of a project affects 0 rows; project remains (review V2, delete is admin-only) | PASS | Embedded DB only. Was FAIL before 034 |
| T40 | 034 | `create_project_from_template` refused for a manager without `projects.edit_budget` with a budget (review V3); allowed with the grant | PASS | Embedded DB only. Was FAIL before 034 |
| T41 | 034 | `service_role` budget UPDATE refused; budget unchanged (review V4) | PASS | Embedded DB only. Was FAIL before 034 |
| T42 | 035 | Request-based project creation needs `projects.edit_budget`; manager with grant succeeds (review V6) | PASS | Embedded DB only. Passes after 034 as well |
| T43 | 035 | Admin with no seat cannot change a project budget (review V5, D-06) | PASS | Embedded DB only. FAIL before 035 |
| T44 | 035 | `granted_by` must equal the caller; cashier cannot grant (review V7) | PASS | Embedded DB only. FAIL before 035 |
| T45 | 035 | Budget-only grant: budget change allowed, other field changes refused (review V6) | PASS | Embedded DB only. FAIL before 035 |
| T46 | 035 | Seat and staff grants visible only to admins and the holder (review V8) | PASS | Embedded DB only. FAIL before 035 |
| P1, P7, P6, CB, P3 | 036 | G-03 remediation: forged `set_config` markers cannot authorise spend, loan approval guard, disbursement and expense payment controls (L1, L3, E1, E2), `approved_by_user_id` set from `auth.uid()` | PASS | `run-031-035-rollback-g03.js` (Phase A). Remediation of the G-03 spec |
| RB36-0 to RB36-6 | 036 | Rollback refused without confirmation when approvals exist; applied with confirmation; reapply succeeds | PASS | `run-031-035-rollback-g03.js` (Phase C) |
| RB-031 to RB-037, RT-1, RT-2 | 031-037 | Rollback chain 037 to 033, 032 refusal without confirmation, 031 refused while a `staff` role exists, round-trip reapply | PASS | `run-031-035-rollback-g03.js` (Phase B). Total harness: 46 PASS, 0 FAIL |
| D1 to D13 | 037 | Delegations: delegator must hold the permission and `approvals.delegate`; no self-delegation; explicit end date; RLS on insert and revoke; expired delegation confers nothing; revocation final; terms immutable; no delete; audited | PASS | `run-037-delegations.js`. Embedded DB only. Not wired into `has_permission()` (management decision pending) |
| RB1 to RB3 | 037 | Rollback refused without confirmation when delegation rows exist; applied with confirmation; reapply succeeds | PASS | `run-037-delegations.js` |

### Phase 9 Demo Testing Report (embedded database, not browser)

| Area | Result | Notes |
|---|---|---|
| Demo staff and auth identities (9.2, 9.3) | Pass (T28) | Demo IDs use `TRI-EMP-901..910` because `staff_employee_no_format_check` only allows `TRI-EMP-###`. Reserve 900+ for demo. Hosted demo Auth users not created. |
| Approval routing with seat holder and self-approval (9.6 items 3, 8) | Pass (T29) | Covered by T21/T23/T29. Not yet covered: K50,000 band with a demo employee, rejection history, resubmission by demo users. |
| Cross-department isolation (9.7) | **Fail (D-01)** | Loan officers can write projects and budgets. Cashier cannot decide expenses (pass). Technology, Finance, Agro and Estate officers are not roles; the demo maps them to `loan_officer`/`cashier`, so department-level RLS does not exist. |
| Audit (9.8) | Pass (T31) | Previous and new state recorded for approval. Previous state for ordinary-user edits not yet tested. |
| Frontend and browser E2E (9.9) | Not done | No browser test, no dashboard or sidebar checks against demo users. |
| Organisational chart and acting appointments (9.4) | Partly (T15, T17, T18, T20) | Vacancies, acting appointments and overlap covered in embedded DB. Chart display and transfer history not browser-tested. |
| Staging environment (9.1) | Not done | Hosted `trimeldal-staging` blocked by free-plan project limit. Demo data exists only during a test run. |
| Management demonstration (9.11) | Not done | Requires browser environment and owner. |

Outstanding defects: **D-01** (above); missing officer roles for Technology, Finance, Agro and Estate; no staging; no browser E2E; K50,000 alternate rule and acting overlap rule still awaiting management decisions.

Live deployment 2026-12-12: 010, 011, 013 and 014 are applied to trimeldal-loans. After 011 the anon probe still returned 401 on the views, loans and audit_log. Run the 011 smoke checks (TESTING.md section D, if present) with a signed-in user.

Live test of 016 (2026-12-12): `supabase/tests/live-rollback-test-016.sql` ran against production inside one transaction that always ends in an exception, so nothing is kept (migration history unchanged, sequences restored). It created temporary staff, a project, a request and an expense, then exercised return/resubmit, approve/pay, immutability and reversal as each role. Result: ALL PASS (L1-L17). Do not run it as a normal migration.
