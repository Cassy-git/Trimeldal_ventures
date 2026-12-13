# Phase 2 Final Management Decision Schedule

**Company:** Trimeldal Ventures Limited
**Project:** Enterprise Management System, Phase 2
**Branch:** `org-stage-3` (baseline `6daa003`)
**Status:** FOR MANAGEMENT REVIEW. Every item below is **PENDING MANAGEMENT APPROVAL** unless it is already recorded as APPROVED in `DECISIONS.md`. The recommendations here are not decisions.

Authoritative record: [DECISIONS.md](../DECISIONS.md). Supporting analysis: [phase2-management-decision-document.md](./phase2-management-decision-document.md) (Parts A–E) and [phase2-d11-d13-registers.md](./phase2-d11-d13-registers.md).

Restrictions observed: documentation only. No migration, application code, production or live Supabase change, deployment, merge to `main`, or Phase 3 work. Phase 2 is **not** marked complete.

---

## 1. Structure and terms

The proposed structure is:

**Company → Division → Department / Business Unit → Position → Employee**

| Level | Meaning | Repository evidence |
|---|---|---|
| Company | Trimeldal Ventures Limited | No separate companies table was found in the migrations searched. Treated as a single company. |
| Division | Business line with its own budgets and approval routing | `divisions` table, seven rows (`003_company_enterprise.sql` lines 184–201). `positions.division_id` (033, nullable, no backfill) |
| Department | Functional cost centre. Independent of division | `departments`, seeded in `024_org_seed_phase2_3.sql`. Separate from division per `019_org_structure.sql` |
| Business unit | Management term. Has no table | None. Must be mapped to a division or a department before use |
| Position | Organisational seat, independent of any employee | `positions`, `position_assignments`, `position_permissions` (031) |
| Employee | A person holding a seat | `staff`, `position_assignments`. Positions do not depend on employees |

Note: supervisory orgs are grouping only. Migration 031's permission model does not read them.

---

## 2. Decision schedule

Each entry shows the issue, the repository evidence, the alternatives, the recommendation, the risks, the approver, and the status.

### N-01: Name of the Loans division

- **Issue:** The division with code `financial` is displayed as "Trimeldal Loans". The management proposal calls it "Loans".
- **Repository evidence:** `003_company_enterprise.sql` lines 184–201 (`financial`, "Trimeldal Loans"). The code `financial` is used by foreign keys and policies.
- **Alternatives:** (a) "Trimeldal Loans". (b) "Loans". (c) Rename the code (not recommended).
- **Recommended option:** **Trimeldal Loans**, display name only. Keep the code `financial`.
- **Risks and implications:** A display-name change is a data edit, not a schema change. Renaming the code would touch foreign keys and existing policies. The name must match how the business is referred to externally.
- **Approver:** Management.
- **Status:** **PENDING MANAGEMENT APPROVAL.**

### N-02: Placement of Mobile Money

- **Issue:** Mobile Money Operations exists as a department (seeds 024, 025) with three proposed seats (manager, branch supervisor, cashier). It has no division.
- **Repository evidence:** `024_org_seed_phase2_3.sql` (department); `025_org_seed_phase3_positions.sql` (proposed, inactive seats). No division row.
- **Alternatives:** (a) Department under `corporate`, no database change. (b) New independent division `mobile_money`, one row in `divisions`. (c) Map to `financial`, which would mix its budgets with lending (not recommended).
- **Recommended option:** **(b) Independent division `mobile_money`**, subject to management approval. This is the only structural addition proposed.
- **Risks and implications:** Adds an eighth division. Requires a reviewed data seed and a later backfill of positions (M6). Under option (a), the budgets would sit in `corporate` and the department would need no change. The management proposal asked for Mobile Money to be represented under Corporate. Option (a) matches that. Option (b) is the recommendation in the register. Management must choose one.
- **Approver:** Management (structural change).
- **Status:** **PENDING MANAGEMENT APPROVAL.**

### N-03: Placement of Prime Finance

- **Issue:** The proposal places Prime Finance as a business unit under Trimeldal Loans. Prime Finance is not defined in the repository.
- **Repository evidence:** Only a proposed, inactive seat "Prime Finance Manager" under department Financial Services (`025_org_seed_phase3_positions.sql`). No division, no reporting line, no definition elsewhere.
- **Alternatives:** (a) Business unit under `financial` (Trimeldal Loans), with `positions.division_id = financial` for its seats. (b) Its own division. (c) Department under `corporate`, with no division of its own.
- **Recommended option:** **Business unit under Trimeldal Loans (`financial`)**, as proposed by management. **Conditional:** management must first define Prime Finance (product, budget owner, lending or non-lending). No seat is to be mapped until that definition is recorded.
- **Risks and implications:** An undefined unit cannot be budgeted. If it is not a lending product, its budget would be mixed into Loans reporting. A seat in `financial` would sit under a department (Financial Services) that the register places under `corporate`. This is allowed but must be stated explicitly. Earlier drafts in the register (A.3b) said "do not map yet". This schedule keeps that condition.
- **Approver:** Management.
- **Status:** **PENDING MANAGEMENT APPROVAL.** Definition also PENDING MANAGEMENT.

