# Phase 2 Management Decision Document

**Company:** Trimeldal Ventures Limited
**Project:** Enterprise Management System, Phase 2 (target architecture and management approval)
**Branch:** `org-stage-3` (baseline commit `4c86d7d`; consistency review applied in the commit that follows it)
**Status:** FOR MANAGEMENT REVIEW. Nothing in this document is approved unless it appears as APPROVED in `DECISIONS.md`.

**Status labels used:** APPROVED, COMPLETED, PENDING MANAGEMENT, PENDING OWNER ACTION, NOT VERIFIED, BLOCKED.

**Final decision schedule (N-01 to N-09, all PENDING MANAGEMENT APPROVAL):** see [phase2-final-management-decisions.md](./phase2-final-management-decisions.md).

**Restrictions observed:** No migrations were created or changed. No application code was changed. No production or live Supabase change was made. No deployment, merge to `main`, or Phase 3 work. The Spectra Reliability Hub project was not touched. The last live migration-list attempt targeted the local stack, which is not running, so no live query was made in this pass.

---

## Part A: D-11 Organisational Mapping

### A.1 Proposed structure under review

| # | Proposed division | Proposed units |
|---|---|---|
| 1 | Loans | Finance |
| 2 | Investments | Investment Management |
| 3 | Insurance | Insurance Operations |
| 4 | Technologies | Technology |
| 5 | Properties | Property Management |
| 6 | Agro | Agricultural Operations |
| 7 | Corporate | Business Development; Finance and Administration; Human Resources; Legal and Compliance; Mobile Money Operations |

### A.2 Existing database state (repository evidence)

- **Divisions** are defined in `supabase/migrations/003_company_enterprise.sql` (lines 184–201). Their codes are `financial` (display name "Trimeldal Loans"), `investments`, `insurance`, `technologies`, `properties`, `agro`, and `corporate` ("Corporate / Head Office"). That is seven divisions.
- **Departments** are seeded in `supabase/seeds/024_org_seed_phase2_3.sql`. They include Financial Services, Insurance, and Mobile Money Operations.
- **Supervisory orgs** are renamed in 024: `Properties` becomes `Estate Management` and `Agro` becomes `Agriculture`.
- **Migration 025** adds Insurance and Mobile Money Operations orgs and proposed positions, including **Prime Finance Manager** under Financial Services. It also renames "Finance Manager" to "Financial Services Manager".
- **Migration 026** holds proposed reporting lines (data only).
- **Positions** have a nullable `division_id` (migration 033). Nothing has been applied live, so the live state is NOT VERIFIED.

### A.3 Evaluation: where the proposal fits and where it conflicts

