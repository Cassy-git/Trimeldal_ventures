# Phase 2 Final Management Decision Schedule

**Company:** Trimeldal Ventures Limited
**Project:** Enterprise Management System, Phase 2
**Branch:** `org-stage-3` (baseline `6daa003`)
**Status (updated 2026-12-13):** the recommended direction for R1–R4, N-01 to N-10 and G-01 to G-06 is approved as management direction, recorded in `DECISIONS.md` DEC-009, with the scope limits stated there. G-07 is not approved. The per-item status lines in sections 2 and 3c below are the status at the time of drafting and are superseded by DEC-009. Approval does not authorise production implementation or Phase 3.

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

**Display names:** the management dashboard uses the same seven names as the schema, character for character. No division is duplicated, renamed or added by this schedule.

**Current division managers (operational assignments, not formal appointments):**

| Division (`divisions.id`) | Manager per management dashboard | Matches seed (`003` manager_name) | Formal appointment evidence in `DECISIONS.md` | Assessment |
|---|---|---|---|---|
| Corporate / Head Office (`corporate`) | Castrol Chilambe | Yes (003 line 201) | Castrol is Admin and BD Manager (line 165); the Corporate division manager is not stated | Operational assignment only. Not an approved appointment |
| Trimeldal Agro (`agro`) | Castrol Chilambe | Yes (003 line 200) | Castrol holds acting Head of Agro, 2026-12-12 to 2027-03-12 (line 163) | Acting seat recorded. Division manager link not approved |
| Trimeldal Insurance (`insurance`) | Fridah Chishimba | Yes (003 line 197) | None found | Operational assignment only. No approval record |
| Trimeldal Investments (`investments`) | Castrol Chilambe | Yes (003 line 196) | None found | Operational assignment only. No approval record |
| Trimeldal Loans (`financial`) | Fridah Chishimba | Yes (003 line 195) | Fridah is substantive Business Operations Manager and Acting CEO (line 169) | Operational assignment only. No approval record. Possible overlap with the Acting CEO role. Management to confirm |
| Trimeldal Properties (`properties`) | Castrol Chilambe | Yes (003 line 199) | Castrol holds acting Head of Properties (line 163) | Acting seat recorded. Division manager link not approved |
| Trimeldal Technologies (`technologies`) | Castrol Chilambe | Yes (003 line 198) | Castrol holds acting Head of Technologies (line 163) | Acting seat recorded. Division manager link not approved |

Rules for this table:
- The `manager_name` column is free text in the seed. It is not a position, a seat or an approval. The approval route under D-07 uses seats, not this field.
- Only the acting seats in `DECISIONS.md` lines 163 and 169 are recorded appointments. Each is still subject to the approval the document records. None of the division-manager assignments above is a formal appointment.
- Fridah Chishimba is recorded as both Acting CEO and manager of two divisions (Loans, Insurance). Management should confirm whether this is intended before any seat is linked to a division.
- No seat, reporting line or division record has been changed to match the dashboard.

**Dashboard financial figures (reported, not verified):**

The management dashboard currently shows:
- Trimeldal Loans actual income: K440.
- Corporate / Head Office project budget: K1,500.
- Trimeldal Loans project budget: K4,000.
- Trimeldal Technologies financial and project figures: blank.

These are dashboard figures. They are not evidence of approved annual budgets, not audited financial results, and not verified against the database in this review. Budgets remain subject to D-01 and the approval process.

**Relationship assessment (organisational structure):**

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

### 3c. Governance review: roles, separation of duties and controls

**Status:** every recommendation below is **PENDING MANAGEMENT APPROVAL**. Nothing here changes an approved decision in `DECISIONS.md`. Code evidence comes from the migrations. Live behaviour is **NOT VERIFIED**.

**1. Current operational assignments (not formal appointments)**
- **Fridah Chishimba:** Acting CEO from 2026-12-12 to 2027-03-12, authorised by Castrol as Admin (`DECISIONS.md` line 169). Substantive Business Operations Manager (line 169). Dashboard manager of Trimeldal Loans and Trimeldal Insurance. The division-manager links have no approval record. This is a dual responsibility that management must confirm in writing.
- **Castrol Chilambe:** Admin and BD Manager (line 165). Designated alternate CEO (line 167). Acting Head of Agro, Properties and Technologies (line 163). Dashboard manager of Corporate, Investments, Technologies, Properties and Agro. Castrol is therefore the most concentrated holder of approval routes.
- Acting appointments are fixed-term, with a hard end date of at most 90 days, and never self-authorised (`supabase/migrations/019_org_structure.sql` line 86). The division-manager links are a different matter: they are text in `divisions.manager_name` and are not appointments.

**2. What exists in the repository**

