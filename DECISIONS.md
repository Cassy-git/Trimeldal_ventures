# Decisions

## DEC-002 — Over-budget expenditure requires an admin override with a reason

**Date:** 2026-12-11

**Decision:** `decide_project_expense` no longer approves an expenditure that would exceed the project budget, for any role, including admin. Over-budget approval goes only through `admin_override_expense(p_id, p_reason)`, which is admin-only and requires a reason of at least 10 characters. The override writes an `OVERRIDE` audit row with the reason.

**Why:** Previously, admins were exempt from the budget check and approved over-budget spend silently. The decision and its justification were not recorded.

**Consequences:**
- Non-admins see "raise the budget or ask an admin" when an approval would exceed the budget.
- Admins are prompted for a reason in the expenditure approval UI (`js/project-management.js`).
- `js/notifications.js` still calls `decide_project_expense` for expenditure, so an over-budget approval from the notifications panel fails with no override path. Tracked as a follow-up before merge.

**Status:** Applied to live 2026-12-12 (010 as remote version `20261212081000`, 011 as `20261212081100`), each pushed alone. The remote history still has no 000-009; the repair step was skipped as unnecessary because single-migration pushes work.

## DEC-001 — Migrations are not self-contained

**Date:** 2026-12-11

**Finding:** Migrations 001–011 cannot rebuild the database from empty. They depend on base tables (`public.staff`, `public.clients`, `public.loans`, and others) that were created before the migrations existed and are not in the repo.

**Evidence:** A local rebuild on Postgres 17 with a Supabase shim fails at 001 (`staff`), then at 002 (`clients`/`loans`/`repayments`). Skipping 002 fails at 003, which needs `clients` columns that 002 adds.

**Impact:**
- A new developer cannot set up a working database from the repo.
- CI cannot run migrations from scratch.
- Disaster recovery has no documented path.
- Audit-log before/after values for base tables cannot be verified, because those tables are not defined in version control.

**Proposed fix (in order):**
1. Immediate: export a schema-only dump of the live `public` schema to `docs/live-schema-YYYY-MM-DD.sql`, to unblock local tests.
2. Phase 2: extract `000_baseline.sql` from that dump (`CREATE ... IF NOT EXISTS`, constraints, indexes, RLS), so that 000 → 011 rebuilds from empty. Header records project ref and extraction date.
3. Add a CI job that runs 000 → 011 against an empty database and fails on any error.

**Status:** Baseline step done 2026-12-12 (reference-grade). `supabase/migrations/000_baseline.sql` covers only the seven base tables that 001-011 assume (`staff`, `clients`, `loans`, `collateral`, `repayments`, `policy`, `targets`), taken from `docs/live-schema-2026-12-11.sql`, a catalog export rather than a `pg_dump`. 000 to 011 apply cleanly to an empty database and T1-T6 pass (TESTING.md section E). The live schema was obtained by an export outside the CLI, because the Docker `pg_dump` route cannot start containers on the dev machine. The CI job `.github/workflows/migrations.yml` now has a baseline to apply; it has not run yet. Known limits: sequence start values and identity settings are not captured, and `private.is_staff()` and `private.is_admin()` are not in the repo, so the baseline cannot be compared byte for byte with live.

## Storage object audit: deferred (Phase 1.2)

**Decision:** Uploads and deletes in the `collateral-docs` storage bucket are not written to `audit_log` in migration 011. The audit log covers table rows and decision RPCs only.

**Why deferred:** `storage.objects` is managed by Supabase. Row triggers on it need platform-level setup, and the bucket is not yet on the enforced upload path (magic-byte and size checks are Phase 1.4).

**Risk while deferred:** A document can be uploaded or removed without an audit row. Document-level history is partial: `project_documents` rows are audited, but the file bytes are not. An actor who deletes a storage object directly could hide evidence.

**Mitigation until resolved:** Document rows (`project_documents`) are audited via `log_audit_event`. Deleting the evidence reverts the closure checklist item (Phase 2.2), so the gap is visible in the closure record.

**Revisit:** When Phase 1.4 (upload hardening) lands, add an audit row on upload and delete, or a storage trigger if supported.

## Default-ACL EXECUTE grants on pre-011 functions: deferred

**Decision:** Migration 011 revokes EXECUTE from anon, authenticated, service_role and public on `write_audit_decision`, and from anon on `admin_override_expense`. Functions created before 011 are not changed.

**Why:** The default ACL grants EXECUTE to anon, authenticated and service_role on new functions. Older functions may carry the same grants. Auditing them is outside the scope of 011.

**Risk while deferred:** A pre-011 function may be callable by anon unless it checks the caller's role internally.

**Revisit:** Query `information_schema.routine_privileges` on the live schema and revoke anon where not needed, in a later migration.


## Findings from the live schema supplement (2026-12-12)

Source: `docs/live-schema-supplement-2026-12-12.sql`. Nothing here has been applied to live. `000_baseline.sql` is unchanged: its sequence start values match live, and no migration 001-011 uses the `private` functions or the identity columns it did not need.

