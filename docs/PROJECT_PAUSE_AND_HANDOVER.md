# Project Pause and Handover: Enterprise Management System (Phase 2)

Date: 2026-12-13
Status: **PAUSED.** No implementation, migrations, deployment or production changes until management authorises resumption.

## 1. Current project status

- Phase 2 target architecture is documented. Management decisions are partly recorded (section 3).
- Migrations 031–035 are implemented on `org-stage-3` and tested in the embedded PostgreSQL suite only.
- Nothing has been merged into `main`, deployed, or applied to the live Supabase project.
- Phase 2 is **NOT READY** for final management approval. Outstanding decisions and unverified live checks remain (sections 4 and 9).

## 2. Branch and commit

| Item | Value |
|---|---|
| Active branch | `org-stage-3` |
| Latest commit | `c0bd20d` docs: record Phase 2 management decisions D-02, D-05, D-06, D-12, D-14 |
| Local vs remote | In sync. `origin/org-stage-3` = `c0bd20d` (verified by `git ls-remote`) |
| Working tree | Clean except one untracked file: `docs/phase2-target-architecture.pdf` (local PDF render, not committed) |
| `main` | Not merged. `main` head is `4d33a6c` (migration 029 commit) |

Commits this phase, oldest first: `7e0f27b` (031–033), `a293e4b` (technical review), `d0ec985` (status), `324d99e` (034), `48597d3` (035), `505ca78` (retest report), `57c89e2` (review pack), `c0bd20d` (decisions).

## 3. Management decisions

### 3.1 Approved (recorded in `DECISIONS.md`)

| ID | Decision |
|---|---|
| D-02 | Acting authority cap K25,000. Alternate CEO threshold K50,000. Higher amounts escalate. Enforced in the database. |
| D-05 | CEO operational rights granted per permission through the CEO position, not by role. |
| D-06 | No admin bypass of business RLS. Emergency access only through a break-glass seat or permission, with a reason and append-only audit. Migration 035 removal of the admin budget exemption is retained. |
| D-12 | Local-only staging until management decides otherwise. |
| D-14 | K50,000 alternative approval rule confirmed as recorded in DEC-006. |
| Loan officers | Cannot delete projects. Delete is admin-only. |
| Staff platform role | Does not automatically grant project access. |

### 3.2 Pending (no approval recorded)

| ID | Item |
|---|---|
| D-01 | Loan officer project budget restriction. Recommendation: no. Implemented in branch; confirmation pending. |
| D-03 | Generic `staff` platform role. Implemented in 031; live constraint not verified. |
| D-04 | Appointment authority (`org.manage_appointments`). Recommendation: CEO and admin. |
| D-07 | Approval route by position or individual. Recommendation: position. |
| D-08 | Vacant approval position. Recommendation: escalate to parent position. |
| D-09 | Permission groups. Recommendation: not built. |
| D-10 | Delegation limits. Recommendation: 30 days, executive tier excluded. |
| D-11 | Division and department mapping. Mapping file needed. Only nullable `positions.division_id` exists (033). |
| D-13 | Cross-division access. No grants until management lists them. |
| D-15 | Resubmitted requests. Recommendation: new instance. |
| D-16 | Audit and demo data retention period. |
| D-17 | Myziel Chilambe login. Status: Pending Auth. No staff record. Owner action. |
| D-18 | Production backup and final owner sign-off. Owner action. |

## 4. Completed architecture work

- Phase 1 existing-system audit: `docs/phase1-existing-system-audit.md`. Complete and preserved.
- Phase 2 target architecture: `docs/phase2-target-architecture.md`. Design complete. Status block updated to 031–035.
- Independent technical review of 031–033: `docs/phase2-technical-review.md`. Findings V1–V8 raised. Section 12 gives consolidated status.
- Security remediation: V1–V4 (034), V5–V8 (035). Fixed on branch.
- Security retest report: `docs/phase2-security-retest-report.md`.
- Management review pack: `docs/phase2-management-review-pack.md`. Note: Part 4 and Part 6 predate the 2026-12-13 decisions. `DECISIONS.md` is authoritative.

## 5. Existing migrations and status

