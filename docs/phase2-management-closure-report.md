# Phase 2 Management Closure Report

Date: 2026-12-13
Branch: `org-stage-3` (development only)
Production: **Not approved.** Migrations 031–035 are not merged into `main`, applied to either Supabase project, or deployed. Migrations 027–029 are on `main` (028 applied live per DEC-007).
Final decision recommendations (D-11, D-13, D-16 and the owner actions): see [phase2-management-decision-document.md](./phase2-management-decision-document.md). Open decision schedule N-01 to N-10 and G-01 to G-07: approved as management direction in `DECISIONS.md` DEC-009 (G-07 not approved). See [phase2-final-management-decisions.md](./phase2-final-management-decisions.md).

## Overall status

**NOT READY – MANAGEMENT DECISIONS OUTSTANDING and NOT READY – TECHNICAL RISKS OUTSTANDING.**

Phase 2 is not formally approved. This report does not declare it approved. **Phase 3 must not begin** until management authorises it.

## Git verification

| Check | Result |
|---|---|
| Active branch | `org-stage-3` |
| Latest commit | `ed67c18` (docs: Phase 2 project pause and handover) |
| Remote `org-stage-3` | `ed67c18` (verified with `git ls-remote`) |
| Commits since management decisions `c0bd20d` | `ed67c18` (docs only) |
| Code or migration change since suite run at `48597d3` | None. `git diff --stat 48597d3..HEAD` shows only `DECISIONS.md` and `docs/` files |
| Working tree | Clean apart from untracked `docs/phase2-target-architecture.pdf`, which is outdated and should be regenerated or removed |

## 1. What has been completed

| Item | Status | Reference |
|---|---|---|
| Phase 1 existing-system audit | COMPLETED (historical, unchanged) | `docs/phase1-existing-system-audit.md` |
| Phase 2 target architecture (sections 1–16) | COMPLETED as design. Decisions still open | `docs/phase2-target-architecture.md` |
| Migration 030 | COMPLETED: superseded, not applied | `supabase/migrations/superseded/030_ceo_role_parity.sql` |
| Migration 031 (permission model, `has_permission()`, grants, budget guard, `staff` platform role) | COMPLETED on branch, tested | `7e0f27b` |
| Migration 032 (audit accountability, append-only UPDATE/DELETE/TRUNCATE) | COMPLETED on branch, tested | `7e0f27b` |
| Migration 033 (nullable `positions.division_id`, no backfill) | COMPLETED on branch | `7e0f27b` |
| Migration 034 (project write guards, V1–V4) | COMPLETED on branch, tested | `324d99e` |
| Migration 035 (grant hardening, V5–V8) | COMPLETED on branch, tested | `48597d3` |
| Independent technical review | COMPLETED. Findings V1–V8 | `docs/phase2-technical-review.md` |
| Security retest | COMPLETED for V1–V8 | `docs/phase2-security-retest-report.md` |
| Management review pack | COMPLETED (synchronised in this closure) | `docs/phase2-management-review-pack.md` |
| Pause and handover | COMPLETED | `docs/PROJECT_PAUSE_AND_HANDOVER.md` |
| Embedded local suite | COMPLETED: 43 PASS, 0 FAIL, 0 skipped | `supabase/tests/run-010-011.js` |

## 2. What management has approved

Source: `DECISIONS.md` (recorded 2026-12-13).

| ID | Approved decision |
|---|---|
| D-02 | Acting cap K25,000. Alternate CEO authority K50,000. Higher amounts escalate. No splitting, no self-approval, audited, enforced in the database |
| D-05 | CEO operational rights granted per permission through the CEO seat, not by role. Migration 030 superseded |
| D-06 | No admin bypass of business RLS. Emergency access only through a break-glass seat or permission, with a reason, recorded in the append-only audit trail. Bypass removed in 035 (T43). Break-glass seat not yet built |
| D-14 | K50,000 alternative approval rule confirmed as recorded in DEC-006 |
| D-12 (not a decision; OPEN) | Local-only staging is in use. No Supabase staging project created. Recorded as OPEN in `DECISIONS.md` pending the owner decision. Not listed as approved |
| Loan officers cannot delete projects | Delete is admin-only (review V2, fixed in 034, T39) |
| Staff platform role does not read projects | Project access comes only from seats and grants |
| T23 role value | Must be checked against the live `staff_role_check` before any live change (see section 4) |