1. **Views exposed data to anon (confirmed; see the incident entry below).** Fixed by migration `013_lock_down_anon.sql`, tested locally (T7, T8) and applied to live on 2026-12-12.
2. **ID formats.** `clients.id` and `loans.id` defaults use `client_seq` and `loan_seq` (`CL-0001`). The triggers use `client_id_seq` and `loan_id_seq` (`CL-2026-1001`) but only when the id is null or blank, so the defaults normally win. Confirm which format is intended.
3. **`audit_log` TRUNCATE.** anon and authenticated kept TRUNCATE. Not reachable through the REST API. Revoked in migration 013 (applied to live 2026-12-12).
4. **`private.is_staff()` ignores `staff.is_active`.** Deactivated staff still pass the policies on `repayments` and `policy`. Fixed in migration `014_private_helpers_honour_is_active.sql` (also covers `is_admin()`), tested locally (T9), applied to live 2026-12-12 (remote version `20261212080400`).


## INC-001 - Reporting views readable with the anon key (2026-12-12)

**What:** `v_loan_summary`, `v_interest_income` and `v_shareholder_summary` run with their owner's rights and anon held full privileges on them, so the public anon key could read them. Probe on 2026-12-12: HTTP 200 on the loan and interest views (rows present) and the shareholder view (empty after the production reset); `public.loans` returned 401. Row counts only were read, no data.

**Fix:** `013_lock_down_anon.sql` sets `security_invoker` on the views, revokes all anon access to public tables, views and sequences, stops default grants to anon, and revokes TRUNCATE on `audit_log`. No app code reads the views. Tested locally (T7, T8). **Applied to live on 2026-12-12** with a `supabase db push` limited to this one file (remote version `20261212075000`); the same probe then returned 401 on all three views, `loans`, `clients` and `audit_log`.

**Open:**
- ~~Apply 013~~ Done; see above.
- Find out how long it was open and who used it: API gateway logs for anon requests to the three views. Not checked yet; needs dashboard or Management API access.
- If anyone other than the team's own tests read them, treat it as a disclosure of client personal data and get legal advice on notification duties under Zambia's Data Protection Act 2021 before deciding.
- Run Supabase security advisors on a schedule; route migrations through a reviewed PR and test on a branch database first.

## DEC-003: anon can execute functions in public (2026-12-12)

**Finding:** live default privileges grant EXECUTE on every public function to anon. Static review of the 19 non-trigger functions: all are role-guarded except `project_build_from_template(text, text)` (SECURITY DEFINER, writes `project_stages`, `project_tasks` and `project_documents`, no guard) and `audit_request_ip()` (invoker, reads request headers, PUBLIC execute). A safe anon probe with a non-existent project and template returned 204 for `project_build_from_template` (executable). `write_audit_decision` already refuses anon (401). The impact is limited: it only fills template rows for a project that has no stages. The app never calls it directly; only the `create_project_*` functions do.

**Fix:** `supabase/migrations/015_revoke_anon_execute.sql` revokes EXECUTE on all public functions from anon, removes the default, and removes `project_build_from_template` from PUBLIC and authenticated. Tested locally (T10). **Not applied to live.**

## DEC-004: Return for rework and expense reversal (2026-12-12)

From the request-to-project blueprint. `016_return_for_rework_and_expense_reversal.sql` adds a `returned` request status (comment required; the requester resubmits, which recomputes the approver role), and makes paid expenses immutable (trigger). The only way back is `reverse_project_expense` (admin, written reason of 10+ characters), which sets status `reversed`, recalculates `actual_spend` and writes a REVERSE audit row. UI: Return for rework and Resubmit on Requests; Reverse on paid expenses. Not done yet: division-level visibility, `email_outbox`, evidence-required closure. **Applied to live and deployed 2026-12-12** (remote version `20261212104600`, commit `ae2ede4`); CI and Vercel green.

## DEC-005: New request form fields (2026-12-12)

Requests now carry category, priority, needed-by date, justification and up to 10 attachments. Migration 017 enforces server-side that any type other than 'other' has amount > 0 and a justification of 20+ characters, so the rule cannot be bypassed by calling the API directly. Attachments go to the private collateral-docs bucket under requests/<year>.

## DEC-006: Organisational structure, approval tiers and acting authority (2026-12-12)

Source: `docs/org-architecture-design.md` section 10 (management decisions).

