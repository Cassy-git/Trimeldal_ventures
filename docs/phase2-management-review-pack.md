# Phase 2 Management Review Pack

Branch: `org-stage-3` (development only)
Status: **Implementation paused. Awaiting management decisions.**
Production: **Not approved.** Migrations 031–035 have not been merged into `main`, applied to either Supabase project, or deployed. Migrations 027–029 are on `main` (028 applied live per DEC-007).

Final decision recommendations for D-11, D-13 and D-16, with the statutory and internal retention split, are in [phase2-management-decision-document.md](./phase2-management-decision-document.md).

This pack contains no migration, application code, schema or production data changes. It indexes the documents and records the status and decisions needed before implementation resumes.

---

## Part 1. Target architecture

[phase2-target-architecture.md](./phase2-target-architecture.md). Updated to cover migrations 031–035. Design decisions are unchanged. The status block and section 8.2 are corrected.

## Part 2. Existing-system audit (Phase 1)

[phase1-existing-system-audit.md](./phase1-existing-system-audit.md). Unchanged.

## Part 3. Technical review and remediation

- [phase2-technical-review.md](./phase2-technical-review.md). Original findings V1–V8 (sections 3–8). Remediation records (sections 10–11). Consolidated status (section 12).
- [phase2-security-retest-report.md](./phase2-security-retest-report.md). Retest results for V1–V8 and open items.

### Finding status

| Finding | Severity | Status | Tests |
|---|---|---|---|
| V1 INSERT budget bypass | High | Fixed on branch (034) | T37, T38 |
| V2 DELETE on projects | High | Fixed on branch (034). Admin-only delete. | T39 |
| V3 RPC budget bypass | High | Fixed on branch (034, 035) | T40, T42 |
| V4 service_role exemption | High | Fixed on branch (034) | T41 |
| V5 admin budget bypass | Medium | Fixed on branch (035). **Pending D-06.** | T43 |
| V6 inert budget grants | Medium | Fixed on branch (035) | T45 |
| V7 `granted_by` not bound | Medium | Fixed on branch (035) | T44 |
| V8 permission map readable | Medium | Fixed on branch (035) | T46 |

**Test result:** embedded suite 43 PASS, 0 FAIL at commit `48597d3`. Without 035, T43–T46 fail as expected.

### Outstanding technical risks

1. Residual SECURITY DEFINER routines that update `projects` (migrations 007, 009, 011). Role gating must be reviewed before go-live.
2. Live policies, grants and migration history (S7) have not been compared with the repo.
3. Hosted Supabase Auth behaviour (JWT claims, `auth.uid()`) is not verified by the embedded suite.
4. Rollback scripts for 031–035 exist locally but are not verified against the remote database.
5. No browser regression tests for loan, project, staff and approval flows.
6. T23 role value (`staff` or `requester`) to be checked against the live `staff_role_check`.
7. Full RLS replacement across business tables, approval snapshot tables and RPCs (M8), delegation RPCs (M9) and frontend integration (M10) are not built.

## Part 4. Management decisions D-01 to D-18

Source: [DECISIONS.md](../DECISIONS.md) (DEC-008) and [phase2-target-architecture.md](./phase2-target-architecture.md) section 12.

The recommendations below were applied locally as the **proposed** configuration. **None of these is formal approval.** Items marked *Pending* need a management decision before production.