## 3. What remains outstanding

### 3a. Management decisions (APPROVED unless stated)

Approval source: management decision instruction "Phase 2 Management Decision" (recorded in `DECISIONS.md`, DEC-008). The approval date was not stated and is not invented here. Approved wording is the Part 4 recommendation of the review pack. Full mapping and exceptions register: [phase2-d11-d13-registers.md](./phase2-d11-d13-registers.md).

| ID | Item | Recommendation (from review pack) | Status |
|---|---|---|---|
| D-01 | Loan officer project budget edits | No. Budget changes need `projects.edit_budget` seat grant only. Implemented in 031/034/035 | APPROVED. Implemented on branch. Live NOT VERIFIED |
| D-03 | Generic `staff` platform role | Add. Authority from seats only. Present in 031 | APPROVED. Live constraint NOT VERIFIED (T23) |
| D-04 | Who creates or ends appointments | CEO and admin (`org.manage_appointments`) | APPROVED. Catalogue entry only |
| D-07 | Approval route: seat or named person | Seat (holder checked at decision time) | APPROVED. Implementation deferred to M8 |
| D-08 | Vacant approval seat | Escalate to parent seat | APPROVED. Implementation deferred to M8 |
| D-09 | `permission_groups` | Not built. Seat-level grants only | APPROVED |
| D-10 | Delegation limits | 30 days maximum; executive tier excluded | APPROVED. Implementation deferred to M9 |
| D-11 | Department and division mapping | Principle: reviewed mapping per record type and staff member. Schema only (033), no backfill | Principle APPROVED. Draft mapping PENDING MANAGEMENT verification (register Part A) |
| D-13 | Cross-division access | None without explicit authorisation. Recommended default restriction | APPROVED. Division-scoped grants are NOT implemented (migrations 031–035 have no scope column). Restriction is by process only until management chooses enforcement (register B.4). Exceptions register empty (register Part B) |
| D-15 | Resubmitted approval requests | New instance | APPROVED. Implementation deferred to M8 |
| D-16 | Audit retention | Audit indefinitely (append-only, 032). Demo data removed before production | APPROVED. Retention period for other records not set |
| D-18 | Phase 10 sign-off | Owner accepts responsibility | PENDING OWNER ACTION |

### 3b. Owner actions (PENDING OWNER ACTION)

| ID | Action |
|---|---|
| D-17 | Create the Supabase login for Myziel Chilambe. Staff record stays "Pending Auth" until then |
| D-18 | Take a production backup and give final owner sign-off before any production change |
| D-12 | Decide whether a staging Supabase project is ever needed (free plan limit of 2 projects) |
| Live read-only verification | Run the read-only SQL checks in section 4 in the Supabase SQL editor, or authorise a safer CLI method |

### 3c. Implementation items (BLOCKED until management authorises Phase 3)

- M7: RLS replacement on business tables, including break-glass seat (D-06).
- M8: approval snapshot tables and RPCs (D-07, D-08, D-15).
- M9: delegation RPCs (D-10).
- M10: frontend integration.
- M11: staging rehearsal (BLOCKED by D-12).
- M12: production steps (BLOCKED by D-18).

## 4. Technical verification status

| Check | Status | Evidence / reason |
|---|---|---|
| Embedded suite | COMPLETED: 43 PASS, 0 FAIL, 0 skipped. Coverage gap: no browser regression, no hosted Supabase Auth | Last run at `48597d3`. No code change since |
| Live migration history vs repo | NOT VERIFIED (discrepancy). `supabase migration list` (read-only) shows local 000–035 with no remote match. Remote has 9 entries dated 2026-12-04 to 2026-12-12 with no local file. Migration 028 is documented as applied, but the list shows no remote entry for it | Re-run read-only at this closure. Cause unexplained |
| Live RLS policies vs repo | NOT VERIFIED | Dump hung earlier (about 8 minutes). Needs a safer read-only method |
| Live database grants | NOT VERIFIED | As above |
| Live SECURITY DEFINER functions | NOT VERIFIED (repo review done, see 4a) | As above |
| Live `staff_role_check` | NOT VERIFIED. Repo: 020 allows `ceo, admin, manager, loan_officer, cashier, client`. 031 adds `staff`. No `requester` in any migration. Live state unknown | T23 must be checked before any live change |
| Live audit trigger protections | NOT VERIFIED (repo: 032 BEFORE UPDATE/DELETE/TRUNCATE triggers, tested locally) | As above |
| Rollback scripts 031–035 | NOT COMPLETED. None exist. Must be written before any live change | Outstanding technical risk |
| Budget enforcement paths | COMPLETED locally (T37–T43) | Direct, RPC, service_role, admin paths tested |
| Project creation and deletion | COMPLETED locally (T37–T39). Create via `create_project_from_template` gated by role `admin/manager` (007). Insert/delete rights tested | Locally only |
| Approval workflow authorisation | PARTIAL. Expense approval, payment and closure gated by legacy `staff.role` (009, 011). Seat-based approval (M8) not built | Repo review |