| Function | Role or seat in repository | Status |
|---|---|---|
| Acting CEO | `ceo` role (031 line 11); acting seat (019, 020, seed 024) | Fridah, acting (line 169) |
| Business Operations Manager | Named in reporting lines (`026` line 6); seat not separately confirmed in the seeds | Fridah, substantive (line 169) |
| Division manager | `divisions.manager_name` (text, 003 line 187) | Dashboard only. No seat |
| Finance Officer | **No role and no seat** in the migrations or seeds | Not defined. Management to define or drop the term |
| Loan Officer | `loan_officer` role (031 line 11). No seat in the seeds | Role only |
| Cashier | `cashier` role. Cashier seats proposed and inactive (`025` lines 30, 32) | Role active. Seats proposed |
| Approval authority | Approval rules and seats (`028`; D-07 seat-based) | Approved principle (D-07) |

**3. Self-approval and separation of duties: what the code enforces**

| Control | Where in the code | Enforced | Gap |
|---|---|---|---|
| Requester cannot approve or reject own management request | `006` line 148; `011` line 124; `016` line 39; `023` line 142; `028` line 92 | Yes | None found. Live NOT VERIFIED |
| Requester cannot approve own expenditure | `011` lines 174, 225 | Yes | None found. Live NOT VERIFIED |
| Requester cannot record payment of own expenditure | `mark_project_expense_paid`, latest definition `011` lines 255–279. Role check `admin`, `manager`, `cashier` only | **No** | Gap. Requester check missing. A cashier or manager who raised an expenditure can record its payment once someone else approves it. Cashiers can raise expenditure (`007` RLS, lines 634–637) |
| Disbursing a loan is separate from applying for and approving it | `disburse_loan`, only definition `002` lines 294–345. Role check `admin`, `manager`, `cashier` only. Status check allows `draft`, `submitted`, `assessed` and `approved` | **No** | Gap. No approval step is required before disbursement. No check against who originated the loan. A single cashier or manager can disburse from `draft` |

Both gaps are in the code as it stands. They are not claimed as live behaviour. They are not covered by the wording of D-02 ("no self-approval, ... enforced in the database"), which covers approval rules; management should confirm that D-02 is read this way.

**4. Recommended controls (all PENDING MANAGEMENT APPROVAL)**

| Ref | Recommendation | Options | Recommended | Approver |
|---|---|---|---|---|
| G-01 | Dual role of the Acting CEO and division manager (Loans, Insurance) | (a) Keep both, confirmed in writing. (b) Name a separate approver for Loans and Insurance items that Fridah raises or that concern her own work | (a) and (b) together: confirm in writing, and during the acting term, route items Fridah raises to the designated alternate | Management |
| G-02 | Separation of duties for money flows: requester, approver and payer or disburser must be three different people | Adopt as a rule, or keep the current partial rules | Adopt as a rule for expenditure and loans | Management |
| G-03 | Database enforcement of G-02 | (a) Process rule only. (b) New migration: requester-not-payer check in `mark_project_expense_paid`; approved-status and originator-not-disburser checks in `disburse_loan` | (b), with tests written first. Not implemented in this review | Management, then owner (new migration) |
| G-04 | Cashier role combines raising, paying and disbursing | (a) Keep. (b) Split raising and paying between seats | (b), once cashier seats are approved | Management |
| G-05 | Concentration: Castrol holds admin, alternate CEO, BD Manager, three acting heads and five division-manager links | (a) Accept, with audit review. (b) Name a second approver for the affected money flows | (b), or document (a) with a named reviewer | Management |
| G-06 | Division-manager links | (a) Confirm each as a formal appointment. (b) Remove the text field and use seats only | (a) or (b), decided per division. The dashboard is not evidence of an appointment | Management |
| G-07 | Define "Finance Officer" | (a) Define as a seat. (b) Drop the term | Management decision. No seat is proposed here | Management |

No delegation rule is proposed beyond the approved D-10 (30 days, executive tier excluded) and N-07 (temporary division access, pending).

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
| 8 | Separation-of-duties gaps in `disburse_loan` (002) and `mark_project_expense_paid` (011), see 3c | Code gap, NOT VERIFIED live; fix needs a new migration (G-03) | Any fix; not before Phase 2 approval |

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
| F-7 | "Finance Officer" is used in the review scope but does not exist as a role or seat | Section 3c, G-07 | Flagged. Management to define or drop the term |
| F-8 | Loan disbursement and expense payment have no requester or originator check, although D-02 says "no self-approval ... enforced in the database" for approval rules | Section 3c, G-02, G-03; `002` lines 294–345; `011` lines 255–279 | Flagged, not changed. Management to confirm how D-02 is read |

---

## 7. Summary: what requires approval

**Approved as management direction (DEC-009, 2026-12-13):** R1–R4, N-01 to N-10 and G-01 to G-06, each with the scope limit recorded in DEC-009.

**Still open after DEC-009:**
- R2 and G-01: name the independent alternate.
- G-05: name the second approver for money flows.
- G-06: choose, per division, between a formal appointment and removing the text field.
- G-07: define "Finance Officer" or drop the term.
- The eight sign-off positions in the design document, section 0: not in the approval instruction.
- N-02: creation of the `mobile_money` division, and verification of the D-11 mapping.
- N-03: Prime Finance definition, before any seat or mapping.
- N-08 and N-10: counsel review and hosting verification (owner).

