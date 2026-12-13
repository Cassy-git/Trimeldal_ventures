# Management Sign-Off and CEO Review Workflow: Design for Review

Status: **FINAL DESIGN FOR MANAGEMENT REVIEW – NOT APPROVED – NOT IMPLEMENTED**

Branch: `org-stage-3`. This document is the architecture assessment, database change list, workflow design (CEO final-approval workflow), permission requirements, decision register, implementation plan, test cases and deployment and rollback plan requested in section 9 of the sign-off specification. No migration, application code or production change is made by it. Implementation waits for management review of this document.

**Status of Phase 2 and Phase 3 while this design is pending:** Phase 2 is OPEN. Phase 3 is NOT AUTHORISED. No management sign-off exists. The workflow below would record sign-off only after the CEO acts on a submitted package.

## 0. Recommended management position (PENDING MANAGEMENT APPROVAL)

Nothing in this section is approved. The workflow applies these positions only after management records them in `DECISIONS.md`.

| # | Recommended position | Where implemented |
|---|---|---|
| 1 | The Acting CEO may exercise CEO sign-off authority during a valid acting appointment, subject to formal management confirmation | 4.1 C1 and C3; 4.2 R1 |
| 2 | Explicit, time-bound, per-staff `signoff.review` permission | 4.1 C2 and grant level |
| 3 | The permission expires no later than the acting appointment | 4.1 C2; finding F7; test T28 |
| 4 | No person may approve their own submission | 4 table; 4.1 C4 |
| 5 | Conflicted decisions go to an independent authorised approver | 4 table; 4.1 C5; 4.2 R2 |
| 6 | Admin system privileges stay separate from sign-off authority. Any restriction on existing Admin approval permissions needs a formal management decision | 4 table; 4.2 R3 |
| 7 | No CEO-role fallback | 3.2 item 2; 4.2 R4 |
| 8 | Expired or revoked appointments remove sign-off eligibility automatically | 4.1 C1 and C2; tests T24, T29, T30 |

Status of every position: **PENDING MANAGEMENT APPROVAL**.

Related: [phase2-final-management-decisions.md](./phase2-final-management-decisions.md) (decision schedule, section 8 exit gates), [phase3-readiness-assessment.md](./phase3-readiness-assessment.md), `DECISIONS.md`.

---

## 1. Architecture assessment

### 1.1 Position of the request

The 17 decisions are N-01 to N-10 and G-01 to G-07. None is signed. Their status is recorded in `DECISIONS.md` DEC-009: the recommended direction is approved for R1–R4, N-01 to N-10 and G-01 to G-06, with the scope limits stated there; G-07 is not approved. The eight sign-off positions in section 0 are not covered by that approval. Section 8 of the schedule is the only exit framework. The workflow designed here records the outcome of that framework. It does not create approvals.

### 1.2 Existing modules to reuse (per the specification)

| Need | Existing module | Evidence | Reuse or gap |
|---|---|---|---|
| Two-step approval with a route | `management_requests`, `request_approval_rules`, `approval_route()` | `supabase/migrations/006_management_requests.sql` line 10; `023_approval_routing_tiers.sql` line 59; `028_approval_authority_from_positions.sql` line 61 | Reuse the pattern. It is built for one request, not a package of 17 decisions |
| Seat-based approval authority | `private.holds_approver_seat()`, `private.can_decide_step()`, `positions.is_approver` | `028` lines 9–35 | Reuse. The CEO step is held only by the position `'CEO / Managing Director'` |
| Self-approval block | `decide_management_request()` raises if requester = `auth.uid()`; blocks the same person deciding both steps | `028` lines 75–87 | Reuse. Same rule applies to the sign-off package |
| Permission catalogue and seat grants | `permission_catalog`, `position_permissions`, `staff_permissions`, `has_permission(code)` | `supabase/migrations/031_permission_model.sql` lines 16, 52, 62, 129 | Reuse. `has_permission()` has no division scope (D-13) |
| Audit trail | `audit_log` (001 line 100); append-only (032); request IP (011 line 22) | As listed | Reuse. Audit must record decisions, seat and timestamp |
| Notifications | No notification table for management requests. The inbox is built in the browser from request queues | `js/notifications.js` `loadItems()` line 51; `decide()` line 185. Project notifications exist in `project_notifications` (007 line 136) | **Gap.** A CEO notification for a package has no server-side store. The browser-only inbox cannot guarantee delivery or history |