### 4a. SECURITY DEFINER routines (migrations 007, 009, 011)

Repo review (static, read-only). These routines update `projects` and gate by `public.current_staff_role()`, not by `has_permission()`.

| Routine | Migration | Writes `projects` | Role gate | Assessment |
|---|---|---|---|---|
| `create_project_from_template` | 007 (l.384–399) | insert | `admin, manager` (l.392) | Acceptable for now. Not seat-based. Must move to `projects.create` in M7 |
| `request_project_closure` | 007 (l.475–513) | update status | `admin, manager` (l.487) | Acceptable for now. Not seat-based |
| `decide_project_closure` | 007 (l.517–545), 011 (l.290–320) | update status | `admin, manager` (l.527); 011 l.301 | Acceptable for now. Not seat-based |
| `decide_project_expense` | 007, 011 (l.153) | none on `projects` | `admin, manager` | Not a budget write. Budget check (l.183) present |
| `admin_override_expense` | 011 (l.204–252) | none on `projects` | `admin` only (l.215). Written reason required | Admin override exists. Disposition depends on D-06 (pending). Hard-blocks loan officers |
| `mark_project_expense_paid` | 007 (l.449–469), 009 (l.69–90), 011 (l.255–280) | update `actual_spend` / status | `admin, manager, cashier` | `actual_spend` path honoured by 035 `app.spend_writer` (T1, T2, T4, T12). Loan officers blocked |
| `sync_project_progress` | 007 (l.190–225) | update progress (trigger) | none (trigger) | Not a budget write. Progress only |

Conclusion: no residual routine lets a loan officer change `projects.budget`. Each one still uses legacy role gating, which is not seat-based. It must move to `has_permission()` in M7, with tests. **Residual risk, medium.**

## 4b. Rollback gap analysis (migrations 031–035)

Local rollback scripts now exist in `supabase/rollback/` (untracked, not run against production, not applied by the migration runner). They were exercised in an embedded PostgreSQL copy only (see the G-03 and rollback harness run). Not yet verified against the remote migration history. Nothing below is a migration. These are the changes each rollback reverses.

| Migration | Changes made | Rollback needed | Data and governance risk |
|---|---|---|---|
| 031 | Drops and re-adds `staff_role_check` (adds `staff`). Creates `permission_catalog`, `position_permissions`, `staff_permissions` with RLS. Creates `current_staff_id()`, `current_position_id()`, `has_permission(text)`. Creates `enforce_project_budget_permission()` and trigger `projects_budget_permission` | Drop trigger and function. Drop the three tables. Drop the three functions. Restore the previous `staff_role_check` (without `staff`) | Drops all grant data. Restoring the old constraint fails if any `staff` rows exist. Those rows must be moved first |
| 032 | Adds `actor_staff_id`, `actor_position_id`, `actor_department_id` to `audit_log`. Replaces `log_audit_event()`. Adds triggers `audit_log_block_update_delete` and `audit_log_block_truncate`. Revokes EXECUTE on `log_audit_event()` from app roles | Drop the two triggers. Restore the earlier `log_audit_event()` definition and its grants. Drop the three columns | Dropping columns loses actor attribution. Removing append-only protection conflicts with D-16 (audit indefinitely). Needs a separate governance decision, not a silent rollback |
| 033 | Adds nullable `positions.division_id`. No backfill | Drop the column | Low risk while unused. Any values set later are lost |
| 034 | Replaces `enforce_project_budget_permission()`. Re-creates trigger `projects_budget_permission`. Drops policy `projects_write_leadership`. Creates `projects_insert_leadership`, `projects_update_leadership`, `projects_delete_admin` | Restore the 031 function body. Restore `projects_write_leadership` (text from `003_company_enterprise.sql` lines ~45–86). Drop the three new policies | Restoring the old policy reopens V1/V2 (loan officers could delete projects). Must be a deliberate, documented decision |
| 035 | Replaces `enforce_project_budget_permission()`. Adds `enforce_project_update_scope()` and trigger `projects_update_scope`. Adds `bind_permission_grantor()` with triggers on both grant tables. Adds `holds_current_seat()`. Replaces `position_permissions_read`, `staff_permissions_read`, `projects_update_leadership` | Drop the new triggers and functions. Restore the 034 function and policies | Restoring 034 policies reopens V5–V8 (admin budget bypass, grantor spoofing, grant visibility) |

