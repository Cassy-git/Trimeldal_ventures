# Decisions

## DEC-009: Management direction on Phase 2 recommendations R1–R4, N-01–N-10, G-01–G-07 (2026-12-13)

Source: instruction from Cassy-git (the user in this repository) on 2026-12-13: "Approve all R, N and G recommendations as the management direction. Authorise the documentation and technical preparation needed to close Phase 2, but keep production implementation and Phase 3 deployment on hold until the ten exit gates are satisfied."

**Evidence limit:** no signed management approval document exists in the repository. This record is the instruction above. Signatures and a formal signed record remain outstanding (see GATE 1 in [phase2-final-management-decisions.md](./docs/phase2-final-management-decisions.md) section 8).

**What this approves:** the recommended direction for each item, as set out in [management-decision-sheet.md](./docs/management-decision-sheet.md) and [phase2-final-management-decisions.md](./docs/phase2-final-management-decisions.md). Approval of a direction does not build, apply or deploy anything.

| Ref | Approved direction | Scope limit (still open) |
|---|---|---|
| R1 | Accept the Admin (Castrol) authorisation of the Acting CEO appointment (2026-12-12 to 2027-03-12) as meeting the DEC-006 "granted by the CEO" wording for this appointment. DEC-006 is not edited | The per-staff `signoff.review` grant (C2) is not created. Creating it is a live change, on hold |
| R2 | Sign-off conflicts go to an independent alternate | **Alternate not named.** Management must name the person |
| R3 | Admin is excluded from submitting or approving sign-off packages. Admin keeps its system privileges. The 028 engine is not changed | Engine change needs a migration, on hold |
| R4 | No CEO-role fallback for sign-off | Existing management-request fallback (028) is not changed |
| N-01 | Division display name "Trimeldal Loans", slug `financial` | None |
| N-02 | Mobile Money as an independent division, `mobile_money` | Division not created. Creation is a seed or migration, on hold. D-11 mapping still needs verification |
| N-03 | Prime Finance as a business unit under Trimeldal Loans, conditional | No seat or mapping until Prime Finance is defined |
| N-04 | Lending finance separated from corporate Finance and Administration. No seat in both | Seat design follows Phase 3 |
| N-05 | HR and Legal and Compliance as departments under Corporate | Positions created only after heads are named |
| N-06 | Database-enforced, division-scoped permissions | Build is Phase 3 work (on hold). D-13 approved wording is unchanged |
| N-07 | Temporary division access up to 30 days | A new rule, not an extension of D-10 (delegations). Build on hold |
| N-08 | Obtain legal advice and confirm statutory requirements before any non-audit retention period is set | Counsel review: O-05. No period is set. The DEC-006 10-year baseline is still subject to legal review |
| N-09 | Secure, access-controlled audit archive, compatible with D-16 indefinite retention | Archive design and build on hold |
| N-10 | Verify hosting location and Data Protection Act No. 3 of 2021 s.70 position before go-live | NOT VERIFIED. Owner with counsel |
| G-01 | Keep the Acting CEO and division-manager roles, confirmed in writing. Route items Fridah raises, or that concern her own work, to a designated alternate during the acting term | **Alternate not named.** Written confirmation not yet recorded |
| G-02 | Separation of duties for money flows: requester, approver and payer or disburser are different people | Rule adopted. Enforcement is G-03 |
| G-03 | Database enforcement of G-02, option (b). Write tests first | Tests and migration not written. Production on hold |
| G-04 | Split raising and paying between seats once cashier seats are approved | Cashier seats not yet approved |
| G-05 | Name a second approver for the affected money flows | **Second approver not named** |
| G-06 | Confirm each division-manager link as a formal appointment, or remove the text field, decided per division | **Per-division choice not yet made.** The dashboard is not evidence of an appointment |
| G-07 | Not approved. The recommendation asked management to define "Finance Officer" or drop the term, so approval of the recommendation alone settles nothing | **OPEN.** Management must decide |

**Not covered by this approval:** the eight recommended sign-off positions in [management-signoff-workflow-design.md](./docs/management-signoff-workflow-design.md) section 0. They remain PENDING MANAGEMENT APPROVAL.

**Not changed by this approval:** D-01 to D-18 wording and status. D-13 stays "None until listed" and is not database-enforced. D-16 stays "Keep audit indefinitely; remove demo before production". D-17 and D-18 stay open owner actions. D-12 stays OPEN. Migrations, application code, Supabase production, `main` and deployment are unchanged.