### 1.3 Gaps the design must close

1. No object groups several decisions into one package.
2. Management decisions are free text in `DECISIONS.md`. There is no database record of N-xx or G-xx status.
3. Notifications are not stored server-side, so "maintain notification history" is not met today.
4. The CEO step is held by `'CEO / Managing Director'` only (`028` line 16). If that seat is vacant, the rule falls back to `staff.role = 'ceo'`. The design must not depend on that fallback for a sign-off.
5. Current operational assignments (acting CEO, dual division manager) are not seat-linked approvals. The design must not treat them as formal appointments (see schedule section 3c).
6. Live enforcement of existing rules is NOT VERIFIED (blocker 1 to 4 in schedule section 5).

### 1.4 Recommendation

Build the sign-off as a new, separate, package-level workflow that reuses the seat, permission, self-approval and audit pattern from migrations 028, 031 and 032. Do not modify `management_requests`. Do not duplicate the routing rules. Store notifications in a new table, as `project_notifications` does for projects.

The existing approval architecture is preserved. Migration 028 routing, the `can_decide_step` rules, DEC-006 acting caps and DEC-007 CEO authority are not changed. The sign-off workflow is an additional, separate record.

### 1.5 Decision register: the 17 items

Each item is recorded individually. Titles are taken from [phase2-final-management-decisions.md](./phase2-final-management-decisions.md).

| Ref | Decision (title in schedule) | Schedule section | Current status |
|---|---|---|---|
| N-01 | Name of the Loans division | 2 | APPROVED direction (DEC-009) |
| N-02 | Placement of Mobile Money | 2 | APPROVED direction (DEC-009). Division not created |
| N-03 | Placement of Prime Finance | 2 | APPROVED direction, conditional (DEC-009) |
| N-04 | Finance responsibilities | 2 | APPROVED direction (DEC-009) |
| N-05 | HR and Legal structure | 2 | APPROVED direction (DEC-009) |
| N-06 | D-13 permission enforcement | 2 | APPROVED direction (DEC-009). Build on hold |
| N-07 | Temporary division access | 2 | APPROVED direction (DEC-009). Build on hold |
| N-08 | Data retention | 2 | APPROVED direction (DEC-009). Counsel review O-05 |
| N-09 | Audit archive | 2 | APPROVED direction (DEC-009) |
| N-10 | Hosting location for personal data | 2 | APPROVED direction (DEC-009). Verification NOT VERIFIED |
| G-01 | Dual role of the Acting CEO and division manager (Loans, Insurance) | 3c | APPROVED direction (DEC-009). Alternate not named |
| G-02 | Separation of duties for money flows | 3c | APPROVED direction (DEC-009) |
| G-03 | Database enforcement of G-02 | 3c | APPROVED direction (DEC-009). Tests first; build on hold |
| G-04 | Cashier role combines raising, paying and disbursing | 3c | APPROVED direction (DEC-009). Cashier seats not approved |
| G-05 | Concentration of roles in one person | 3c | APPROVED direction (DEC-009). Second approver not named |
| G-06 | Division-manager links | 3c | APPROVED direction (DEC-009). Per-division choice open |
| G-07 | Definition of "Finance Officer" | 3c | OPEN. Not approved (DEC-009) |

Each register row is stored as a `signoff_items` row (section 2). Its fields are:
- `item_ref`, `title`, and `schedule_section`;
- `proposed_outcome`: Approved, Amended, Rejected or Deferred;
- `amended_text` and `conditions`, where they apply;
- `signatories`: names as entered by the submitter, not verified by the system;
- `signature_date`;
- `supporting_document_ref`: a storage reference to the signed document;
- `item_status`: pending, submitted, approved, returned, rejected, deferred or correction_requested;
- audit history: all `signoff_decisions` rows and the matching `audit_log` rows for the item.