### N-04: Finance responsibilities

- **Issue:** Two finance functions are proposed: lending finance under Loans, and Finance and Administration under Corporate. Both would hold finance authority.
- **Repository evidence:** Department "Financial Services" (`024`, renamed from Finance). Its manager seat is "Financial Services Manager" (`025`). No "Finance and Administration" unit exists in the seeds.
- **Alternatives:** (a) One finance unit per division, with lending finance in Loans and shared finance in Corporate, and no seat in both. (b) Merge the two into one unit under Corporate. (c) Put all finance under Loans.
- **Recommended option:** **Separate lending finance operations from corporate Finance and Administration.** Each finance position has exactly one division. No seat belongs to both.
- **Risks and implications:** Two units with the same name invite duplicate approval paths (D-07 approval routes by position). Name clarity is needed in the seeds. The Financial Services Manager is an approver today (DEC-007, migration 028). Its division must be set explicitly before any backfill.
- **Approver:** Management.
- **Status:** **PENDING MANAGEMENT APPROVAL.**

### N-05: HR and Legal structure

- **Issue:** Human Resources and Legal and Compliance are proposed. Neither exists in the seeds.
- **Repository evidence:** No department, division or position for either in `024`–`026` or the migrations searched.
- **Alternatives:** (a) Departments under `corporate`, each with its own positions. (b) Divisions (not recommended; they are cost and support functions). (c) Defer until management names the heads.
- **Recommended option:** **Departments under Corporate**, with positions created only after management names them.
- **Risks and implications:** New departments need new seed data. Positions with approval authority need an explicit route under D-07. No employee is to be assigned by this schedule.
- **Approver:** Management.
- **Status:** **PENDING MANAGEMENT APPROVAL.**

### N-06: D-13 permission enforcement

- **Issue:** D-13 was approved as "None until listed", but it is **not enforced by the database**. `has_permission(text)` (migration 031) checks the code and dates, not division. `staff_permissions` and `position_permissions` have no division column. No business RLS policy filters by division.
- **Repository evidence:** `031_permission_model.sql` (`has_permission`, lines ~129–151); `phase2-d11-d13-registers.md` B.3.
- **Alternatives:** (a) Keep D-13 as a process rule. The register is the only control. (b) Enforce in the database: add a division scope to grants, a division check in `has_permission`, and division-aware RLS for division-owned tables.
- **Recommended option:** **Database-enforced division-scoped permissions (option b).**
- **Risks and implications:** Under (a), a user with a covering permission can read and change records in every division. Under (b), this is a design item for M7 with its own tests, before any live change. Migrations are needed. None are created by this schedule. Table division columns must be confirmed first. The `loans`, `clients` and `collateral` tables exist (RLS policies, `DECISIONS.md` line 184), but whether they carry a division column is not verified.
- **Approver:** Management.
- **Status:** **PENDING MANAGEMENT APPROVAL.** D-13 default remains APPROVED as recorded.

### N-07: Temporary division access

- **Issue:** A maximum duration for temporary cross-division access is needed. No value is approved.
- **Repository evidence:** D-10 (APPROVED, "30 days; executive tier excluded") applies to **delegations**, not division access. `phase2-target-architecture.md` section 7.2 applies the 30-day limit to delegations only.
- **Alternatives:** (a) 30 days, as proposed. (b) Shorter, for example 7 or 14 days. (c) No temporary access (only permanent listed exceptions).
- **Recommended option:** **Maximum 30 days, subject to approval.** Recorded as a **new proposal**, not an extension of D-10.
- **Risks and implications:** Using the D-10 figure without approval would present an unapproved rule as approved. Each exception needs a start date and an end date (register B.1). Expiry must be enforced by the database (depends on N-06).
- **Approver:** Management.
- **Status:** **PENDING MANAGEMENT APPROVAL.** The 30-day value is not approved.

### N-08: Data retention

