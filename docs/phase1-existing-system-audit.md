# Phase 1: Existing System Audit (read-only, 2026-12-13)

Status: **for management review.** No database, frontend or migration changes were made to produce this report. Live checks were SELECT-only against `trimeldal-loans` (production). Phase 2 (target architecture) has not been produced yet and should wait for this review.

## 0. Scope and method

- Live database inventory via read-only SQL (`pg_class`, `pg_policies`, `pg_proc`, `pg_trigger`, `schema_migrations`) on 2026-12-13.
- Repository review of `index.html`, `js/*.js`, and `supabase/migrations/000–029`.
- Not covered: hosted Supabase Auth settings, storage bucket policies, and browser behaviour. These need a browser test.

## 1. Database schema and relationships (live)

| Item | Live count / state |
|---|---|
| Base tables in `public` | 39, all with RLS enabled |
| Views | 5 (`v_current_staff_org`, `v_interest_income`, `v_loan_summary`, `v_org_chart`, `v_shareholder_summary`) |
| RLS policies | 87 |
| Functions in `public` | 34 |
| Organisation tables | `departments`, `divisions`, `positions` (15 rows), `position_assignments` (7), `supervisory_orgs`, `staff` (2 rows: Fridah `ceo`, Castrol `admin`) |

Relationships are sound where they exist: positions reference supervisory orgs, assignments reference positions and staff, and `supervisory_org_no_cycle` and `position_acting_no_overlap` enforce integrity.

**Migration tracking mismatch.** The live `supabase_migrations.schema_migrations` table lists 9 timestamp versions. The repository has files `000`–`029`. Migrations have therefore been applied outside the CLI migration history. Recommended: reconcile before the next production change, and record in `DECISIONS.md` how each live migration was applied.

## 2. RLS policies

- Almost all policies test **role text** against inline lists, for example `current_staff_role() in ('admin','manager','loan_officer')` ([003_company_enterprise.sql](/c:/Users/user/TVL/Trimeldal_ventures/supabase/migrations/003_company_enterprise.sql) lines 346–350).
- The CEO role was absent from most lists until migrations 027, 029 and 030. 027 and 029 are live. **030 is not applied to live.**
- Policies have no division or department scoping on most tables. A `loan_officer` can write projects, including `budget` (`projects_write_leadership`, 003 lines 348–350). Open defect **D-01** (T30 fails).
- A centralised helper library (`holds_position`, `has_permission`, `can_access_division`, `can_approve_request`, `is_authorised_delegate`) does not exist. Only `current_staff_role()` exists.

## 3. Functions and RPCs

- 34 functions in `public`. Business RPCs include `disburse_loan`, `record_repayment`, `decide_project_expense`, `decide_management_request`, `resubmit_management_request` and `admin_override_expense`.
- `approval_route` (live, SECURITY DEFINER) decides the approver by **current seat holder** at decision time (migration 028). The approval sequence is **not snapshotted** at submission, which the blueprint (section 3.3) requires. Changing a seat holder changes who may approve existing requests.
- All SECURITY DEFINER functions have a `search_path` set (live check: none missing).
- **Five SECURITY DEFINER functions are executable by `anon`:** `assign_management_request`, `log_audit_event`, `notify_project_event`, `project_expense_fill_refs`, `sync_project_progress`. Most are trigger functions and should not be callable over RPC. Recommended: revoke EXECUTE from `anon` and `PUBLIC`, then confirm triggers still fire. Severity: medium, to verify.
- `admin_override_expense` requires role `admin` exactly (011 line 204). The CEO cannot override. This matches the blueprint's "explicit permission, controlled override" only partly: there is no override path for the CEO at all.

## 4. Triggers and audit mechanisms

- About 40 triggers. Most `trg_audit_*` triggers write to `audit_log` (151 rows live).
- Tested as recorded: `actor_id`, `actor_role`, `old_data`, `new_data` (T31).
- **Gap:** the active position at the time of action is not recorded (blueprint 5, `actor_position_id`). Only the platform role is recorded.
- **To verify:** whether `audit_log` rejects UPDATE and DELETE for ordinary users. The live policy set was not inspected for this.
- Stale `trg_guard_*` and `trg_prevent_repayment_mutation` triggers protect financial rows. Not re-tested in this audit.

## 5. Authentication and permission architecture

- Supabase Auth with `staff.user_id`. `employee_no` is immutable (`staff_identity_immutable`). Good.
- `staff.role` is constrained by `staff_role_check` to `ceo, admin, manager, loan_officer, cashier, client`. This is a single platform role that drives most access.
- Blueprint roles for Technology, Finance, Agro and Estate officers have **no role value**. They cannot be represented without a schema change.
- Permission tables from blueprint 3.2 (`permission_catalog`, `position_permissions`, `staff_permissions`, `permission_groups`, `permission_assignments`, `access_policies`) **do not exist.**
- Position-based authority exists only for approvals (migration 028).

## 6. Organisational structure

- Departments and positions are seeded (024–026). Fridah holds CEO/MD and Business Operations Manager and has a 90-day acting CEO appointment.
- Myziel Chilambe is recorded as **Pending Auth**; no `staff` row exists until his Supabase login is created.
- Missing from blueprint 3.1: `org_relationships` (reporting lines are on `supervisory_orgs`), `acting_assignments` (represented as `position_assignments.kind = 'acting'`), and `delegations`.
- Proposed positions in 025 (Finance Officer, Loan Officer, Cashier, Agro, Estate, Project Supervisor) are missing or inactive in the live table.

## 7. Approval workflows