| Migration | Content | Status |
|---|---|---|
| 000–029 | Baseline, lending, staff, projects, approvals, org structure, CEO assignment | Written in earlier phases. Live status of each not verified (see section 8). Earlier notes say 027–029 were applied live. |
| 030 | CEO role parity | **Superseded.** Moved to `supabase/migrations/superseded/`. Not applied. Must not be applied as written. |
| 031 | Permission catalogue, seat and person grants, `has_permission()`, budget guard | Branch only. Tested. |
| 032 | Audit accountability fields, append-only protection | Branch only. Tested (T35). |
| 033 | Nullable `positions.division_id`, no backfill | Branch only. Tested. |
| 034 | Project write guards (V1–V4) | Branch only. Tested (T37–T41). |
| 035 | Permission grant hardening (V5–V8) | Branch only. Tested (T42–T46). |

Rollback scripts for 031–035 do **not** exist. Rollback is required before any live change (see section 8).

## 6. Local test results

Command: `node supabase\tests\run-010-011.js` with `NODE_PATH` set to the embedded Postgres dependencies. Run on 2026-12-13 against `c0bd20d`.

- Total: 43
- Passed: **43**
- Failed: **0**
- Aborted: 0
- Skipped: 0

Coverage gaps:
- No browser or end-to-end tests.
- No tests against hosted Supabase Auth (JWT claims come from the test harness).
- T23 role value not checked against the live constraint.
- `create_project_from_request` has a dedicated test (T42) but not a separate budget-path probe beyond it.
- Residual SECURITY DEFINER routines in migrations 007, 009, 011 are not tested for role gating.

## 7. Outstanding technical risks

1. **Residual SECURITY DEFINER routines** that update `projects` (migrations 007, 009, 011). Role gating must be reviewed before go-live.
2. **Live state unknown.** Live RLS policies, grants, functions and audit trigger state are not verified (section 8).
3. **Migration history mismatch.** The live migration history does not match the repo file names (section 8).
4. **No rollback scripts** for 031–035.
5. **Hosted Supabase Auth** behaviour (JWT claims, `auth.uid()`) is not verified.
6. **No browser regression tests** for loan, project, staff and approval flows.
7. **Break-glass seat** approved in principle (D-06) but not built.
8. **Admin bypass** removed on branch (035). Any existing live policy that relies on it is unknown.

## 8. Live verification: failures and incomplete checks

Verification was attempted read-only, against the linked production project `trimeldal-loans`. Nothing was changed.

| Check | Result | Notes |
|---|---|---|
| Live migration history vs repo | **Discrepancy observed. Not verified as matching.** | `supabase migration list` (read-only). Local files 000–035 show no matching remote version. Remote history has nine entries (2026-12-04 to 2026-12-12) with different timestamps and no matching local names. The repo history does not match the live history. |
| Live RLS policies | **NOT VERIFIED** | Schema dump stopped after about eight minutes. |
| SECURITY DEFINER functions | **NOT VERIFIED** | Same. |
| Database grants and function execute rights | **NOT VERIFIED** | Same. |
| `staff_role_check` constraint | **NOT VERIFIED** | Same. |
| Audit trigger protections (live) | **NOT VERIFIED** | Same. Embedded tests T7 and T35 pass locally only. |
| Hosted Supabase Auth | **NOT VERIFIED** | Not tested. |

No live check has been represented as passed.

## 9. Outstanding management decisions (blocking Phase 2 approval)

- D-01, D-03, D-04, D-07, D-08, D-09, D-10, D-11, D-13, D-15, D-16, D-17, D-18 (section 3.2).
- Mapping file for D-11 and cross-division grants for D-13.
- T23 role value (`staff` or `requester`), to be checked against the live constraint.

## 10. Exact next steps when work resumes

Only after management authorisation:

1. **Reconcile migration history.** Determine how the live history differs from the repo and record the mapping. Do not apply migrations to fix it without approval.
2. **Run the live read-only checks** in section 8, by a method that does not hang. Options: a read-only SQL editor query (`pg_policies`, `pg_proc` SECURITY DEFINER list, `information_schema.role_table_grants`, `pg_get_constraintdef` for `staff_role_check`, audit trigger list). Record results in the technical review.
3. **Review SECURITY DEFINER routines** in migrations 007, 009, 011 for role gating. Fix on branch only with tests first.
4. **Write rollback scripts** for 031–035. Keep them outside the active migration path.
5. **Record remaining management decisions** in `DECISIONS.md`. Do not infer approval.
6. **Only then** plan the next phase: M7 (RLS and permission integration), then M8 onward.
7. **Before any production step:** owner approves the implementation and testing report (D-18).

## 11. Protected items

- Spectra Reliability Hub: not touched.
- Production Supabase: not changed. No migrations applied.
- `main`: not merged.
- Deployments: none.
- Existing tests and migrations: preserved, unchanged during this pause.