| Proposed item | Existing code or seed | Assessment | Conflict or action |
|---|---|---|---|
| Loans → Finance | Division `financial`, display "Trimeldal Loans" | Same division under a different label | **Naming conflict.** Management must choose the display name. The code `financial` should stay unchanged. |
| Investments → Investment Management | Division `investments` | Fits. The unit name is new. | Confirm the unit name. Not a conflict. |
| Insurance → Insurance Operations | Division `insurance`; seed department "Insurance" | Fits. | Confirm the unit name. |
| Technologies → Technology | Division `technologies` | Fits. | Confirm the unit name. |
| Properties → Property Management | Division `properties`; seed supervisory org "Estate Management" | Division matches. The seed name differs. | **Naming conflict.** Choose one name and align the seed, or record the alias. |
| Agro → Agricultural Operations | Division `agro`; seed supervisory org "Agriculture" | Division matches. The seed name differs. | **Naming conflict.** As above. |
| Corporate → Business Development | Register (A.3b) maps it to `corporate` | Fits the register recommendation. | Not a conflict. |
| Corporate → Finance and Administration | Not in seeds. Financial Services is a department elsewhere. | **Overlaps with Loans → Finance** and with seed "Financial Services". | **Conflict.** Two "Finance" units under two divisions. Management must say whether this is a department under Corporate or a separate function. |
| Corporate → Human Resources | Not in seeds | New unit. | Missing from seeds. Needs confirmation and positions. |
| Corporate → Legal and Compliance | Not in seeds | New unit. | Missing from seeds. Needs confirmation and positions. |
| Corporate → Mobile Money Operations | Seed department "Mobile Money Operations" (024, 025). The register (A.3b) recommends a new `mobile_money` division. | **Conflict.** The register recommends a separate division. The proposal places it as a unit under Corporate. | Management must choose: (a) department under `corporate`, or (b) new `mobile_money` division (the register's recommendation). |
| Prime Finance | Position "Prime Finance Manager" under Financial Services (025). No division mapping. | **Unmapped.** Prime Finance is not in the proposal at all. | Management must define Prime Finance as a division, department, or business unit, and assign it a division. |

### A.3d Every proposed unit compared with the seeds and the register

Seed sources: 024 (departments and renamed supervisory orgs), 025 (Insurance and Mobile Money orgs, proposed positions), 026 (reporting lines). Live application of 024–026 is recorded as done in `DEC-006` but was not verified in this review (NOT VERIFIED).

| Proposed unit (as submitted) | Division in repo | Seed department / org | Seed positions | Register position | Result |
|---|---|---|---|---|---|
| Finance (under Loans) | `financial` | Financial Services (renamed from Finance, 024) | Financial Services Manager (existing; reports to Business Operations Manager); Finance Cashier and Prime Finance Manager (proposed, inactive) | `corporate` (A.3b). Name match to `financial` rejected | **CONFLICT.** Proposal puts it under Loans; register and seeds treat it as shared function. Management must decide (N-04) |
| Investment Management | `investments` | None | None | Not addressed | **MISSING** from seeds. Needs a department and positions if approved |
| Insurance Operations | `insurance` | Insurance (024; org in 025) | Insurance Manager, Insurance Officer (proposed, inactive) | `insurance` | Name differs. Align the unit name with the seed department |
| Technology | `technologies` | Technology (024) | Head of Technologies (existing); Technology Officer (proposed) | `technologies` | Matches |
| Property Management | `properties` | Estate Management (renamed from Properties, 024); Head of Properties (existing) | None additional | `properties` | Name differs. Choose one name (N-01 style decision) |
| Agricultural Operations | `agro` | Agriculture (renamed from Agro, 024); Head of Agro (existing) | None additional | `agro` | Name differs. Choose one name |
| Business Development | `corporate` | Business Development (024); Business Development Manager (existing) | BD Manager | `corporate` | Matches register. Consistent with proposal (under Corporate) |
| Finance and Administration | `corporate` (proposed) | No seed. Closest is Financial Services | None | Not addressed | **NOT IN SEEDS.** Overlaps with Financial Services |
| Human Resources | `corporate` (proposed) | None | None | Not addressed | **NOT IN SEEDS.** New department and positions needed |
| Legal and Compliance | `corporate` (proposed) | None | None | Not addressed | **NOT IN SEEDS.** New department and positions needed |
| Mobile Money Operations | Proposal: under `corporate`. Register: new `mobile_money` division | Mobile Money Operations (024, 025) | Manager, Branch Supervisor, Mobile Money Cashier (proposed, inactive) | New division (A.3b) | **CONFLICT on placement.** Represented under Corporate in the proposal, as requested. Management must choose (N-02) |

**Seed units not in the proposal:** Business Operations (department, 024; Business Operations Manager, existing) and the Executive Office (CEO seat). Neither is in the proposed seven. Both must be placed (register A.4 recommends `corporate` for the Business Operations Manager). Management must confirm.

**Proposed units with no seed:** Investment Management, Finance and Administration, Human Resources, and Legal and Compliance. Nothing is created until management approves the structure.

### A.3e Prime Finance evaluated as a business unit under Loans

- **Repository state:** Prime Finance is not defined. The only trace is the seat title "Prime Finance Manager" in department Financial Services (025, proposed, inactive, no reporting line, no division).
- **Option: business unit under Loans (`financial`).** Division-level placement is possible: set `positions.division_id` to `financial`. The department stays Financial Services, because department and division are separate (migration 019).
- **Benefits:** lending-related budgets stay in `division_budgets` for `financial`. No new division is needed.
- **Risks:**
  1. Prime Finance is undefined. If it is not a lending product, its budget would be mixed into Loans reporting.
  2. The register recommends the Financial Services department under `corporate`. A Prime Finance seat under `financial` would then sit in a different division from its department default. This is allowed, but it must be explicit.
  3. Two "Finance" units (A.3f) could be confused.
- **Assessment:** feasible only if management defines Prime Finance as a Loans product and confirms its budget and seat ownership.
- **Status:** PENDING MANAGEMENT (N-03). Not approved. No seat or division created.

### A.3f Loans Finance versus Finance and Administration under Corporate

| Aspect | Finance within Loans (`financial`) | Finance and Administration (`corporate`) |
|---|---|---|
| Purpose | Lending finance: loan ledgers, lending budgets, collections | Shared finance and administration: overhead budgets, payables, general administration |
| Division | `financial` (Trimeldal Loans) | `corporate` (Corporate / Head Office) |
| Seed | None specific. Financial Services department is a cost centre | None. Closest is the Financial Services department |
| Budget | `division_budgets` for `financial` | `division_budgets` for `corporate` |
| Approval authority | Seats in `financial` only | Seats in `corporate` only |

**Recommendation (not approved):** keep two distinct units with distinct names. No seat should belong to both. Each finance position must have one explicit division. Management must confirm (N-04).

### A.4 Implications

1. **Structure changes need seed changes.** Renaming supervisory orgs or adding units means new or amended seed data. Seeds 024–026 have not been applied live, so they are NOT VERIFIED on the live project.
2. **Two finance units** (Loans → Finance and Corporate → Finance and Administration) risk duplicate authority paths. Under D-07 (approval routes by position), each finance position needs a single, unambiguous division.
3. **Division count.** The register and D-11 principle keep the seven existing divisions, plus a possible eighth (`mobile_money`) if management selects option (b). Any eighth division is a structural change and must be justified and approved.
4. **Positions stay independent of employees** (D-11 principle). Nothing in this part assigns a person to a position.
5. **No reporting lines are invented here.** Reporting lines in migration 026 are proposals only.

### A.5 Recommendation for management (not approved)

1. Keep the seven existing division codes. Do not rename codes. Use display names only.
2. Use "Trimeldal Loans" or "Loans" as the display name for `financial`. Management to choose.
3. Make "Estate Management" the unit name under `properties` and "Agriculture" or "Agricultural Operations" the unit name under `agro`. Management to choose one name for each and align seeds.
4. Place Business Development, Business Operations, Finance and Administration, Human Resources, and Legal and Compliance as **departments under `corporate`**. Finance and Administration is either a new department or an alias of the seeded Financial Services department. Management must choose. Human Resources and Legal and Compliance need new departments and positions. Do not create them as divisions.
5. Mobile Money Operations is represented under Corporate in the submitted proposal. The register (A.3b) recommends a new `mobile_money` division instead. Option (b) remains the recommendation, for consistency with the register. If management chooses option (a), it stays a department under `corporate`, and no database change is needed. This is a structural change and needs explicit approval.
6. Prime Finance: evaluated in A.3e as a business unit under Loans. Map it only after management defines it. Do not guess.
7. Human Resources and Legal and Compliance need seed positions before they can hold authority. Management to confirm.

**Status:** PENDING MANAGEMENT (D-11 principle APPROVED; the structure in this section is not approved).

---

## Part B: D-13 Division Access Enforcement (Design Only, Not Implemented)

### B.1 Current state (repository evidence)

- Migration 031 `has_permission(p_code text)` checks the permission code and dates. It does **not** check division (~lines 129–151).
- `staff_permissions` and `position_permissions` have **no scope or division column**.
- Business RLS in migration 003 (~lines 45–86, 346–366) filters by `division_id` only where the table has that column. Tables with `division_id`: `division_budgets`, `company_transactions`, `assets_liabilities`, `projects`, `management_requests` (nullable, "null = all divisions"), and `positions` (033, nullable).
- **Conclusion:** division-scoped access is **not enforced in the database**. The earlier claim that it was tested was wrong and has been corrected in `0dc6d32`.

### B.2 Design

**Division-scoped permissions**
- Add `division_id` (nullable, FK to `divisions`) to `position_permissions` and `staff_permissions`. A null value means the grant is company-wide, which must be restricted to the admin and CEO roles.
- `has_permission(p_code, p_division_id)` returns true only if an active seat or person grant matches the code, the date range, **and** the division (or is company-wide).

**Cross-division authorisation (default: none)**
- Per D-13 (APPROVED, recorded as "None until listed"), no cross-division access is granted unless it is listed in the exceptions register (register Part B). The enforcement choice (N-06) is PENDING MANAGEMENT. Until it is decided, the rule is a process rule only.
- Exceptions are recorded as a row in a new `division_access_exceptions` table, with `granted_by`, `reason`, `division_id`, `permission_code`, `starts_at`, and `ends_at`. Only a CEO-level holder may grant one. This is a design choice, not approved.

**Temporary access and expiry**
- Each exception has a mandatory `ends_at` (maximum duration set by management; value NOT SET).
- A scheduled or query-time check ignores expired rows. Query-time is preferred so that no job is needed.

**Audit logging**
- Create, change, and revoke events on grants and exceptions are written to the existing append-only audit log (migration 032) with actor, time, and reason.
- Every use of an exception is logged in the audit table with the actor's division and the target division.

**RLS integration**
- Replace `using (true)`-style and role-only policies on division-scoped tables (`projects`, `division_budgets`, `company_transactions`, `assets_liabilities`, `management_requests`) with policies that call `has_permission(code, division_id)`.
- Migration 034 (V1–V4) and migration 035 (V5–V8) must be re-tested after any change, because they depend on the same helpers.

**Administrative overrides**
- Per D-06 (APPROVED), there is no admin RLS bypass for business data.
- Break-glass access requires a documented reason, an audit row, and a time limit. Its design is part of this item and is NOT approved.

### B.3 Options for management

| Option | Description | Assessment |
|---|---|---|
| (a) Process rule only | Staff are told not to act outside their division. No database enforcement. | Weak. Contradicts the security posture approved in D-06. Not recommended. |
| (b) Database enforcement | Division scope on grants and RLS as above. | **Recommended.** Requires a new migration (not created in this pass). |

**Status:** PENDING MANAGEMENT (choice between (a) and (b)). Design only. Nothing implemented.

---

## Part C: D-16 Retention

**Important:** All periods below come from secondary sources, not from the primary legislation. Qualified Zambian counsel must confirm every period before adoption. Items marked NOT VERIFIED must not be relied on.

Two approved baselines already exist and are quoted here as recorded:

- **D-16 (APPROVED):** "Keep audit indefinitely; remove demo before production."
- **DEC-006 (approved, legal review pending):** "management approved 10 years. Legal review is pending. This is not legal confirmation." This is a general data-retention baseline. No class-specific period has been approved.

The statutory references below are secondary-source only. They are NOT legal confirmation and are kept separate from the approved baselines and the proposed internal policies. An earlier draft proposed 10 years for audit records. That conflicted with D-16 and has been removed.

### C.1 Retention by record class

| Record class | Examples in this system | Approved baseline | Statutory reference (secondary source; counsel to confirm) | Proposed internal policy | Status |
|---|---|---|---|---|---|
| Audit records | Audit log rows, grant change history (migration 032) | D-16: keep indefinitely, append-only | None confirmed | Keep indefinitely. Archive, never delete (N-09) | APPROVED (D-16). Archive path PENDING |
| Financial records | Company transactions, budgets, asset and liability records, loan ledgers | DEC-006: 10 years (general baseline) | Companies Act 2017 s.30: 10 years (secondary). ZRA: 6 years for tax records; transfer pricing records 10 years (secondary) | Confirm 10 years for financial records after legal review, or set a longer period for tax records | DEC-006 baseline APPROVED, legal review PENDING. Class period PENDING MANAGEMENT and counsel |
| Customer and AML records | Client identity and transaction records | DEC-006: 10 years (general baseline) | FIC Act 2010 as amended: 10 years (secondary). Applies only if the company is a reporting entity | Confirm applicability first | NOT VERIFIED (applicability). Counsel to confirm |
| Employee records | Staff, positions, appointment and seat history | DEC-006: 10 years (general baseline). No employee-specific period approved | Employment Code Act No. 3 of 2019: 6 years after employment ends (one secondary source; not confirmed against the Act) | Management to choose whether the employee period differs from 10 years | PENDING MANAGEMENT and counsel |
| Operational records | Projects, management requests, approval history | DEC-006: 10 years (general baseline) | No specific statute identified | Confirm 10 years or set a class period | PENDING MANAGEMENT |
| Demo data | Demo employees and records | D-16: remove before production | Not applicable | Owner action under D-18 | APPROVED (D-16). PENDING OWNER ACTION |

### C.2 Personal data and data protection

- Data Protection Act No. 3 of 2021, s.51 (secondary source): keep personal data only as long as needed for the purpose. Secondary sources conflict on whether a minimum period applies. Counsel to confirm.
- Data Protection Act s.70 (secondary source): personal data, and sensitive data, must be stored in Zambia. **Whether the current Supabase region complies is NOT VERIFIED.** This may require a hosting decision before go-live.

### C.3 Deletion and conflict with append-only audit

- Migration 032 makes the audit log append-only. Retention must therefore define an archival path, not deletion inside the database. Management must approve this approach.

**Status:** PENDING MANAGEMENT. Retention periods are recommendations only. Counsel confirmation is required.

---

## Part D: Technical Closure Verification

Each item is classified. Live checks were not performed in this pass. The previous live schema dump hung for about eight minutes and was stopped. The last live migration-list result is from an earlier session and must be re-checked.

| Area | Static repository finding | Live status | Classification |
|---|---|---|---|
| Migration history | Local migrations 000–035 exist. Migration 030 is in `supabase/migrations/superseded/`. Earlier live list showed nine remote-only entries (20261204070340 to 20261212111500) with no local match. Migration 028 is documented as applied but has no remote entry. | Earlier result only | NOT VERIFIED (live) |
| RLS | Business RLS in 003 and 006. Project write guards in 034 (V1–V4). Scope and grant hardening in 035 (V5–V8). | Not checked live | NOT VERIFIED (live) |
| Database grants | 015 revokes anon execute. 013 locks anon on tables. 031 grants per permission code. | Not checked live | NOT VERIFIED (live) |
| SECURITY DEFINER functions | Present in 007, 009, 011, 016, 023, 027, 028 and 031–035. Routines 007, 009 and 011 gate on `current_staff_role()`. Full list not yet reconciled. | Not checked live | Static review partial; NOT VERIFIED (live) |
| Audit triggers | 032 creates append-only protection. | Not checked live | NOT VERIFIED (live) |
| Staff role constraint | `staff_role_check` created in 000 (line 171) with admin, manager, loan_officer, cashier, client. Re-added in 001 (line 43). 031 (lines 9–10) drops and re-adds it to include `staff`. | Live constraint not checked | NOT VERIFIED (live). T23 must be checked against the live value before any live change. |
| Rollback for 031–035 | None exist. Reverse order required. See the closure report section 4b. | Not applicable | NOT COMPLETED |

### D.1 Local tests

- Last recorded embedded suite at `48597d3`: **43 passed, 0 failed.**
- No test or migration change since then.
- Known gaps: division-scoped access is not tested because it is not implemented. Live behaviour is not tested. Rollback is not tested.

### D.2 Rollback status

Rollback scripts for 031–035 must be written before any live deployment. Restoring 034 would reopen V1/V2. Restoring 035 would reopen V5–V8. Restoring 031 `staff_role_check` fails if `staff` rows exist. Dropping 032 columns loses actor attribution. **Status:** BLOCKED until a rollback is written and tested.

---

## Part E: Management Approval Decision Table

### E.1 Existing approved decisions (preserved, from `DECISIONS.md`)

The wording below is copied from `DECISIONS.md`. Where that file records approved wording, it is quoted exactly.

| ID | Approved wording (DECISIONS.md) | Status |
|---|---|---|
| D-01 | "No. `projects.edit_budget` only." | APPROVED. Implemented locally. Live NOT VERIFIED |
| D-02 | "acting cap K25,000, alternate CEO K50,000. Higher amounts escalate." | APPROVED |
| D-03 | "Add generic `staff` role. Authority from seats." | APPROVED. Live `staff_role_check` NOT VERIFIED |
| D-04 | "CEO and admin." | APPROVED |
| D-05 | Granted per permission through the CEO seat, not by role | APPROVED |
| D-06 | No admin bypass of business RLS. Break-glass only with a reason, recorded in the audit trail | APPROVED |
| D-07 | "Seat." | APPROVED |
| D-08 | "Escalate to parent seat." | APPROVED |
| D-09 | "No, unless needed." | APPROVED |
| D-10 | "30 days; executive tier excluded." | APPROVED |
| D-11 | "Reviewed mapping file." (principle only) | APPROVED (principle). Mapping in Part A is PENDING MANAGEMENT |
| D-12 | Staging project not created. Local embedded Postgres used | **OPEN.** Interim local-only per management instruction. Owner decision pending |
| D-13 | "None until listed." | APPROVED (default). Enforcement PENDING MANAGEMENT (N-06) |
| D-14 | Confirmed as recorded in DEC-006 | APPROVED |
| D-15 | "New instance." | APPROVED |
| D-16 | "Keep audit indefinitely; remove demo before production." | APPROVED. Non-audit periods: see Part C |
| DEC-006 retention | "management approved 10 years. Legal review is pending." | APPROVED baseline. Legal review PENDING |
| D-17 | Myziel Chilambe login | OPEN. PENDING OWNER ACTION |
| D-18 | Phase 10 sign-off | OPEN. PENDING OWNER ACTION |

Also recorded: loan officers cannot delete projects; the generic staff platform role does not automatically grant project access.

### E.2 New decisions requiring approval

| Ref | Decision required | Recommendation | Status |
|---|---|---|---|
| N-01 | Division display name for `financial` | Choose "Trimeldal Loans" or "Loans" | PENDING MANAGEMENT |
| N-02 | Mobile Money placement | Option (b): new `mobile_money` division | PENDING MANAGEMENT |
| N-03 | Prime Finance placement | Single division, status stated | PENDING MANAGEMENT |
| N-04 | Two finance units (Loans and Corporate) | One finance unit per division, no duplicate authority | PENDING MANAGEMENT |
| N-05 | Human Resources and Legal and Compliance | Departments under `corporate`, with positions | PENDING MANAGEMENT |
| N-06 | D-13 enforcement | Option (b): database enforcement | PENDING MANAGEMENT |
| N-07 | Maximum duration for temporary division access | Value NOT SET | PENDING MANAGEMENT |
| N-08 | Retention: confirm the DEC-006 10-year baseline per class, or set class periods; counsel to confirm statutory minimums | Part C | PENDING MANAGEMENT and counsel |
| N-09 | Archival path for audit data (append-only vs retention) | Archive outside the database | PENDING MANAGEMENT |
| N-10 | Hosting location for personal data (DPA s.70) | Verify region before go-live | PENDING OWNER ACTION and NOT VERIFIED |

### E.3 Owner responsibilities

| Ref | Action | Status |
|---|---|---|
| O-01 | D-17: Myziel Chilambe's account creation and onboarding | PENDING OWNER ACTION |
| O-02 | D-18: Production backup and final owner sign-off | PENDING OWNER ACTION |
| O-03 | D-12: Staging decision (OPEN; interim local-only) | PENDING OWNER ACTION |
| O-04 | Run live read-only verification using a safer method (not `supabase db dump`) | PENDING OWNER ACTION |
| O-05 | Engage counsel for Part C retention periods and DPA s.70 | PENDING OWNER ACTION |

### E.4 Technical dependencies

- N-02 and N-01 change seeds and possibly add a division (migration needed, not created).
- N-06 requires new migrations for division-scoped grants, RLS, and exceptions. None exist.
- Rollback scripts for 031–035 are required before any deployment.
- Live verification (Part D) is required before Phase 3 begins.

### E.5 Outstanding risks

| Risk | Severity | Status |
|---|---|---|
| Division-scoped access not enforced in the database | High | Open (blocks production use) |
| Live RLS, grants, SECURITY DEFINER, audit triggers, staff constraint not verified | High | NOT VERIFIED |
| Migration history mismatch with remote (nine remote-only entries; 028 undocumented) | High | NOT VERIFIED |
| Rollback scripts for 031–035 exist locally (untracked) but are not verified against the remote database | High | Open |
| Retention periods rely on secondary sources | Medium | Counsel to confirm |
| Data residency (DPA s.70) unverified | Medium | NOT VERIFIED |
| Organisational naming conflicts with seeds | Medium | Open pending N-01 to N-05 |

---

## Summary for Management

- **Approved:** D-01 to D-10, D-13 (default), D-14, D-15, D-16, and the DEC-006 retention baseline, using the wording in E.1. D-11 is approved as a principle only.
- **Open:** D-12 (interim local-only), D-17, D-18.
- **Pending management:** N-01 to N-09.
- **Pending owner action:** O-01 to O-05 (D-17 and D-18 are owner actions, not management decisions).
- **Not verified:** all live checks in Part D.
- **Blocked:** production use and Phase 3, until division enforcement, live verification, and rollback scripts are complete.

**Readiness:** NOT READY – MANAGEMENT DECISIONS OUTSTANDING and NOT READY – TECHNICAL RISKS OUTSTANDING.

Phase 3 must not begin until management authorises it.
