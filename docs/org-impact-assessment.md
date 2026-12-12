# Organisational Management Upgrade: Stage 1 Read-Only Impact Assessment

Status: audit only. No database, frontend or backend changes were made.
Sources: `docs/live-schema-2026-12-11.sql`, `docs/live-schema-supplement-2026-12-12.sql`, `supabase/migrations/*.sql`, `index.html`, `js/*.js`.

## 1. Key findings

1. **`staff` has no organisational columns.** Live `public.staff` has `user_id`, `full_name`, `role`, `email`, `is_active`, `branch`, contact and emergency fields, and `title`. It has no `manager_id`, department, position, employee number or start/end dates (`docs/live-schema-2026-12-11.sql` line 501). The spec's `staff.manager_id` does not exist.
2. **There is no separate staff ID.** `staff.user_id` is the primary key and a foreign key to `auth.users.id` (`supabase/migrations/000_baseline.sql` lines 150 and 156). Login identity and business identity are the same column. Leaving the company would mean deleting the row or the auth user, which the spec forbids.
3. **The staff role list is fixed.** `staff_role_check` allows only `admin`, `manager`, `loan_officer`, `cashier` and `client` (`000_baseline.sql` line 171). There is no CEO, Finance or HR role.
4. **The organisation chart is hardcoded in the browser.** `index.html` defines `CEO='Fridah Chishimba'`, `BDM='Castrol Chilambe'` and `APPT={...}` (lines 335–337). The tree itself is built in JavaScript from `DEPTS` and `mk()` (lines 1029–1041). Nothing is read from the database.
5. **The chart shows Fridah reporting to herself.** The Business Operations Manager node has `holder = CEO` and `parent = ceo`, which holds the same name. The spec requires one person holding two positions, not a self-reporting line (spec §2, §18.3).
6. **Approval routing uses a text role, not a position.** `request_approval_rules` has `approver_role text`, optional `division_id`, and amount bands (`live-schema-2026-12-11.sql` lines 447–456). `assign_management_request()` picks an approver role from it. Rules are not versioned, so historical approvals cannot show the rule that applied.
7. **Divisions exist, but they are not departments.** `divisions` and `division_budgets` exist (`live-schema-2026-12-11.sql` lines 143–154). `projects.department` and `project_tasks.department` are free text (lines 340, 374, 408).
8. **Approval history is partly recorded.** `management_requests` stores approver and decision fields, and `audit_log` records decisions (migrations 006 and 011). There is no approver position at the time of decision and no rule version.
9. **Migration history is incomplete.** Live is missing history for 000–011 (see DEC-001 in `DECISIONS.md`). Any organisational migration must follow the same single-migration method used for 010–017.

## 2. Component audit (spec §3.4)

Status codes follow spec §3.4: FI = fully implemented, PI = partially implemented, MI = missing, RI = requires improvement, PC = potentially conflicting with the new architecture.

| Component | Current status | Identified problem | Recommended improvement |
|---|---|---|---|
| Employee management | PI (`staff` table, People page with profile and emergency contacts) | No employee number, no start or end dates, no employment status history, login and identity are one column | Add `employee_no` (unique, `TRI-EMP-NNN`) and `employment_status` history; keep `user_id` as the login link only |
| Organisational chart | PC (hardcoded tree in `index.html` 1029–1041) | Not data-driven; Fridah appears under herself; cannot show vacancies or history from data | Build the chart from `v_current_staff_org` once Stage 4 tables exist; remove the hardcoded constants after parity is verified |
| Reporting relationships | MI (no `manager_id` or assignment table) | The spec's assumption is false; reporting exists only in the JavaScript tree | Introduce `supervisory_orgs` and `staff_org_assignments` with effective dates; do not add `manager_id` as a shortcut |
| Position management | MI (`staff.title` is free text) | No positions table, no position history, no vacancy concept | Add `positions` and `staff_position_history`; seed the existing positions from the chart data |
| Departments | PI (`divisions` for lending and projects, free-text `department` on projects and tasks) | Two concepts (division and department) are mixed; the spec asks for departments independent of supervisory orgs | Decide with management whether divisions and departments are the same; if not, add `departments` and map existing text values |
| Approval routing | PI (`request_approval_rules` routes by `approver_role` text) | Not tied to positions or the org chart; cannot route to a department manager | Add `approval_rules` keyed by department and position, with `approval_rule_versions` (spec §8.2) |
| Acting appointments | MI | No module; the CEO role is a name constant | Add `acting_assignments` with start and end dates, authorisation, and an expiry job |
| Permissions and RLS | FI for lending roles; RI for management | RLS uses `private.is_staff()` and `is_admin()`, which check `staff.role` and `is_active` (migration 014). There is no per-position authority | Keep role checks for access; add position-based authority in `approval_rules`; never grant authority from the browser |
| Historical records | PI (`audit_log`, request history) | No org-structure snapshot; no record of which position approved | Record `approver_position_at_decision` and `rule_version` on each decision; add `organisation_history` |
| Audit logs | FI (`audit_log` with check constraint on `action`, migration 011) | Action list does not yet include org events (`ASSIGN`, `APPOINT`, `EXPIRE`) | Add the new actions to the check constraint in the migration that creates them |
| Notifications | PI (`notifications.js` feed, `project_notifications`, no `email_outbox` yet) | Returned requests are not in the feed; no organisational events | Add `email_outbox` and organisational events, as in the project roadmap (`docs/audit-and-roadmap.md`) |

