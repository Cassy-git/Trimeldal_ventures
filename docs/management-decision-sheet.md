# Management Decision Sheet: Phase 2 Sign-Off (DRAFT FOR REVIEW)

Status: **Management direction approved on 2026-12-13 for R1–R4, N-01 to N-10 and G-01 to G-06, as recorded in `DECISIONS.md` DEC-009. G-07 is not approved. No signed management document exists.** Phase 2 remains OPEN. Phase 3 remains NOT AUTHORISED. Production implementation is on hold until the ten exit gates are satisfied.

This sheet records the status of each item. Items are one of:

| State | Meaning |
|---|---|
| **APPROVED DIRECTION (DEC-009)** | The recommended direction is approved. Scope limits are stated in DEC-009 |
| **OPEN** | Not approved or not yet decided |
| **NOT VERIFIED** | Depends on live verification or owner action |


Existing approvals in `DECISIONS.md` are not changed by this sheet. Relevant examples: D-10 (30-day delegation limit, delegations only), D-13 default (approved as recorded, not database-enforced), D-16 (audit kept indefinitely), and the DEC-006 10-year general baseline (management approved, legal review pending).

Source documents: [management-signoff-workflow-design.md](./management-signoff-workflow-design.md) (sections 0, 4.2) and [phase2-final-management-decisions.md](./phase2-final-management-decisions.md) (section 2 and section 8).

---

## A. Sign-off workflow reconciliation (R1–R4)

R5 (acting term length) is verified and needs no decision.

| Ref | Issue | Recommendation | State | Approver |
|---|---|---|---|---|
| R1 | DEC-006 says acting seats are "granted by the CEO" (line 163). The Acting CEO was authorised by Castrol as Admin (line 169; seed 024 step 5) | Accept the Admin authorisation of this acting appointment by a new recorded management entry, so that C3 is met. Do not edit DEC-006 | APPROVED DIRECTION (DEC-009). Per-staff grant C2 not created (on hold) | Management |
| R2 | Sign-off conflicts need an independent alternate. The existing designated alternate, Castrol, is Admin (DEC-006, line 167) | Name an independent alternate for sign-off conflicts, or record a specific, time-limited exception for Castrol | APPROVED DIRECTION (DEC-009). **Alternate not named (OPEN)** | Management |
| R3 | Admin is "unrestricted" in the approval engine (028 line 5; DEC-007, line 182) | Exclude Admin from submitting or approving sign-off packages. Admin keeps its system privileges. The 028 engine is not changed without a separate decision | APPROVED DIRECTION (DEC-009). Engine change on hold | Management |
| R4 | A `staff.role = 'ceo'` fallback exists in 028 for management requests when no seat holder exists | No CEO-role fallback for sign-off. The existing management-request fallback is not changed | APPROVED DIRECTION (DEC-009) | Management |

Recommended sign-off grant (from design section 0, positions 1–8): a per-staff `signoff.review` grant, with a mandatory end date no later than the acting term. Migration 036 must enforce that end date (finding F7). The acting CEO may act only while C1–C5 hold. Each of the eight positions is PENDING MANAGEMENT APPROVAL.

---

## B. Organisational and governance decisions (N-01 to N-10)

| Ref | Decision | Recommended option | State | Approver |
|---|---|---|---|---|
| N-01 | Name of the Loans division | **Trimeldal Loans** (display name). Code `financial` kept | APPROVED DIRECTION (DEC-009) | Management |
| N-02 | Placement of Mobile Money | **Independent division `mobile_money`**, as the register recommends. Option (a), a department under `corporate`, is the alternative. Management must choose one | APPROVED DIRECTION (DEC-009). Division creation on hold (no `mobile_money` slug exists yet) | Management |
| N-03 | Placement of Prime Finance | **Business unit under Trimeldal Loans (`financial`)**, conditional. No seat is mapped until management defines Prime Finance (product, budget owner, lending or not) | APPROVED DIRECTION (DEC-009), conditional. Prime Finance placement stays PENDING MANAGEMENT APPROVAL until it is defined | Management |
| N-04 | Finance responsibilities | **Separate lending finance (Loans) from corporate Financial Services / Finance and Administration (Corporate).** No seat belongs to both | APPROVED DIRECTION (DEC-009) | Management |
| N-05 | HR and Legal and Compliance structure | **Departments under Corporate**, with positions created only after management names the heads | APPROVED DIRECTION (DEC-009) | Management |
| N-06 | D-13 permission enforcement | **Database-enforced division-scoped permissions.** Not enforced today (031 `has_permission` checks code and dates only). Migration and tests are required | APPROVED DIRECTION (DEC-009). Not database-enforced until migration and tests exist | Management |
| N-07 | Temporary division access | **Maximum 30 days.** A new proposal, not an extension of D-10 (delegations) | APPROVED DIRECTION (DEC-009) | Management |
| N-08 | Data retention (non-audit classes) | **Obtain legal advice and confirm statutory requirements** before any class period is set. The 10-year DEC-006 baseline is approved but unconfirmed in law | APPROVED DIRECTION (DEC-009). Counsel review PENDING OWNER ACTION (O-05). Retention periods NOT SET | Management, with counsel |
| N-09 | Audit archive | **Secure, access-controlled archive outside the operational database.** Compatible with D-16 indefinite retention | APPROVED DIRECTION (DEC-009). Archive not yet built | Management |
| N-10 | Hosting location for personal data (Data Protection Act No. 3 of 2021, s.70) | Verify the Supabase region and the legal position before go-live | NOT VERIFIED. PENDING OWNER ACTION | Owner, with counsel |