Ordering: rollback must run in reverse order (035, 034, 033, 032, 031). The 032 audit triggers must be dropped before any data cleanup of `audit_log`.

## 4c. Technical verification checklist (read-only)

Status for every item is NOT VERIFIED until the owner returns the output of section 8B. Results of the embedded suite do not count as live verification.

| # | Check | Method | Status |
|---|---|---|---|
| 1 | Live migration history vs repo (000–035) | 8B query; explain the 9 remote-only entries and missing 028 | NOT VERIFIED |
| 2 | `staff_role_check` allowed values | 8B query; compare with 031 | NOT VERIFIED (T23) |
| 3 | Live RLS policies on `projects`, `staff`, grant tables, `audit_log` | 8B `pg_policies` query; compare with 003, 007, 009, 011, 034, 035 | NOT VERIFIED |
| 4 | SECURITY DEFINER routines and their execute grants | 8B `prosecdef` query plus `information_schema.routine_privileges` for `anon` and `authenticated` | NOT VERIFIED |
| 5 | Table grants (`anon` must have no write access to business tables) | 8B grants query | NOT VERIFIED |
| 6 | Audit triggers present and enabled (`audit_log_block_update_delete`, `audit_log_block_truncate`, `projects_budget_permission`, `projects_update_scope`, grantor binding) | 8B `pg_trigger` query | NOT VERIFIED |
| 7 | `log_audit_event()` not executable by app roles | `routine_privileges` query | NOT VERIFIED |
| 8 | Hosted Supabase Auth claims (`auth.uid()`, JWT) used by RLS | Not testable in embedded suite. Needs a supervised test on a non-production project | NOT VERIFIED |
| 9 | Live is untouched by this work (no migration 031–035 applied) | Migration history (item 1) | NOT VERIFIED |

## 5. Phase 2 exit checklist

This table is a status snapshot by area. It is not the exit-gate schedule. The authoritative gates (GATE 1 to GATE 10) are in [phase2-final-management-decisions.md](./phase2-final-management-decisions.md) section 8.

| Area | Requirement | Status |
|---|---|---|
| Management decisions | D-02, D-05, D-06, D-14, and the loan officer delete and staff read answers recorded | COMPLETED |
| Management decisions | D-12 (staging) | PENDING OWNER ACTION (OPEN; local-only in use) |
| Management decisions | D-01, D-03, D-04, D-07–D-10, D-13, D-15, D-16 approved (D-11 principle approved) | APPROVED |
| Management decisions | D-11 draft mapping; D-16 non-audit retention period | PENDING MANAGEMENT (N-08 retention periods NOT SET; D-11 mapping pending) |
| Management decisions | N-01 to N-10 and G-01 to G-06 | APPROVED DIRECTION (DEC-009). Not formal sign-off. G-07 OPEN. See section 8 of the decision schedule |
| Management decisions | D-17, D-18 | PENDING OWNER ACTION |
| Organisational structure | Architecture defined (section 2). Draft mapping awaits management verification | PENDING MANAGEMENT (D-11 mapping) |
| Position and appointment architecture | Designed. Positions independent of employees. Appointment catalogue exists | COMPLETED (design). Appointment RPCs NOT BUILT (M5/M9) |
| Permission architecture | Catalogue, seat grants, person grants, `has_permission(text)`, budget guard, grantor binding. Division-scoped grants NOT implemented (D-13 enforcement pending) | PARTIAL. Completed on branch (031, 035), tested. Scope pending |
| Approval workflow architecture | Design complete. Snapshot tables and RPCs not built | BLOCKED (M8, D-07/D-08/D-15) |
| Database security | V1–V8 fixed and retested locally. Live state NOT VERIFIED. Residual routines reviewed (4a) | PARTIAL. NOT VERIFIED live |
| Migration safety | Ordering and history checked locally. Rollback scripts do not exist. Live history discrepancy unexplained | NOT COMPLETED |
| Audit architecture | Append-only triggers, accountability fields, tested | COMPLETED on branch. Live NOT VERIFIED. Audit retention APPROVED (D-16); non-audit period not set |
| Testing | 43 PASS, 0 FAIL locally. No browser or hosted Auth tests | PARTIAL |
| Production protection | No production change, no merge, no deployment, no live migration applied | COMPLETED (protection held) |
| Final management approval | Not requested. Requires the items above | NOT REACHED |

