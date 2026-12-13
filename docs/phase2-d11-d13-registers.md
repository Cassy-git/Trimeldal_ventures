# Phase 2: D-11 organisational mapping and D-13 cross-division register

**Status:** Prepared for management verification. **Nothing in this file is approved as an employee assignment or reporting line.**
**Branch:** `org-stage-3`. Documentation only. No migration, no live database change.

Management approved the principles of D-11 (reviewed mapping file) and D-13 (no cross-division access until listed). This file supplies the draft mapping and the empty exceptions register that management must verify or amend.

---

## Part A. D-11: Proposed department, division and position mapping

### A.1 Sources used

| Source | What it provides |
|---|---|
| `supabase/migrations/003_company_enterprise.sql` lines 184–200 | The `divisions` table and its seven rows. |
| `supabase/migrations/019_org_structure.sql` lines 6–8 | Departments are functional cost centres, separate from divisions. |
| `supabase/seeds/024_org_seed_phase2_3.sql` | Department list and supervisory-org renames. |
| `supabase/seeds/025_org_seed_phase3_positions.sql` | Proposed positions (created inactive, non-approver, unassigned). |
| `supabase/seeds/026_org_reporting_lines.sql` | Reporting lines for active seats. |
| `supabase/migrations/033_position_division.sql` | Nullable `positions.division_id`, no backfill. |

The seed files are data only. They are not migrations. Whether they have been run against live Supabase is **NOT VERIFIED**. The live position and staff records are not in the repository.

### A.2 Repository divisions (`divisions.id`)

| `divisions.id` | Name in repository | Repository `manager_name` (not verified as current; not used here) |
|---|---|---|
| `financial` | Trimeldal Loans | Fridah Chishimba |
| `investments` | Trimeldal Investments | Castrol Chilambe |
| `insurance` | Trimeldal Insurance | Fridah Chishimba |
| `technologies` | Trimeldal Technologies | Castrol Chilambe |
| `properties` | Trimeldal Properties | Castrol Chilambe |
| `agro` | Trimeldal Agro | Castrol Chilambe |
| `corporate` | Corporate / Head Office | Castrol Chilambe |

### A.3 Gap between the business units and the repository divisions

The business units named in the closure instructions are **not all present** as divisions:

- **Business Development**: no division row.
- **Finance / Financial Services**: no division row. `financial` is named "Trimeldal Loans", which is a different business.
- **Mobile Money Operations**: no division row.
- **Prime Finance**: no division row. The position `Prime Finance Manager` exists only as a proposal in seed 025.
- **Estate / Agriculture / Technology / Insurance**: matched to `properties`, `agro`, `technologies`, `insurance`.

**Management decision needed (D-11 gap):** the recommendation below is for management review only. It is not approved and no division has been created.

### A.3a Terminology used in this mapping

| Term | What it is in the repository | Table / field | Used for |
|---|---|---|---|
| Division | Business line with its own budgets and approval rules (7 rows) | `divisions`; `positions.division_id` (033, nullable); `projects.division_id`; `division_budgets`; `request_approval_rules.division_id` | Budget and approval routing |
| Department | Functional cost centre (8 rows in seed 024). Independent of division (019) | `departments`; `positions.department_id` | Cost reporting |
| Supervisory org | Grouping of positions. Seed 024 step 2 renamed these to match the department names | `supervisory_orgs`; `positions.supervisory_org_id` | Grouping only. Not read by the permission model (031) |
| Business unit | Management term for an operating activity. Has no table | None | Discussion only. Must be mapped to a division or a department |
| Position | Organisational seat, independent of any employee | `positions`; `position_assignments`; `position_permissions` | Authority (031) |

**Risk noted:** after seed 024, departments and supervisory orgs carry identical names. A reader can confuse a cost centre with a reporting grouping. The names should not be used to infer division.

### A.3b Recommended mapping for the four unmatched business units

Principle: preserve the seven existing divisions unless a structural change is justified. One structural change is proposed below, for Mobile Money only.