The item's status changes only through the CEO actions in section 3.3. The schedule's "PENDING" wording stays unchanged until the outcome is recorded and `DECISIONS.md` is updated in a separate, reviewed step.

---

## 2. Database changes required (proposed, not written)

All changes go in a new migration after 035 (for example `036_management_signoff.sql`). No existing migration is edited.

| Object | Type | Purpose |
|---|---|---|
| `signoff_packages` | table | One row per submission: id, submitted_by (staff), submitted_seat (position id), submitted_at, status (`submitted`, `returned`, `approved`, `rejected`, `superseded`), phase (`phase2_closure` or `phase3_authorisation`), version |
| `signoff_items` | table | One row per reference in a package (17 in total): package_id, item_ref (`N-01`…`N-10`, `G-01`…`G-07`), title, schedule_section, proposed_outcome (`approved`, `amended`, `rejected`, `deferred`), amended_text, conditions, comments, signatories (text as entered), signature_date, supporting_document_ref, item_status |
| `signoff_decisions` | table (append-only) | One row per CEO action: package_id, item_ref (null for whole-package actions), action (`approve`, `return`, `reject`, `defer`, `request_correction`), decided_by_staff, decided_by_seat, decided_at, reason |
| `signoff_notifications` | table | recipient_staff_id, package_id, created_at, read_at. Mirrors `project_notifications` |
| `signoff_versions` | table (append-only) | Snapshot of package and items on each submission or amendment |
| Permissions | rows in `permission_catalog` | `signoff.submit`, `signoff.review`, `signoff.authorise_phase3`. Granted to seats, never to admin by default (section 4) |
| Functions | `submit_signoff_package()`, `review_signoff_package()`, `authorise_phase3()`, `list_signoff_packages()` | SECURITY DEFINER with fixed `search_path`, the same pattern as 028 |
| RLS | Enabled on all new tables. No direct writes from clients | Reads through functions only |
| Triggers | Audit trigger on every new table; block UPDATE and DELETE on `signoff_decisions` and `signoff_versions` (as 032 does for `audit_log`) | |

No change to `staff_role_check`, `management_requests`, `positions` or `has_permission()` is proposed.

---

## 3. Workflow and notification design

### 3.1 Management submission

1. Submitter selects each reference, sets `proposed_outcome` (Approved, Amended, Rejected or Deferred), and enters comments and conditions.
2. For Amended, the amended wording is required. For Rejected or Deferred, a reason is required.
3. Submitter attaches the signed approval document (file reference in storage, not inside the database).
4. Submitter confirms the signatories' names and the signature date. The system stores them as entered and does not verify them.
5. Package status becomes `submitted`. A version snapshot is written.

Submission is blocked unless all 17 references are present. This applies to both the N and G sets.

### 3.2 CEO notification

**Who can review.** A person may review a sign-off package only if all conditions C1 to C5 in section 4.1 hold at the time of the action. The acting CEO is not excluded by default (position 1). Fridah Chishimba holds the acting CEO assignment (DECISIONS.md line 169; seed 024 step 5, 2026-12-12 to 2027-03-12). She can review only after the per-staff, time-bound grant (C2) is recorded and management confirms the acting authority (C3; 4.2 R1). Neither is recorded today, so a package submitted now would be blocked.

1. On submission, one row is written to `signoff_notifications` for each current CEO seat holder.
2. Before a package is accepted, the system checks that at least one eligible reviewer exists under section 4.1 who is not the submitter. If none exists, submission is blocked with a clear error. The package is not queued silently. There is no CEO-role fallback (position 7): the reviewer test uses the CEO seat holder only, never `staff.role` or `private.is_ceo()`.
3. The CEO dashboard shows a pending count. The link opens the package.
4. The package view shows all 17 items, proposed outcome, signatories, dates, supporting documents and the audit history of each item.
5. Read events are recorded in `signoff_notifications.read_at`. Access is logged to audit.