**Pending owner action (not management decisions):**
- **O-01 / D-17:** Myziel Chilambe's login and onboarding.
- **O-02 / D-18:** Production backup and final owner sign-off.
- **O-03 / D-12:** Staging decision (OPEN; local-only in use).
- **O-04:** Live read-only verification, by a safer method than `supabase db dump`.
- **O-05:** Counsel review of retention periods and the Data Protection Act section 70 position.

**Already approved (not re-opened here):** D-01 to D-10, D-13 (default), D-14, D-15, D-16, the DEC-006 retention baseline (legal review pending), and the D-11 principle. Their wording is in `DECISIONS.md`.

**Not approved and not implied by this schedule:** Phase 3, any migration, any live change, any deployment, and any merge to `main`.

**Phase 2 status:** NOT READY FOR FINAL SIGN-OFF until N-01 to N-10 and G-01 to G-07 are decided and the technical blockers in section 5 are closed or formally accepted.

---

## 8. Phase 2 Exit Gates and Phase 3 Entry Criteria

This is the single authoritative exit-gate schedule. [phase3-readiness-assessment.md](./phase3-readiness-assessment.md) section 9 and [phase2-management-closure-report.md](./phase2-management-closure-report.md) section 5 are status views that must agree with it.

**Item-to-gate mapping** (where each open item is decided):

| Gate | Related items |
|---|---|
| GATE 1 | N-01, N-04, N-07, N-08, N-09, N-10 |
| GATE 2 | N-02, N-03, N-05, G-01, G-06, G-07 |
| GATE 3 | G-02, G-04, G-05 |
| GATE 4 | N-06 |
| GATE 5 | Technical blockers 1 to 5 (section 5) |
| GATE 6 | G-03; blocker 8 (section 5) |
| GATE 7 | Blocker 6: rollback scripts for 031–035, and blocker 5 (section 5) |
| GATE 8 | Blocker 7 and D-18 (owner) |
| GATE 9 | Phase 3 plan in [phase3-readiness-assessment.md](./phase3-readiness-assessment.md) |
| GATE 10 | Written management authorisation |

**Gate status and evidence** (as at 2026-12-13):

| Gate | Requirement | Evidence required | Status |
|---|---|---|---|
| GATE 1 | Management decisions approved | Signed-off decisions in `DECISIONS.md` | **Partly met.** Recorded in DEC-009 from the instruction. No signed document exists. Risk owner must accept this as evidence |
| GATE 2 | Organisational structure approved | Confirmed divisions, departments, positions and reporting lines | **Partly met.** Structure approved (N-01 to N-05). Open: D-11 mapping verification, `mobile_money` not created, Prime Finance undefined, G-06 per-division choice, alternate and second approver not named |
| GATE 3 | Approval and separation-of-duties design approved | Approved authority matrix and self-approval controls | **Partly met.** R1–R4 and G-02 approved. The eight design positions are not approved. Alternate names outstanding |
| GATE 4 | D-13 permission architecture resolved | Approved division-scoped permission design | **Partly met.** N-06 approved as direction. The design is not yet written as an approved specification |
| GATE 5 | Technical security review completed | Verified RLS, grants, SECURITY DEFINER functions and audit triggers | **Not met.** Live checks are NOT VERIFIED. Requires explicit authorisation (O-04) |
| GATE 6 | Loan and expense control gaps addressed in the implementation plan | Approved remediation specifications and tests | **Not met.** G-03 tests exist locally (`supabase/tests/run-031-035-rollback-g03.js`, untracked): 2 PASS (E3, L2), 4 expected FAIL (E1, E2, L1, L3) that document the open gaps. No remediation specification exists yet. Tests must not be weakened to pass |
| GATE 7 | Migration safety established | Rollback scripts, migration validation and recovery plan | **Partly met.** Local rollback scripts for 031–035 exist in `supabase/rollback/` (untracked). In an embedded PostgreSQL copy they apply in reverse order, the data-loss guards refuse without confirmation, and a reapply round trip passes. Outstanding: no live or remote migration-history verification (blocker 5), no approved recovery plan, and no validation against production |
| GATE 8 | Backup and recovery readiness confirmed | Verified backup evidence and owner sign-off | **Not met.** D-18 is an owner action |
| GATE 9 | Phase 3 implementation plan approved | Sequenced implementation plan, test strategy and deployment controls | **Not met.** Plan not yet approved |
| GATE 10 | Formal Phase 3 authorisation | Explicit management approval recorded in `DECISIONS.md` | **Not met.** Phase 3 NOT AUTHORISED |

**Exit-gate rules:**
1. All gates must be satisfied before Phase 2 can be formally closed.
2. Recommendations must not be treated as approved decisions.
3. A technical item cannot be marked verified without supporting evidence.
4. Any exception must have documented management approval, justification, risk owner and mitigation.
5. Passing the exit gates does not automatically authorise production deployment.
6. Phase 3 implementation requires explicit management authorisation.

**Current position: Phase 2 remains OPEN. Phase 3 implementation is NOT AUTHORISED.**

Detailed entry and exit criteria per Phase 3 stage are in [phase3-readiness-assessment.md](./phase3-readiness-assessment.md).