- **Issue:** Retention periods for non-audit records are not set. DEC-006 is an approved general 10-year baseline with legal review pending. No class-specific period is approved.
- **Repository evidence:** `DECISIONS.md` DEC-006 line 173: "management approved 10 years. Legal review is pending. This is not legal confirmation." D-16 is approved as "Keep audit indefinitely; remove demo before production".
- **Alternatives:** (a) Confirm the 10-year baseline for all classes. (b) Set a class period for each record class. (c) Defer until counsel reports.
- **Recommended option:** **Obtain legal advice and confirm statutory requirements** before setting any class period. The statutory references in the decision document (Part C) are secondary-source only and are **not legal confirmation**.
- **Risks and implications:** An incorrect period could delete records too early, or keep personal data longer than the law allows. Data Protection Act No. 3 of 2021 (section 70, data localisation) is NOT VERIFIED. Audit data is kept indefinitely under D-16, which is approved.
- **Approver:** Management, with counsel.
- **Status:** **PENDING MANAGEMENT APPROVAL.** Counsel review: **PENDING OWNER ACTION (O-05).**

### N-09: Audit archive

- **Issue:** Audit records are append-only (migration 032) and are kept indefinitely under D-16. No archive path exists.
- **Repository evidence:** `032_audit_accountability.sql` (append-only); D-16 wording in `DECISIONS.md`.
- **Alternatives:** (a) Secure, access-controlled archive outside the operational database. (b) Keep everything in the operational database. (c) Delete after a period (not compatible with D-16).
- **Recommended option:** **Secure, access-controlled audit archive outside the operational database.** This is compatible with D-16 (indefinite retention) and with the append-only rule (no deletion in the database).
- **Risks and implications:** An archive needs a named owner, access controls, and integrity checks. Archive copies must not weaken the append-only protection. No archive has been designed or built.
- **Approver:** Management.
- **Status:** **PENDING MANAGEMENT APPROVAL.**

### N-10 (also tracked in the decision document): Hosting location for personal data

- **Issue:** Data Protection Act No. 3 of 2021, section 70 (localisation), has not been verified against the Act or against the hosting region.
- **Recommended option:** Verify the Supabase region and the legal position before go-live.
- **Approver:** Owner with counsel.
- **Status:** **NOT VERIFIED.** PENDING OWNER ACTION.

---

## 3. Organisational structure: relationships to evaluate

**Existing divisions (verified against `supabase/migrations/003_company_enterprise.sql` lines 195–201; no division is created, renamed or removed by this schedule):**

| Slug (`divisions.id`) | Display name in schema | Evidence |
|---|---|---|
| `financial` | Trimeldal Loans | 003 line 195 |
| `investments` | Trimeldal Investments | 003 line 196 |
| `insurance` | Trimeldal Insurance | 003 line 197 |
| `technologies` | Trimeldal Technologies | 003 line 198 |
| `properties` | Trimeldal Properties | 003 line 199 |
| `agro` | Trimeldal Agro | 003 line 200 |
| `corporate` | Corporate / Head Office | 003 line 201 |

The management proposal's names "Property Management" and "Agricultural Operations" are not division names in the schema. They are compared with the existing supervisory orgs and seats below.

| Relationship | Repository evidence | Assessment and recommendation | Decision |
|---|---|---|---|
| Trimeldal Loans and Prime Finance | `financial` division (display "Trimeldal Loans"); Prime Finance Manager seat (`025_org_seed_phase3_positions.sql`, proposed) | Prime Finance is undefined. Conditional business unit under `financial` (N-03) | N-03 PENDING |
| Corporate Finance and lending finance | Department Financial Services (`024`); division `financial` | Two finance units. Separate them. No seat in both (N-04) | N-04 PENDING |
| Mobile Money Operations and Corporate | Department (`024`, `025`); no division slug `mobile_money` exists | Shown under Corporate per the proposal. Register recommends a new division (N-02) | N-02 PENDING |
| Business Development and Corporate | Department Business Development (`024`); BD Manager reports to CEO (`026`); register maps it to `corporate` | Map to `corporate`. Consistent with the proposal | Recommended; confirm with management |
| Property Management and Estate Management | Division `properties` (display "Trimeldal Properties", 003 line 199); supervisory org "Estate Management" (`024` lines 9, 14, renamed from "Properties"); "Head of Properties" seat (`028` line 17) | Same business area under two names. Management to choose the display name and the supervisory org name. No division rename without approval | Management to choose the name |
| Agricultural Operations and Agriculture | Division `agro` (display "Trimeldal Agro", 003 line 200); supervisory org "Agriculture" (`024` lines 9, 15, renamed from "Agro"); "Head of Agro" seat (`028` line 18) | Same business area under two names. Management to choose the display name and the supervisory org name. No division rename without approval | Management to choose the name |
| HR and Legal and Compliance | Not in seeds | Departments under `corporate` (N-05) | N-05 PENDING |