### 3.3 CEO review

The CEO takes one of four package-level actions. Item-level actions are also available.

| Action | Effect |
|---|---|
| Approve | Accepts the recorded proposed outcome of each item, including Rejected and Deferred outcomes. Items become `approved` with their recorded outcome. Package status becomes `approved`. `DECISIONS.md` is then updated by a separate, reviewed step |
| Return for clarification | Package status `returned` with a reason. Items keep their status. The submitter must resubmit a new version. The CEO does not edit the wording |
| Reject | Package status `rejected` with a reason. Items stay pending. A new package must be submitted to proceed |
| Defer | Package status `deferred` with a reason and an optional review date. Items stay pending. The package can be reopened by the CEO without resubmission |
| Request correction (item level) | One item becomes `correction_requested` with a reason. The package is then `returned` for that item only |

The CEO cannot change a submitted decision. Any change creates a new version that the submitter must resubmit. Each action writes one `signoff_decisions` row and one `audit_log` row.

### 3.4 Phase 3 authorisation

Phase 3 is a separate package (`PHASE3_AUTH`) with its own review. A Phase 2 approval does not create or imply Phase 3 authorisation. Phase 3 can be authorised, deferred or rejected only by the current CEO seat holder, who must also hold `signoff.authorise_phase3`. The CEO cannot authorise Phase 3 on a package they submitted.

### 3.5 Phase 2 closure

Phase 2 is marked CLOSED only when:
- every one of the 17 items has a final recorded outcome that the CEO has approved (Approved, Amended or Rejected). A Deferred item is not final and blocks closure;
- every exit gate in schedule section 8 is satisfied, or has a formally accepted exception with a named risk owner;
- the closure report is updated.

Closure is a recorded action by the CEO, not an automatic result of approval.

---

## 4. Security and permission requirements

| Requirement | Design |
|---|---|
| Only the submitter's seat can submit | `submit_signoff_package()` requires `signoff.submit` through `has_permission()` and an approver seat (`positions.is_approver`) |
| No self-approval | The CEO reviewer must not be the submitter (`submitted_by` is checked against `auth.uid()`), as in 028 line 75 |
| Conflicted decisions (position 5) | A reviewer recused under C5 cannot decide that item. It routes to a designated alternate who is not the submitter, not recused, and not Admin unless management decides otherwise (4.2 R2). If no such alternate exists, submission is blocked |
| Expiry and revocation (position 8) | No revoked flag exists. Eligibility ends when the acting assignment's end date passes (019 view filter) or when the grant's `effective_end` passes (031 line 140). Revoking a grant means setting `effective_end` to the revocation date. Each change is audited |
| Approval only from an eligible reviewer | `review_signoff_package()` checks the eligibility conditions in section 4.1, including `private.holds_approver_seat('ceo', auth.uid())` (028 line 31) and `has_permission('signoff.review')` |
| Unauthorised users cannot edit or approve | No direct INSERT, UPDATE or DELETE grants on the new tables. All writes go through SECURITY DEFINER functions. Anon has no grants |
| Previous versions preserved | `signoff_versions` is append-only. Edits create a new version |
| Audit trail | Every submission, return, reject, approval and read is written to `audit_log` with user, seat and timestamp |
| Admin system privileges (proposed) | Admin may manage accounts, staff records, permissions and seat grants under the existing admin rules. Admin may not submit, approve, return, reject or defer a sign-off package, and may not be the CEO for sign-off. This is a proposal for management (position 6; 4.2 R3), not an approved rule. The approval engine in 028 keeps admin unrestricted (028 line 5, DEC-007 in `DECISIONS.md` line 182), and this design does not change that. D-06 only removes admin bypass of business RLS |
| Division scope | Not applicable. Sign-off is company-wide. D-13 division scope does not apply |
| Current assignments | Eligibility is decided by section 4.1, not by title. The acting CEO is eligible only if the explicit sign-off grant and all other conditions in 4.1 are met. The CEO seat is the only approver for sign-off, held either substantively or under a valid acting assignment |