**Phase 2 and Phase 3 status:** Phase 2 remains OPEN. Phase 3 remains NOT AUTHORISED. Production implementation and Phase 3 deployment stay on hold until all ten exit gates in schedule section 8 are satisfied. GATE 5 (live verification), GATE 7 (rollback scripts for 031–035), GATE 8 (backup and owner sign-off) and GATE 9 and GATE 10 are not satisfied.

## DEC-008: Phase 2 target architecture, proposed configuration (2026-12-14)

Source: `docs/phase2-target-architecture.md` section 12. The owner instructed that the recommended values below be used as the **proposed target configuration** for local implementation. Management approvals are recorded in the Status column and in the approval block below the table. A recommendation not marked **APPROVED** is still a proposal. Nothing here is applied to production. Production changes wait for the owner's approval of the implementation and testing report.

**Implementation rules set by the owner:** no change to or deletion of existing production records; Spectra Reliability Hub untouched; no paid Supabase upgrade; work only in the embedded local Postgres suite; migration 030 is **not applied** (superseded by the permission model, moved to `supabase/migrations/superseded/`); thresholds stay in the database; permissions come from positions, assignments and explicit grants; approvals, delegations, appointments and sensitive admin actions are audited; automated tests are written before RLS is replaced.

| ID | Decision | Proposed configuration applied locally | Status | Outstanding approval |
|---|---|---|---|---|
| D-01 | May loan officers change project budgets? | No. Budget changes need `projects.edit_budget` (a seat grant). Enforced by the `projects` budget guard, now in migrations 031 and 034. Admin exemption removed in 035 (no bypass, pending D-06). | **APPROVED** (management, Part 4 wording): "No. `projects.edit_budget` only". Implemented locally (031, 034, 035) | None. Live check NOT VERIFIED |
| D-02 | Acting cap (25,000) and alternate CEO authority (50,000) | Values kept as seeded in `approval_rules`. | **Approved** (management, 2026-12-13): acting cap K25,000, alternate CEO K50,000. Higher amounts escalate. No splitting, no self-approval, audited, enforced in the database. | None. Amend only by management |
| D-03 | Platform role for officers | Generic `staff` platform role added to `staff_role_check` (migration 031). Authority comes only from seats and grants. | **APPROVED** (management, Part 4 wording): "Add generic `staff` role. Authority from seats". Implemented locally (031) | Live `staff_role_check` NOT VERIFIED (T23 check) |
| D-04 | Who creates or ends appointments | `org.manage_appointments`: CEO and admin. Recorded in the permission catalogue. | **APPROVED** (management, Part 4 wording): "CEO and admin". Catalogue entry only; not yet enforced by a built appointment RPC | None |
| D-05 | CEO operational rights (former migration 030) | Not granted by a role. Must be granted per permission through the CEO seat. The role-parity tests (T25–T27) are retired and replaced by seat-based tests (T32–T35). | **Approved** (management, 2026-12-13): granted per permission through the CEO seat, not by role. 030 superseded | Per-permission grants to be listed when M7 is built |
| D-06 | Does admin bypass business RLS? | Migration 035 removes the admin budget exemption (no bypass, per the recommended configuration). Break-glass seat is designed, not built. | **Approved** (management, 2026-12-13): no admin bypass of business RLS. Emergency access only through a dedicated break-glass seat or permission, requiring a reason and recorded in the append-only audit trail. Implemented by 035 (T43). Break-glass seat not yet built | Build break-glass seat in M7 |
| D-07 | Approval snapshot: seat or named person | Seat (holder checked at decision time). | **APPROVED** (management, Part 4 wording): "Seat". Build deferred to M8 | None |
| D-08 | Vacant seat in an approval route | Escalate to parent seat. | **APPROVED** (management, Part 4 wording): "Escalate to parent seat". Build deferred to M8 | None |
| D-09 | `permission_groups` | Not built. Position-level grants are used. | **APPROVED** (management, Part 4 wording): "No, unless needed". No permission groups initially | None |
| D-10 | Delegation length and scope | 30 days maximum; executive tier excluded. | **APPROVED** (management, Part 4 wording): "30 days; executive tier excluded". Build deferred to M9 | None |
| D-11 | Division and department of existing records | `positions.division_id` added as nullable, no backfill. | **APPROVED** principle (management, Part 4 wording): "Reviewed mapping file". Draft mapping and gap list in [phase2-d11-d13-registers.md](./docs/phase2-d11-d13-registers.md) Part A. Schema only (033), no backfill | **PENDING MANAGEMENT**: verify the draft mapping and resolve the missing divisions (Business Development, Finance, Mobile Money, Prime Finance) |
| D-12 | Staging project on Supabase | Not created. Local embedded Postgres is used instead. | **Open** (free plan limit of 2 projects). Management: keep local-only until the owner decides | Owner decision |
| D-13 | Cross-division access | None granted. Person grants in `staff_permissions` exist, but they have no division scope. Division-scoped enforcement is NOT implemented. | **APPROVED** (management, Part 4 wording): "None until listed". Exceptions register empty (see [phase2-d11-d13-registers.md](./docs/phase2-d11-d13-registers.md) Part B) | None. Any exception needs a named management authorisation |
| D-14 | K50,000 alternative approval rule | Unchanged from DEC-006. | **Approved** (management, 2026-12-13): confirmed as recorded in DEC-006 | None |
| D-15 | Resubmitted requests | **APPROVED** (management, Part 4 wording): "New instance". Build deferred to M8 | None |
| D-16 | Audit log and demo data retention | **APPROVED** (management, Part 4 wording): "Keep audit indefinitely; remove demo before production". Append-only (032) | Demo data removal before production (owner, via D-18). Other retention periods not set |
| D-17 | Myziel Chilambe login | Status **Pending Auth**. No staff record until the owner creates the login. | Open, owner action | Owner |
| D-18 | Phase 10 sign-off | Owner accepts responsibility for backup and approval. | Open | Owner |