- Tables that exist: `management_requests`, `request_approval_rules`, `project_expenses`, `project_closure_requests`.
- Tables required by blueprint 3.3 that **do not exist:** `approval_workflows`, `approval_rules`, `approval_steps`, `approval_instances`, `approval_actions`, `approval_delegations`, `approval_history`.
- Routing is hardcoded in `approval_route` (role tiers, K50,000 band, acting cap). The K50,000 alternative rule is still awaiting management confirmation (DEC-006).
- No delegation table. Delegated approval is not implemented.

## 8. Frontend architecture and hardcoded data

| Location | Issue | Severity |
|---|---|---|
| [js/enterprise.js](/c:/Users/user/TVL/Trimeldal_ventures/js/enterprise.js) lines 167, 231, 390–391, 468–469, 691 | Button and tab visibility from role lists. `ceo` is missing, so the CEO sees fewer controls than the database allows. | High (usability and parity) |
| [js/enterprise.js](/c:/Users/user/TVL/Trimeldal_ventures/js/enterprise.js) line 481 | `canDecide` duplicates approval-routing logic in the browser (`required_role === 'manager'`). The backend is authoritative, but this duplication is what rule 6 prohibits. | Medium |
| [js/enterprise.js](/c:/Users/user/TVL/Trimeldal_ventures/js/enterprise.js) line 510 | Default approver role `'admin'` if no rule matches. | Low |
| [js/enterprise.js](/c:/Users/user/TVL/Trimeldal_ventures/js/enterprise.js) line 695 | Fallback manager name `'Castrol Chilambe'` hardcoded. | Medium (blueprint 2.3) |
| [index.html](/c:/Users/user/TVL/Trimeldal_ventures/index.html) line 966 | Report title `'07:00 Morning Report (Castrol & Fridah)'` hardcoded. | Low |
| [js/project-management.js](/c:/Users/user/TVL/Trimeldal_ventures/js/project-management.js) lines 3, 81–85, 155, 250, 339 | Role lists duplicated across modules. | Medium |
| [index.html](/c:/Users/user/TVL/Trimeldal_ventures/index.html) (Phase 7 panel) | Read-only view over `management_requests`, subject to RLS. Browser test pending. | — |

Blueprint 6.1 (dynamic sidebar generated from permissions) and 6.2 (dynamic dashboards) are **not implemented**. Navigation is still role-driven.

## 9. Module dependencies

- Lending (`loans`, `repayments`, `collateral`, `clients`) depends on `current_staff_role()`.
- Projects depend on `projects`, `project_expenses` and `management_requests` (creation via `create_project_from_request`).
- Org chart depends on `v_org_chart`, which is read-only to `authenticated` (T19).
- Management approvals depend on positions (028) and the CEO read and insert policies (029).

## 10. Security weaknesses and inconsistencies

| # | Finding | Evidence | Severity | Status |
|---|---|---|---|---|
| S1 | Role lists duplicated across RLS, RPCs and frontend | Sections 2, 8 | High | Open |
| S2 | CEO parity missing in frontend lists and in RLS | 030 not on live; frontend has no `ceo` | High | Open (030 pending approval) |
| S3 | Loan officer can change project budget | T30 fails (D-01) | High | Open, needs decision |
| S4 | Approval sequence not snapshotted at submission | `approval_route` reads current seats | High | Open |
| S5 | Five SECURITY DEFINER functions executable by `anon` | live check | Medium | Open, to verify |
| S6 | Audit rows do not record active position | T31 columns | Medium | Open |
| S7 | Migration history does not match repo files | live `schema_migrations` | Medium | Open |
| S8 | No department or division isolation | Section 2 | High | Open |
| S9 | Officer roles missing from `staff_role_check` | constraint | Medium | Open |
| S10 | Hardcoded names in UI | Section 8 | Low | Open |
| S11 | Audit log immutability not verified | Section 4 | Medium | To verify |
| S12 | `docs/audit-and-roadmap.md` predates 027–030 | docs | Low | Superseded by this report |
| S13 | Mojibake in `docs/org-architecture-design.md` section 9 | earlier note | Low | Not re-checked |

## 11. Proposed corrections (input to Phase 2, not implemented)

1. Keep `staff.role` as the platform role only. Derive organisational authority from `position_assignments`, with a central helper set (`has_permission`, `holds_position`, `can_approve_request`, `can_access_division`).
2. Add department and division ownership to business records, and enforce it in RLS. Cross-division access only through explicit permission rows.
3. Snapshot the approval sequence at submission (`approval_instances` and `approval_steps`).
4. Add `delegations` with a date window and scope. Add a permission catalogue.
5. Revoke `anon` and `PUBLIC` execute on trigger-only SECURITY DEFINER functions.
6. Record `actor_position_id` in `audit_log`. Verify append-only policies.
7. Remove duplicated role lists from the frontend. Drive buttons and sidebar from RPC results.
8. Reconcile migration history with the repository.

## 12. Items needing management decision (not assumed)

- Whether loan officers may change project budgets (D-01).
- The K50,000 alternative approval rule and the acting overlap rule (DEC-006).
- Whether officer roles (Technology, Finance, Agro, Estate) need platform roles or only permissions.
- Whether the CEO may hold manager-level operational rights (030).
- Management decision on approval snapshot behaviour (existing requests keep their original approvers).

## 13. Recommended tests for each correction

Each item above should have a SQL test in `supabase/tests/run-010-011.js` (fail before, pass after), plus a browser check of the visible control for each role. Phase 9 demo tests (T28–T31) are the first of these.