**Separation of admin and CEO authority (proposed for review):**

| Function | CEO (management approval) | Admin (system administration) |
|---|---|---|
| Submit a sign-off package | No | No (proposed) |
| Approve, return, reject or defer a package | Yes | No (proposed) |
| Record an item's outcome | Via approval only | No |
| Edit the wording of a submitted package | No. Must return it for correction | No |
| Grant or revoke `signoff.*` permissions | Through the position and seat model, as DEC-007 provides | Under the admin rules already in place |
| Override an over-budget expenditure (DEC-002) | No | Yes, under DEC-002. Not part of sign-off |
| Emergency access to business data (D-06) | No | Only through the break-glass seat, with a reason and audit |

### 4.1 Acting CEO eligibility (checked against the repository)

**Findings (repository evidence; live data not verified):**

- **F1.** `private.holds_approver_seat('ceo', uid)` (028 lines 23–35) checks `position_title = 'CEO / Managing Director'` on `v_current_staff_org`. It does not filter on `kind`, so an acting assignment satisfies it while it is current. The view itself filters on dates, active position, active supervisory org and active staff (019 lines 99–124).
- **F2.** Seed 024 step 5 creates the acting assignment: CEO position, Fridah Chishimba, `kind = 'acting'`, 2026-12-12 to 2027-03-12, `authorised_by` Castrol Chilambe (Admin). The reason text says "DEC-006". The 90-day limit is enforced by `position_assignments` (019 line 86).
- **F3.** `DECISIONS.md` line 163 says acting seats are "granted by the CEO". The CEO seat has no substantive holder (024 step 4; DECISIONS line 169), so the acting CEO assignment was authorised by Admin. This departs from the stated rule and needs management confirmation. Section 4.2 (R1) sets the management action required.
- **F4.** No sign-off permission exists yet. `permission_catalog` (031) has no `signoff.*` code, and no seed row grants any permission to the CEO position or to a staff member. Migration 036 would add the catalogue codes.
- **F5.** Title-based eligibility alone would give the acting CEO sign-off authority with no explicit grant. The design does not use title-only eligibility.
- **F6.** DECISIONS line 165 records that the org seed is applied to live. Whether seed 024 is applied to the live database is not verified. This needs the read-only check under O-04.
- **F7.** `staff_permissions.effective_end` may be null (031 line 69), and `has_permission()` reads a null end as open-ended (031 line 140). A `signoff.review` grant made without an end date would outlive the acting term. Nothing in 031 links a grant to an assignment, so migration 036 must enforce the end date (test T28).

**Eligibility rule.** A person may approve, return, reject or defer a sign-off package only if all of the following hold at the time of the action:

| Condition | Test | Source |
|---|---|---|
| C1. Current CEO assignment | Holds `'CEO / Managing Director'` in `v_current_staff_org`, substantive or acting, valid today | 028 line 31; 019 lines 99–124 |
| C2. Explicit sign-off grant | An active per-staff `staff_permissions` row for `signoff.review` for this person (position 2), valid today, with a reason, `granted_by` not equal to the reviewer, and an `effective_end` that is set and not later than the acting appointment's end date. Migration 036 must reject null or later end dates for `signoff.*` codes (F7) | 031 lines 62–72, 129–140 |
| C3. Authority confirmed | For an acting holder, management has recorded in `DECISIONS.md` that the acting appointment's authorisation (F3) is accepted. Without that record, an acting holder is not eligible | Management decision under G-01 |
| C4. Not the submitter | The reviewer is not the `submitted_by` staff member | 028 line 75 pattern |
| C5. Not conflicted | The reviewer is recused from items that concern their own assignments or division role. Examples: G-01 for the Acting CEO and division manager, and G-06 for division-manager links. Recused items go to a designated alternate approver | Schedule G-01 option (b) |