**Rules that stay in force:**
- Positions are independent of employees.
- No reporting line is invented here. Reporting lines in 026 are proposals only.
- No division is created, renamed or mapped without approval.
- The seven division codes are not renamed.

---

## 4. Governance decisions: preserved status

| Ref | Status | Wording (from `DECISIONS.md`) | Note |
|---|---|---|---|
| D-11 | APPROVED (principle only) | "Reviewed mapping file." | The mapping is **PENDING MANAGEMENT** verification |
| D-12 | **OPEN** | Staging project not created. Local embedded Postgres used | Owner decision (O-03). Local-only in use |
| D-13 | APPROVED (default) | "None until listed." | **Not database-enforced**. Enforcement is N-06, PENDING |
| D-16 | APPROVED | "Keep audit indefinitely; remove demo before production." | Non-audit periods are N-08, PENDING |
| DEC-006 retention | APPROVED baseline, legal review PENDING | "management approved 10 years. Legal review is pending. This is not legal confirmation." | Not a per-class period |
| D-17 | OPEN, owner action | Myziel Chilambe login | Not a management decision |
| D-18 | OPEN, owner action | Phase 10 sign-off | Not a management decision |

---

## 5. Technical closure register

| # | Blocker | Status | Required before |
|---|---|---|---|
| 1 | Live RLS policies not verified | NOT VERIFIED | Phase 3, any live change |
| 2 | Grants and SECURITY DEFINER functions not verified | NOT VERIFIED | Phase 3, any live change |
| 3 | Audit triggers not verified | NOT VERIFIED | Phase 3 |
| 4 | `staff_role_check` not verified (T23) | NOT VERIFIED | Any live change |
| 5 | Remote migration history not verified (nine remote-only entries; 028 undocumented in the remote list) | NOT VERIFIED | Phase 3 |
| 6 | Rollback scripts for migrations 031–035 missing | BLOCKED (no scripts exist) | Any deployment |
| 7 | Production backup evidence and owner sign-off | PENDING OWNER ACTION (D-18) | Any production change |

No live check has been run in this pass. Any live check must be read-only and approved first. `supabase db dump` is not to be used again without a safer method (O-04).

---

## 6. Consistency findings (documents to align)

| # | Finding | Documents | Action in this pass |
|---|---|---|---|
| F-1 | "Nothing has been merged into `main`" is stated for Phase 2, but `main` already contains migrations 027–029 (commits `85927d4`, `4d33a6c`) and DEC-007 says 028 was applied live and merged | `phase2-target-architecture.md` line 14; `phase2-management-review-pack.md` line 5; `phase2-management-closure-report.md` line 5 | Qualified to "migrations 031–035" |
| F-2 | 30-day limit is cited for temporary division access, but D-10 covers delegations only | `phase2-final-management-decisions.md` (N-07); `phase2-target-architecture.md` 7.2 | N-07 shown as a new proposal |
| F-3 | DEC-008 heading dated 2026-12-14; approvals in the same file are dated 2026-12-13 | `DECISIONS.md` line 3 | **Flagged, not changed**. `DECISIONS.md` is the approval record |
| F-4 | `docs/org-architecture-design.md` line 16 states "10 years minimum" for approval records as a rule | `docs/org-architecture-design.md` (not in the Phase 2 review list) | **Flagged, not changed**. Management to say whether it is superseded by DEC-006 and D-16 |
| F-5 | Prime Finance: management proposal (business unit under Loans) differs from the register's "do not map yet" | `phase2-d11-d13-registers.md` A.3b | Shown as conditional (N-03) |
| F-6 | Audit archive wording differs: "secure, access-controlled archive" (proposal) and "archive outside the database" (decision document) | N-09 | Combined. Both are compatible |

---

## 7. Summary: what requires approval

**Pending management approval (decisions):** N-01 to N-09 (and N-10 for the owner with counsel).

**Pending owner action (not management decisions):**
- **O-01 / D-17:** Myziel Chilambe's login and onboarding.
- **O-02 / D-18:** Production backup and final owner sign-off.
- **O-03 / D-12:** Staging decision (OPEN; local-only in use).
- **O-04:** Live read-only verification, by a safer method than `supabase db dump`.
- **O-05:** Counsel review of retention periods and the Data Protection Act section 70 position.

**Already approved (not re-opened here):** D-01 to D-10, D-13 (default), D-14, D-15, D-16, the DEC-006 retention baseline (legal review pending), and the D-11 principle. Their wording is in `DECISIONS.md`.

**Not approved and not implied by this schedule:** Phase 3, any migration, any live change, any deployment, and any merge to `main`.

**Phase 2 status:** NOT READY FOR FINAL SIGN-OFF until N-01 to N-09 are decided and the technical blockers in section 5 are closed or formally accepted.