---

## C. Governance decisions (G-01 to G-07)

| Ref | Decision | Recommended option | State | Approver |
|---|---|---|---|---|
| G-01 | Dual role of the Acting CEO and division manager (Loans, Insurance) | (a) Keep both, confirmed in writing, and (b) route items Fridah raises, or that concern her own work, to a designated alternate during the acting term | APPROVED DIRECTION (DEC-009). **Alternate not named (OPEN)** | Management |
| G-02 | Separation of duties for money flows (requester, approver and payer or disburser are three different people) | Adopt as a rule for expenditure and loans | APPROVED DIRECTION (DEC-009) | Management |
| G-03 | Database enforcement of G-02 | Option (b): a new migration, with tests written first. Not implemented in this review | APPROVED DIRECTION (DEC-009). Migration on hold | Management, then owner |
| G-04 | Cashier role combines raising, paying and disbursing | Split raising and paying between seats, once cashier seats are approved | APPROVED DIRECTION (DEC-009). Seat split not yet designed | Management |
| G-05 | Concentration of roles in one person (Castrol: admin, alternate CEO, BD Manager, three acting heads, five division-manager links) | Name a second approver for the affected money flows, or document acceptance with a named reviewer | APPROVED DIRECTION (DEC-009). **Second approver not named (OPEN)** | Management |
| G-06 | Division-manager links | Confirm each as a formal appointment, or remove the text field and use seats only, decided per division. The dashboard is not evidence of an appointment | APPROVED DIRECTION (DEC-009). **Per-division choice OPEN** | Management |
| G-07 | Definition of "Finance Officer" | Management decision: define as a seat, or drop the term. No seat is proposed | **OPEN. NOT APPROVED** (approval of the direction does not settle this item) | Management |

---

## D. Current operational assignments (not approvals)

From the management dashboard and `DECISIONS.md`: Castrol Chilambe manages Corporate, Agro, Investments, Properties and Technologies. Fridah Chishimba manages Insurance and Loans, and is the Acting CEO from 2026-12-12 to 2027-03-12 (authorised by Admin). Formal confirmation of these is PENDING (G-01, G-06).

Dashboard financial figures (Loans actual income K440; Corporate project budget K1,500; Loans project budget K4,000; Technologies blank) are dashboard figures. They are not approved budgets or audited results.

---

## E. Phase 2 exit gates (unchanged)

The ten gates in [phase2-final-management-decisions.md](./phase2-final-management-decisions.md) section 8 are the single authoritative framework. This review did not change them. All ten are **Pending**:

GATE 1 management decisions approved; GATE 2 organisational structure approved; GATE 3 approval and separation-of-duties design approved; GATE 4 D-13 resolved; GATE 5 technical security review completed; GATE 6 loan and expense control gaps addressed; GATE 7 migration safety established; GATE 8 backup and recovery confirmed; GATE 9 Phase 3 implementation plan approved; GATE 10 formal Phase 3 authorisation.

Phase 2 stays OPEN. Phase 3 stays NOT AUTHORISED until GATE 10 is satisfied by a recorded management decision.

---

## F. Decisions requested from management

1. Approve, amend or reject R1–R4.
2. Decide N-01 to N-10 (N-02 and N-03 in particular, and N-10 with the owner).
3. Decide G-01 to G-07.
4. Confirm or reject the eight recommended sign-off positions in design section 0.

No item in this sheet is approved until management records its decision.