**Management decisions recorded (2026-12-13), outside the D-table:**

- Loan officers may not delete projects. Delete stays admin-only (review V2).
- The `staff` platform role does not read projects. Project access comes from seats and grants (review section 7, item 6).
- T23 role value: check against the live `staff_role_check` before any live change. Not yet checked (review section 7, item 7). Repo finding (2026-12-13): migrations 020 and 031 allow `staff` but no migration uses `requester`. Live constraint NOT VERIFIED.
- Live migration history (read-only check, 2026-12-13): no remote match for local 000–035, and nine remote-only entries. Unexplained. NOT VERIFIED. See [phase2-management-closure-report.md](./docs/phase2-management-closure-report.md) section 4.

**Management approval of Part 4 recommendations (Phase 2 management decision; the instruction gives no date):** management confirmed the recommended options in Part 4 of [phase2-management-review-pack.md](./docs/phase2-management-review-pack.md), using the exact wording:

- **D-01 APPROVED:** "No. `projects.edit_budget` only."
- **D-03 APPROVED:** "Add generic `staff` role. Authority from seats." Live `staff_role_check` NOT VERIFIED.
- **D-04 APPROVED:** "CEO and admin."
- **D-07 APPROVED:** "Seat."
- **D-08 APPROVED:** "Escalate to parent seat."
- **D-09 APPROVED:** "No, unless needed." No permission groups initially.
- **D-10 APPROVED:** "30 days; executive tier excluded."
- **D-11 APPROVED (principle):** "Reviewed mapping file." The draft mapping in [phase2-d11-d13-registers.md](./docs/phase2-d11-d13-registers.md) Part A is **PENDING MANAGEMENT** verification. Business Development, Finance, Mobile Money and Prime Finance have no division row.
- **D-13 APPROVED:** "None until listed." The exceptions register is empty. **PENDING MANAGEMENT (enforcement):** the rule is not enforced by the database (register B.3). Choose (a) process rule or (b) database enforcement (recommended, not approved; register B.4).
- **D-11 mapping PENDING MANAGEMENT:** proposed Business Development and Financial Services to `corporate`, and Mobile Money Operations to a new `mobile_money` division (alternative `financial`). Prime Finance has no mapping until defined (register A.3b). No division has been created.
- **D-15 APPROVED:** "New instance."
- **D-16 APPROVED:** "Keep audit indefinitely; remove demo before production."

Owner actions, not approved by this decision: **D-17** (Myziel Chilambe login) and **D-18** (production backup and final owner sign-off). Both stay open.

Approval does not authorise Phase 3, any migration, any live change, or any deployment. The live checks listed above remain NOT VERIFIED.

**Migration 030 (CEO role parity):** not applied to any database. Moved to `supabase/migrations/superseded/030_ceo_role_parity.sql` so it stays in history but is not run. It was never applied live.

**Not done in this work (remaining for Phase 2 M7–M12):** replacing RLS on the remaining business tables, the approval snapshot tables and RPCs (M8), delegation RPCs (M9), frontend changes (M10), and the staging rehearsal (blocked by D-12).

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
