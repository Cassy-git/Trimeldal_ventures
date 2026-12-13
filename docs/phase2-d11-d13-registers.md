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

**Management decision needed (D-11 gap):** either add divisions for Business Development, Finance, Mobile Money and Prime Finance, or confirm which existing division each one belongs to. The architecture must not guess this. No division has been created in this work.

### A.4 Draft position mapping

"Candidate division" is a name-based suggestion for verification only. "No candidate" means management must decide.

| Department (seed 024) | Supervisory org | Position (seat) | Seed status | Reporting line (seed 026/025) | Candidate division | Management verification |
|---|---|---|---|---|---|---|
| (Executive Office) | Executive Office | CEO / Managing Director | Existing (seat substantively vacant per seed 024 step 4) | none | No candidate | Confirm division or `corporate` |
| Business Development | Business Development | Business Development Manager | Existing | CEO / Managing Director | No candidate (no BD division) | Gap A.3 |
| Business Operations | Business Operations | Business Operations Manager | Existing | CEO / Managing Director | No candidate | Confirm |
| Financial Services | Financial Services | Financial Services Manager | Existing (renamed in 025) | Business Operations Manager | `financial` (name partial match; it is Trimeldal Loans) | Gap A.3. Confirm |
| Financial Services | Financial Services | Prime Finance Manager | Proposed, inactive | none set | No candidate | Gap A.3 |
| Financial Services | Financial Services | Finance Cashier | Proposed, inactive | none set | No candidate | Confirm |
| Technology | Technology | Head of Technologies | Existing | Business Development Manager | `technologies` | Confirm |
| Technology | Technology | Technology Officer | Proposed, inactive | Head of Technologies (seat) | `technologies` | Confirm |
| Estate Management | Estate Management | Head of Properties | Existing | Business Development Manager | `properties` | Confirm |
| Agriculture | Agriculture | Head of Agro | Existing | Business Development Manager | `agro` | Confirm |
| Insurance | Insurance | Insurance Manager | Proposed, inactive | none set | `insurance` | Confirm |
| Insurance | Insurance | Insurance Officer | Proposed, inactive | none set | `insurance` | Confirm |
| Mobile Money Operations | Mobile Money Operations | Mobile Money Operations Manager | Proposed, inactive | none set | No candidate | Gap A.3 |
| Mobile Money Operations | Mobile Money Operations | Branch Supervisor | Proposed, inactive | none set | No candidate | Gap A.3 |
| Mobile Money Operations | Mobile Money Operations | Mobile Money Cashier | Proposed, inactive | none set | No candidate | Gap A.3 |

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

### B.3 Current state

- Explicit grants with a scope of `division` are supported and tested in the embedded suite. See `docs/phase2-technical-review.md`.
- No cross-division grant exists in the repository. Whether any exists on live Supabase is **NOT VERIFIED**.