| Unit | Repository state | Recommendation | Alternative | Structural change? | Management decision |
|---|---|---|---|---|---|
| Business Development (department; BD Manager seat) | Department exists. No division | Map to `corporate`. BD is a coordinating function over the Technology, Estate and Agriculture heads (seed 026 reporting lines) | New division `business_development` | No (if `corporate`) | Confirm `corporate` |
| Finance (Financial Services department; Financial Services Manager, Finance Cashier) | Department exists. No division. `financial` is Trimeldal Loans, a lending business, so it is not a match | Map to `corporate`. `corporate` is described as shared overheads and administration. The name match to `financial` is misleading and should be rejected | `financial`. Not recommended: it would combine the shared finance function with the lending budget | No | Confirm `corporate` |
| Mobile Money Operations (department; 3 proposed seats: manager, branch supervisor, cashier) | Department exists. No division | Create a new division `mobile_money`. It has its own operations, branches and cashiers. Mapping it to `financial` would mix its budgets with lending in `division_budgets` | Map to `financial` | **Yes** (one new division) | Approve new division, or choose `financial` |
| Prime Finance (Prime Finance Manager, proposed seat only) | Not defined anywhere in the repository except as a proposed seat title | Do not map yet. Management must define the unit. If it is a lending business, `financial` would be the closest existing division | New division | Depends on definition | Define the unit before mapping |

Other candidate changes to the A.4 draft:

- Financial Services Manager, Finance Cashier: change the candidate from `financial` to `corporate`.
- Business Development Manager: candidate `corporate` (previously "no candidate").
- Mobile Money Operations seats (3): candidate `mobile_money` (new, subject to approval). Previously "no candidate".
- Prime Finance Manager: no candidate until the unit is defined.
- Business Operations Manager: candidate `corporate` (previously "Confirm"). Not in scope of the four units, so for information only.

### A.3c Database changes needed if the recommendation is approved (not implemented)

1. **New division (only if `mobile_money` is approved):** insert one row into `divisions` (`id`, `name`, `description`). `manager_name` stays null until management names a manager. Use a reviewed data seed in the same style as `003_company_enterprise.sql` (`on conflict (id) do nothing`), not a schema change.
2. **Reviewed backfill of `positions.division_id` (M6):** set the division only for the approved rows. Then check that no active position has a null division. Migration 033 intentionally does not backfill.
3. **Department rows:** already defined in seed 024. Whether they exist on live is NOT VERIFIED.
4. **No change to the `divisions` table structure** is needed for any of the four units.
5. **Division scope for D-13 (Part B.3):** a separate and larger change. Only needed if management chooses enforcement. It is a design item for M7, not part of the D-11 mapping.

No migration, seed, or live data is changed by this review.


### A.4 Draft position mapping

"Candidate division" is a name-based suggestion for verification only. "No candidate" means management must decide.

| Department (seed 024) | Supervisory org | Position (seat) | Seed status | Reporting line (seed 026/025) | Candidate division | Management verification |
|---|---|---|---|---|---|---|
| (Executive Office) | Executive Office | CEO / Managing Director | Existing (seat substantively vacant per seed 024 step 4) | none | No candidate | Confirm division or `corporate` |
| Business Development | Business Development | Business Development Manager | Existing | CEO / Managing Director | `corporate` (recommended; see A.3b) | Confirm |
| Business Operations | Business Operations | Business Operations Manager | Existing | CEO / Managing Director | No candidate | Confirm |
| Financial Services | Financial Services | Financial Services Manager | Existing (renamed in 025) | Business Operations Manager | `corporate` (recommended; see A.3b). Name match to `financial` rejected | Confirm |
| Financial Services | Financial Services | Prime Finance Manager | Proposed, inactive | none set | None until the unit is defined (A.3b) | Define unit |
| Financial Services | Financial Services | Finance Cashier | Proposed, inactive | none set | `corporate` (recommended) | Confirm |
| Technology | Technology | Head of Technologies | Existing | Business Development Manager | `technologies` | Confirm |
| Technology | Technology | Technology Officer | Proposed, inactive | Head of Technologies (seat) | `technologies` | Confirm |
| Estate Management | Estate Management | Head of Properties | Existing | Business Development Manager | `properties` | Confirm |
| Agriculture | Agriculture | Head of Agro | Existing | Business Development Manager | `agro` | Confirm |
| Insurance | Insurance | Insurance Manager | Proposed, inactive | none set | `insurance` | Confirm |
| Insurance | Insurance | Insurance Officer | Proposed, inactive | none set | `insurance` | Confirm |
| Mobile Money Operations | Mobile Money Operations | Mobile Money Operations Manager | Proposed, inactive | none set | `mobile_money` (new, if approved; alternative `financial`) | Approve new division (A.3b) |
| Mobile Money Operations | Mobile Money Operations | Branch Supervisor | Proposed, inactive | none set | `mobile_money` (new, if approved) | Approve new division (A.3b) |
| Mobile Money Operations | Mobile Money Operations | Mobile Money Cashier | Proposed, inactive | none set | `mobile_money` (new, if approved) | Approve new division (A.3b) |