**Grant level (position 2).** The sign-off grant is per staff member only. A `position_permissions` row for `signoff.review` on the CEO position is not used, because it would apply to every holder, including a future substantive CEO who has no end date. Migration 036 must not add `signoff.review` to `position_permissions`. Creating migration 036 waits for approval of this design.

**Submission rule.** A package is accepted only if:
- at least one reviewer satisfies C1 to C4 and is not the submitter; and
- for each item that a reviewer would be recused from, a designated alternate approver exists under a recorded decision.

If either test fails, submission is blocked with a clear error. Nothing is queued silently.

**Result for the current position (repository evidence only).** Fridah Chishimba satisfies C1 on the seed data. She does not satisfy C2 (no grant exists) or C3 (no management record exists). Under this design, a package submitted today would be blocked until C2 and C3 are both met, or until a formally authorised CEO or designated alternate exists. This is the intended behaviour, not a finding of wrongdoing.

**Recusal example.** Fridah is the subject of G-01 and of the G-06 links for Loans and Insurance. She is recused from those items. If no alternate is designated for them, the package cannot be submitted with those items.

### 4.2 Reconciliation with DECISIONS.md (management action required)

No approved decision is changed by this design. Each row is a conflict or dependency that management must resolve before C3 can be met.

| Ref | Repository text | Conflict | Required management action |
|---|---|---|---|
| R1 | DEC-006, `DECISIONS.md` line 163: acting seats "granted by the CEO" | Line 169 and seed 024 step 5 record the Acting CEO assignment as authorised by Castrol as Admin. The CEO seat has no substantive holder, so no CEO could have granted it | Record a new management entry that accepts the Admin authorisation of this acting appointment (C3), or amend the grant rule. DEC-006 itself is not edited by this design |
| R2 | DEC-006, line 167: Castrol is the designated alternate on `alternate_ceo_authority` (50,000 ZMW) | Position 5 needs an independent alternate. Position 6 may exclude Admin from sign-off. That alternate rule covers management requests, not sign-off packages | Name an independent alternate for sign-off conflicts, or record a specific exception for Castrol. Until then a recused reviewer has no valid alternate and submission is blocked |
| R3 | DEC-007, line 182: "Admin stays unrestricted" (028 line 5) | Position 6 proposes that Admin may not sign off | Formal management decision. The approval engine is unchanged until then |
| R4 | DEC-007, line 182: `staff.role` fallback where no seat holder exists (028) | Position 7 forbids a CEO-role fallback for sign-off | Sign-off uses the seat only. The existing fallback for management requests is not changed |
| R5 | DEC-006, lines 163 and 169: acting seats last at most 90 days; Acting CEO runs 2026-12-12 to 2027-03-12 | Verified: exactly 90 days, within the cap (019 line 86). Eligibility ends automatically on 2027-03-12 (position 8) | None |

**Admin and CEO separation** (section 4 table) remains a proposal for formal management approval. The design does not change any existing permission, approval-engine rule or DEC-002 override.

**Self-approval and separation.** No person may approve their own submission, a loan application, or an expenditure. This is enforced where it already exists (028 lines 75–87 for management requests). The sign-off package follows the same rule: the CEO reviewer must not be the submitter. The item-level separation for money flows (G-02, G-03) is separate and is not changed by this workflow.

---

## 5. Implementation plan (after review)

| Step | Activity | Exit test |
|---|---|---|
| 1 | Management reviews this document and approves or amends the design | Recorded in `DECISIONS.md` |
| 2 | Write migration `036_management_signoff.sql` with tables, functions, RLS and audit triggers, on `org-stage-3` | Migration applies to the embedded suite |
| 3 | Write embedded-suite tests (section 6) before the functions are finished | Tests fail first, then pass |
| 4 | Write the rollback script `036_rollback.sql` and test it on the embedded suite | Round trip: up, down, up |
| 5 | Add the submission and CEO review screens in the front-end, reusing `notifications.js` patterns | Browser test (record-video skill if needed) |
| 6 | Run full embedded suite; review by a second person | All tests pass; no regression at 43/0 |
| 7 | Stop. No deployment, no `main` merge, no production change without separate approval | Management and owner approval |