## 6. Technical risks remaining

1. Live database state is NOT VERIFIED: RLS, grants, SECURITY DEFINER, `staff_role_check`, audit triggers.
2. Live migration history does not match the repo (no remote entries for local 000–035; nine unexplained remote entries). Migration 028 is documented as applied but has no matching remote entry. Root cause unknown. **High until explained.**
3. Rollback scripts for 031–035 exist locally but are unverified against the remote migration history. **High before any live change.**
4. Residual legacy role gating on project routines (section 4a). **Medium.**
5. `admin_override_expense` remains. Disposition depends on D-06. **Medium.**
6. No browser regression tests for loan, project, staff and approval flows. **Medium.**
7. Hosted Supabase Auth claims (`auth.uid()`, JWT) not verified by the embedded suite. **Medium.**
8. Service-role path is unbound. Must be documented as server-side only. **Medium.**
9. Seat-based approval, delegation and RLS replacement on business tables (M7–M9) not built. **Blocking for Phase 3 scope.**
10. Demo data still present in the schema. Must be removed before production (D-16). **Medium.**

## 7. Owner actions

1. Decide D-17 (create Myziel Chilambe's login) and D-18 (production backup and sign-off).
2. Decide D-12 (staging) when convenient. Local-only remains until then.
3. Authorise a safe live verification method (section 8). Do not repeat the hung full `db dump` without it.
4. Confirm the proposed D-11 mapping (register Part A.3b) and the D-13 enforcement choice (register B.4). The D-13 exceptions list (register Part B) is empty and stays that way unless management authorises an exception.

## 8. Exact actions required to close Phase 2

**A. Management (decisions only; no approval is assumed)**

1. None of D-01 to D-10 or D-15 needs further approval; they are APPROVED in `DECISIONS.md`. Management may amend them only by a new recorded decision.
2. Verify the D-11 draft mapping (register Part A). The D-13 grants list (register Part B) is empty and stays that way unless management authorises an exception.
3. Confirm the non-audit retention period for D-16. Audit retention itself is approved as indefinite.

**B. Owner (live verification, read-only)**

Run in the Supabase SQL editor for `trimeldal-loans` (read-only; no writes):

- `select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'public.staff'::regclass and conname = 'staff_role_check';`
- `select tablename, policyname, cmd, qual, with_check from pg_policies where schemaname = 'public' order by tablename, policyname;`
- `select p.proname, p.prosecdef, pg_get_function_identity_arguments(p.oid) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.prosecdef order by 1;`
- `select grantee, table_name, privilege_type from information_schema.role_table_grants where table_schema = 'public' order by 2,1,3;`
- `select tgname, tgrelid::regclass, tgenabled from pg_trigger where tgname like 'trg_audit%' or tgname like '%append%' or tgname like '%guard%';`
- `select version, name from supabase_migrations.schema_migrations order by version;`

Record the output in the technical review. Do not run anything that writes.

**C. Programmer (on `org-stage-3`, documentation and read-only work only until authorised)**

1. Explain the migration history discrepancy using the owner's output of the last query above.
2. Write rollback scripts for 031–035 under `supabase/migrations/rollback/`, outside the active migration path. Test them only on the embedded database.
3. Record the T23 outcome once the live `staff_role_check` is known.

**D. Phase 3 gate:** Phase 3 starts only after management approves this report, the owner completes B, and the rollback scripts in C exist.

## 9. Can Phase 3 safely begin?

**No.** The live database is NOT VERIFIED, the migration history is unexplained, and the rollback scripts have not been verified against the live database. Phase 2 remains OPEN and Phase 3 remains NOT AUTHORISED until management authorises it in writing.

---

Phase 2 is **not approved** by this report. Final approval is for management.