| ID | Decision | Recommendation | Local status | Pending approval |
|---|---|---|---|---|
| D-01 | Project budget editing: loan officers may not change budgets | "No. `projects.edit_budget` only" | Implemented (031, 034, 035). Live NOT VERIFIED | **APPROVED** (Phase 2 management decision) |
| D-02 | Acting cap (25,000) and alternate CEO authority (50,000) | Confirm values | Seeded values kept | **APPROVED** (2026-12-13) |
| D-03 | Platform role for officers | Add generic `staff` role. Authority from seats | Implemented (031). Live constraint NOT VERIFIED | **APPROVED** (Phase 2 management decision). Live T23 check NOT VERIFIED |
| D-04 | Who creates or ends appointments | CEO and admin | Catalogue entry only | **APPROVED** (Phase 2 management decision) |
| D-05 | CEO operational rights (former 030) | Yes/no per permission through CEO seat | Migration 030 superseded. Tests T32–T35 | **APPROVED** (2026-12-13): per permission through CEO seat. Per-permission list pending M7 |
| D-06 | Does admin bypass business RLS? | No bypass, break-glass with audit | Bypass removed (035, T43). Break-glass seat not built | **APPROVED** (2026-12-13). Break-glass seat to build in M7 |
| D-07 | Approval snapshot: seat or person | Seat | Deferred to M8 | **APPROVED** (Phase 2 management decision) |
| D-08 | Vacant approval positions | Escalate to parent seat | Deferred to M8 | **APPROVED** (Phase 2 management decision) |
| D-09 | `permission_groups` | No, unless needed | Not built | **APPROVED** (Phase 2 management decision) |
| D-10 | Delegation length and scope | 30 days; executive tier excluded | Deferred to M9 | **APPROVED** (Phase 2 management decision) |
| D-11 | Division and department of existing records | Reviewed mapping file | Nullable `positions.division_id` only (033). No backfill | **APPROVED** principle. Draft mapping **PENDING MANAGEMENT** verification ([register](./phase2-d11-d13-registers.md) Part A) |
| D-12 | Staging project on Supabase | Owner decision (2-project limit) | Not created. Local embedded Postgres used | **Pending. Owner** |
| D-13 | Cross-division access | None until listed | Division-scoped grants NOT implemented (no scope column in 031). Restriction by process only until enforcement is decided (register B.4) | **APPROVED** (Phase 2 management decision). Register empty ([register](./phase2-d11-d13-registers.md) Part B) |
| D-14 | K50,000 alternative approval rule | Confirm, change or drop | Unchanged from DEC-006 | **APPROVED** (2026-12-13) |
| D-15 | Resubmitted requests | New instance | Deferred to M8 | **APPROVED** (Phase 2 management decision) |
| D-16 | Audit and demo data retention | Keep audit indefinitely; remove demo before production | Audit append-only (032). Retention period for other records not set | **APPROVED** (Phase 2 management decision). Demo removal is an owner action under D-18 |
| D-17 | Myziel Chilambe login | Pending Auth until owner creates login | No staff record | **Pending. Owner action** |
| D-18 | Phase 10 sign-off | Owner accepts responsibility | Open | **Pending. Owner** |

## Part 5. Implementation status and security risk

| Migration | Content | Status |
|---|---|---|
| 030 | CEO role parity | Superseded. Not applied. Moved to `supabase/migrations/superseded/` |
| 031 | Permission model, `has_permission()`, grants, budget guard | Implemented, tested, pushed (`7e0f27b`) |
| 032 | Audit accountability, append-only | Implemented, tested, pushed (`7e0f27b`) |
| 033 | `positions.division_id` (nullable) | Implemented, pushed (`7e0f27b`) |
| 034 | Project write guards (V1–V4) | Implemented, pushed (`324d99e`) |
| 035 | Grant hardening (V5–V8) | Implemented, pushed (`48597d3`) |

Not started: M7–M12 (RLS replacement on business tables, approval routes, delegation, frontend, staging rehearsal, production steps).

### Security risk summary

- **High:** none open on the branch. V1–V4 are fixed and tested. They are still not independently reviewed or approved, which is a production blocker.
- **Medium:** D-06 decision on V5. Residual project-update RPCs (007, 009, 011). Live drift check (S7). Hosted auth check.
- **Process:** no staging environment (D-12). No rollback scripts. No browser regression.

## Part 6. Decisions required before implementation resumes

Management must decide these before any further migration is written. Items 2–5 are answered in `DECISIONS.md` (2026-12-13) and are no longer open.

1. **D-06 (answered):** No admin bypass on business RLS. Break-glass seat to be built in M7.
2. **D-02 and D-14 (answered):** Acting cap K25,000, alternate CEO K50,000, K50,000 rule confirmed.
3. **D-05 (answered):** CEO rights granted per permission through the CEO seat. The per-permission list is still needed for M7.
4. **Loan-officer project deletion (answered):** Not allowed. Delete is admin-only.
5. **Staff project reads (answered):** The `staff` platform role does not read projects.
6. **D-11 and D-13 (PENDING):** Supply the division and department mapping file, and any approved cross-division grants.
7. **D-12 (interim):** Local-only staging. Owner decides later.
8. **D-16, D-17, D-18 (PENDING):** Retention period (management); Myziel Chilambe login and Phase 10 sign-off (owner).
9. **T23 role value (NOT VERIFIED):** The repo allows `staff` (031) and no migration contains `requester`. The live constraint must be read before any live change.

Full classification and the exact closure actions are in [phase2-management-closure-report.md](./phase2-management-closure-report.md).

---

## Recommendation

Phase 2 remains a **development-stage** implementation. It is not ready for production. Proceed to the next implementation step only after decisions 1–9 are answered and the live checks in Part 5 are performed. No merge, deployment or Supabase change without written approval.