---

## 6. Test cases (embedded suite)

| # | Case | Expected |
|---|---|---|
| T1 | Submit with all 17 items | Accepted, status `submitted`, version 1 |
| T2 | Submit with one item missing | Rejected with a clear error |
| T3 | Submit by a user without `signoff.submit` | Rejected |
| T4 | CEO reviews a package they submitted | Rejected (no self-approval) |
| T5 | Non-CEO seat attempts approve | Rejected |
| T6 | Admin attempts approve | Rejected (applies only if management adopts the proposed admin exclusion) |
| T7 | Acting CEO with C1 but no `signoff.review` grant attempts approve | Rejected (C2 fails) |
| T22 | Acting CEO with C1, C2 and C3 approves a package they did not submit | Accepted. Version and audit rows written |
| T23 | Acting CEO with C1 and C2 but no recorded C3 | Submission blocked, or approval rejected (C3 fails) |
| T24 | Acting CEO whose term has ended | Not in `v_current_staff_org`. Submission and approval rejected |
| T25 | Acting CEO who submitted the package attempts approve | Rejected (C4) |
| T26 | Reviewer recused from G-01 attempts to decide G-01 with no designated alternate | Submission blocked for that item |
| T27 | Reviewer recused from G-01 decides G-01 through a designated alternate | Accepted for G-01 only. Other items unaffected |
| T28 | `signoff.review` grant with a null `effective_end`, or an end date later than the acting appointment's end | Grant rejected by the migration 036 check. A sign-off grant is never open-ended (F7) |
| T29 | Acting appointment end date passes with no other action | C1 fails. Review and submission rejected automatically |
| T30 | `signoff.review` grant revoked by setting `effective_end` to today | C2 fails at the next action. Audit row written |
| T31 | Staff with `staff.role = 'ceo'` and no current CEO seat holder | Cannot review. Submission blocked. No CEO-role fallback (position 7) |
| T8 | Return for clarification, then resubmit | New version created; version 1 unchanged |
| T9 | Direct UPDATE or DELETE on `signoff_decisions` or `signoff_versions` | Rejected (append-only) |
| T10 | Client role reads another package | Denied by RLS |
| T11 | CEO notification written on submission | One row per current CEO seat holder |
| T12 | Phase 2 approval does not change Phase 3 status | Phase 3 remains unauthorised |
| T13 | Phase 3 authorisation by CEO | Recorded separately from Phase 2 |
| T14 | Audit row written for every action | Count matches actions |
| T15 | Rollback script restores pre-036 schema | Schema equal to pre-036 |
| T16 | CEO defers a package | Status `deferred`, items stay pending, one `signoff_decisions` row and one audit row |
| T17 | Submission when no current CEO seat holder exists | Blocked with a clear error. No notification rows written |
| T18 | Admin attempts to submit a package (if management adopts the proposed admin exclusion) | Rejected |
| T19 | Closure attempted while one item is Deferred | Rejected. Phase 2 stays OPEN |
| T20 | Item edit after submission | Rejected. Must return for correction and resubmit as a new version |
| T21 | Item history query | Returns every `signoff_decisions` row and matching `audit_log` row for the item |

---

## 7. Deployment and rollback plan

**Deployment (not authorised):**
- Migration 036 is applied only on a development copy until management approves deployment.
- Production requires: rollback script tested, backup verified (D-18, owner), owner sign-off, and a separate deployment approval. Those are in addition to the Phase 2 and Phase 3 gates in schedule section 8 (GATE 10 covers formal Phase 3 authorisation only).
- No merge to `main` without separate approval.

**Rollback:**
- `036_rollback.sql` drops the new functions, policies, triggers and tables, in reverse order.
- Because the new tables hold approval records, rollback must first export them to the audit archive (N-09) and record the export. Rollback is not applied while records exist without that export.
- Rollback of 036 does not affect migrations 031–035.

**Current position:** Phase 2 remains OPEN. Phase 3 implementation is NOT AUTHORISED. No management sign-off exists.