## 3. Spec items that conflict with the current system

- **Staff ID.** Spec §4 asks for a permanent `staff.id` separate from `auth.users.id`. Today the auth ID is the key and is referenced by `staff` foreign keys and by audit rows. A change must add a new permanent ID and migrate references. This is the riskiest change and needs its own migration with a backup and a rollback.
- **`manager_id`.** Spec §13 says to keep `staff.manager_id` during transition, but no such column exists. The decision is whether to introduce it at all, or to go straight to assignments. This report recommends assignments only.
- **Board.** The spec forbids a Board in current workflows. The chart code and `request_approval_rules` contain no Board, so there is no conflict today.
- **Fridah.** One staff record with two position assignments (Business Operations Manager, substantive; CEO, acting). The chart must stop showing her as her own subordinate.

## 4. Gaps needing management decisions

These cannot be decided from the code. They are needed before Stage 2 design is approved.

1. Are "divisions" (lending, property, agro and so on) the same as "departments", or are they separate? Decide before creating a `departments` table.
2. Which positions exist today, and who holds each one? The spec gives only CEO (acting), Business Operations Manager and Business Development Manager.
3. Which approval chain applies to each request type and amount band? The current bands are `officer_approval_limit`, `manager_approval_limit` and the rules table. The spec says not to hardcode values.
4. Should acting appointments be approved by the CEO, by the Board when one exists, or by an administrator?
5. What is the employee number format, and is it the same for past and future employees?
6. How long must historical approvals and org snapshots be kept?

## 5. Proposed stages (from spec §16), with this audit's dependencies

| Stage | Work | Depends on | Blocking question |
|---|---|---|---|
| 2 | Architecture design: confirm tables and the Staff ID approach | This report, decisions 1–6 | Staff ID approach and migration plan |
| 3 | Identity: `employee_no`, `staff_id`, status history | Stage 2 | Staff ID decision |
| 4 | Supervisory orgs and assignments | Stage 3 | Divisions vs departments |
| 5 | Positions and position history | Stage 4 | Position list |
| 6 | Org chart from data, Fridah shown once | Stages 4–5 | None once data exists |
| 7 | Approval rules by position, with versions | Stages 4–5 | Approval chains |
| 8 | Acting appointments | Stage 5 | Who authorises acting |
| 9 | Permissions review | Stages 3–8 | None |
| 10 | Notifications and dashboards | Stages 7–8 | Email provider |
| 11 | Data migration of existing staff and requests | All above | Backup and rollback plan |
| 12 | Tests and deployment | All above | Test branch database |

## 6. Recommendation

Do not start Stage 3 yet. First answer the decisions in section 4, especially the Staff ID approach and whether divisions and departments are the same. Stages 3 and 4 change the identity column that every RLS policy and audit row depends on, so they need a written design and a rehearsal on a branch database before anything reaches live.

The existing lending, project and request modules are not affected by this stage, and nothing in the database was changed.