- **Approval tiers (standard rules):** 0–5,000 ZMW: Divisional Manager. 5,001–25,000 ZMW: Divisional Manager, then CEO (two different people). Over 25,000 ZMW: CEO. Stored in `approval_rules` (`rule_type = 'standard'`), not in code. Migrations 022 and 023.
- **Same person, two steps:** the second step is skipped only when one person holds both roles, and the audit comment says so. The same person can never approve both steps. A requester cannot approve their own request.
- **Acting authority:** an approver acting through an acting seat is capped at 25,000 ZMW per approval (`acting_cap` rule). Admin and CEO are exempt.
- **Alternate CEO authority:** when the CEO is the requester, the designated alternate may approve up to 50,000 ZMW (`alternate_ceo_authority` rule), bypassing the acting cap. Above 50,000 ZMW, or with no eligible approver, the request is blocked. It is never skipped or sent to Admin. Audited as `OVERRIDE`.
- **Acting seats:** fixed terms with hard end dates, at most 90 days, granted by the CEO (the Acting CEO seat is authorised by Castrol as Admin, see below). Castrol holds acting Head of Technologies, Properties and Agro from 2026-12-12 to 2027-03-12, authorised by Fridah. Migrations 019 and 020 (per-seat overlap check).
- **Admin Override (DEC-002):** unchanged. Over-budget expenditure only. It cannot approve or bypass a management request.
- **Staff and seeding:** Fridah (TRI-EMP-001) is `ceo`. Castrol (TRI-EMP-002) is `admin` and holds Business Development Manager. Seven positions are seeded; Finance Manager is vacant. Migrations 018–023 and the org seed are applied to live.

**Alternate seeded 2026-12-12:** Castrol is the designated alternate on the live `alternate_ceo_authority` rule (50,000 ZMW, active). Overlap rule confirmed: one open acting assignment per seat.

**Acting CEO (plan 2.1, seed `supabase/seeds/024_org_seed_phase2_3.sql`):** Fridah is substantive Business Operations Manager and Acting CEO from 2026-12-12 to 2027-03-12, authorised by Castrol (Admin). The CEO seat has no substantive holder. The earlier substantive CEO row is end-dated, not deleted. The CEO role is exempt from the acting cap.

**Departments (plan 3.1):** eight departments in `departments`. Supervisory orgs renamed to match (Operations to Business Operations, Properties to Estate Management, Agro to Agriculture, Finance to Financial Services). Positions linked to their department.

**Data retention:** management approved 10 years. Legal review is pending. This is not legal confirmation.

**Org chart:** `index.html` reads `v_org_chart` (commit `516b68f`); the hardcoded constants are removed.

**Still open:** Phase 3 positions, cashiers and Myziel Chilambe are not yet seeded. Acting appointments are not yet raised through the app's request flow.

## DEC-007: CEO writes to position assignments; approval authority; management panel (2026-12-13)

- **CEO write access (migration 027, applied to live and merged to `main`):** the CEO may insert, update and delete `position_assignments` through `position_assignments_ceo_write`, using `private.is_ceo()`. Admin write is unchanged. Tested as T22 (manager refused, CEO allowed).
- **Approval authority (migration 028, applied to live 2026-12-13 and merged to `main`):** approval routing follows organisational positions. Any current holder of a position flagged `is_approver` (CEO / Managing Director, Business Operations Manager, Business Development Manager, Head of Technologies, Head of Properties, Head of Agro, Financial Services Manager) can decide a manager-tier step. The CEO / Managing Director holder, and anyone with role `ceo`, decides the CEO step. `staff.role` is a fallback only where no current holder fills the step. Admin stays unrestricted. Tested as T21 and T23. A live check found no staff with role `manager`, so no one lost authority.
- **CEO visibility of management requests (migration 029, applied to live 2026-12-13):** the 006 read and insert policies on `management_requests` omitted role `ceo`, so the CEO could not see requests waiting on the CEO step. 029 adds `ceo`. Tested as T24.
- **CEO role parity with manager (migration 030, local only, not yet applied to live):** 030 adds `ceo` next to `manager` in 57 RLS policies and 9 RPCs (loans, clients, collateral, cashbook, projects, project expenses, closures, mobile money, templates, storage collateral docs, staff, audit_log, divisions). It does not add `ceo` to `admin_override_expense` (admin-only), self-approval guards, or the 028 approval routing. Tested as T25–T27. Risk accepted: the CEO can now run manager-level operations (disburse, repay, approve project spend) within the same checks a manager faces; the owner must approve this before live apply.
- **Phase 9 demo identifiers (embedded tests T28–T31, not yet in any hosted environment):** `staff_employee_no_format_check` only allows `TRI-EMP-###`, so demo staff use the reserved range `TRI-EMP-901..910`. Production numbering must stay below 900, or the range must be moved before live use.
- **Open defect D-01 (found by T30, not fixed):** `projects_write_leadership` (003) lets `loan_officer` insert/update projects, including `budget`. The blueprint requires departmental isolation, but whether loan officers should edit budgets is a business decision. T30 is left failing until the owner decides: restrict budget edits to admin/CEO/manager, or accept and update T30.
- **Management approvals panel (Phase 7, commit `d39e68c`):** the dashboard shows requests waiting on the signed-in user's step, overdue requests and recent rejections. It is a read-only view over `management_requests`, and it is subject to the existing RLS. Browser test on the live URL is pending.
- **Myziel Chilambe:** status **Pending Auth**. No `staff` row is created until his Supabase Auth login exists; the owner will create the login, then the staff record will be linked. Shareholding (20%) is kept separate from employee records.
- **Phase 10 sign-off:** a production database backup and management approval are required before sign-off. The owner accepts responsibility for both; they are not yet done.