Notes:

1. **Positions, not people.** This table maps seats only. It does not assign any employee to any seat. Seed 024 step 5 (an acting CEO appointment) is an employee assignment already in the seed file. It is outside this mapping and is not re-approved here.
2. **Department and division are separate.** Per migration 019, departments are cost centres. A seat can sit in a department and a different division.
3. **Position reporting lines** come only from seeds 025 and 026. No other reporting lines are proposed.
4. **Other seats in the architecture** (Loan Officer, Cashier, Agro Officer, Estate Officer, Project Supervisor, Finance Officer) appear in the Phase 2 architecture matrix but have no position seed in the repository. They are **NOT MAPPED**.
5. **Live data NOT VERIFIED.** Whether seeds 024–026 were run on live Supabase, and which live position rows exist, has not been checked.

### A.5 Backfill status

Migration 033 added `positions.division_id` as nullable with **no backfill**. Nothing in this mapping has been written to any database. The backfill of records (M6) is blocked until management approves the mapping.

**Management instruction required:** confirm or amend every row in A.4 and resolve gap A.3. Only the approved mapping may be used for the M6 backfill.

---

## Part B. D-13: Cross-division access exceptions register

**Approved default (D-13):** none until listed. No cross-division access is granted by seniority, role or position.

### B.1 Rules for any entry

Each exception must have all of the following before it takes effect:

1. A named staff member and a named seat or explicit grant (`staff_permissions`).
2. The permission code and the source division and target division.
3. A written reason.
4. A start date and an end date. There is no open-ended exception.
5. Management authorisation recorded by name and date.
6. An audit record (the grant is written to `staff_permissions` with `granted_by` bound to the granting staff member, per migration 035).

### B.2 Exceptions register

| Ref | Staff member | Seat or grant | Permission | Source division | Target division | Reason | Start | End | Management authorisation | Status |
|---|---|---|---|---|---|---|---|---|---|---|
| — | — | — | — | — | — | — | — | — | — | **No exceptions authorised. Register empty.** |

**Example only, not an entry:** the architecture document (`docs/phase2-target-architecture.md`, section 12, D-13) gives "loan officer reads Agro records" as an illustration of the kind of request that would need listing. It is not authorised and is not in this register.

### B.3 Current state (corrected by the technical review)

**Correction:** an earlier version of this register said that explicit grants with a division scope are supported and tested. That is **incorrect**. `staff_permissions` and `position_permissions` have no division or scope column (migration 031). `has_permission()` checks only the permission code and the dates. It does not check division.

**Finding (repository, not live):** no business RLS policy filters by division. The `projects`, `loans`, `clients`, `collateral` and `management_requests` policies check the role or the permission only (migrations 003, 006, 031, 034, 035). `positions.division_id` (033) is not read by any policy or function.

**Consequence:** the approved D-13 default ("no cross-division access until listed") is a policy rule. It is **not enforced by the database**. A user with a permission that covers a table can read or change records in every division.

**Status:** default restriction is **restricted by policy, not enforced by the database**. Live state **NOT VERIFIED**.

### B.4 Management decision required (new item, D-13 enforcement)

| Option | Effect | Cost and timing | Recommendation |
|---|---|---|---|
| (a) Keep D-13 as a process rule | Division isolation depends on people following the register. The database will not stop a cross-division read or write | No build work | Not recommended, because the approved rule says "no cross-division access" |
| (b) Enforce D-13 in the database | Add division scope to grants and division checks to RLS for division-owned tables. Confirm each table's division column first (projects and management requests have one; loans, clients and collateral are not verified) | A design item for M7, with tests, before any live change | **Recommended.** Not approved |

Management must choose (a) or (b). The register stays empty until then. No exception can be given effect through the grant tables until the scope column exists.

