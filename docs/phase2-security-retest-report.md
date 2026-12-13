# Phase 2 Security Retest Report

Status: development-stage only. Branch `org-stage-3`. Not merged to `main`, not applied to live Supabase, not deployed. Production approval is pending management review.

## 1. Scope

Retest of the findings in [phase2-technical-review.md](./phase2-technical-review.md) after the remediation commits:

- `324d99e`: migration 034, findings V1–V4.
- `48597d3`: migration 035, findings V5–V8, plus the request-based project creation test (T42).

Method: embedded PostgreSQL test suite `supabase/tests/run-010-011.js`. It applies every migration in `supabase/migrations/` in order and runs each probe as the relevant demo role.

## 2. Results

| Finding | Severity | Probe | Expected | Actual (after 035) | Result |
|---|---|---|---|---|---|
| V1 INSERT budget bypass | High | T37, T38 | Non-zero budget insert refused for loan officer; zero budget allowed | Refused; zero budget allowed | PASS |
| V2 DELETE projects | High | T39 | Loan officer cannot delete | 0 rows deleted | PASS |
| V3 RPC budget bypass | High | T40, T42 | Manager without grant refused; with grant allowed | Refused without grant; allowed with grant | PASS |
| V4 service_role budget change | High | T41 | service_role refused | Refused | PASS |
| V5 admin budget bypass (D-06) | Medium | T43 | Admin with no seat cannot change budget | Refused; budget unchanged | PASS |
| V6 budget-grant scope | Medium | T45 | Budget-only holder changes budget; other fields refused | Budget changed; name change refused | PASS |
| V7 `granted_by` binding | Medium | T44 | Mismatched grantor refused; own grant allowed; cashier grant refused | As expected | PASS |
| V8 permission map readable | Medium | T46 | Seat and staff grants hidden from non-holders | Hidden from loan officer; visible to holder and admin | PASS |
| Audit append-only | High | T35 | UPDATE and DELETE on `audit_log` refused | Refused | PASS |
| Position permissions | High | T32 | Active seat and acting grant allowed; expired refused | As expected | PASS |
| Regression: loan and expense flow | — | T1–T4, T12 | Unchanged | Unchanged | PASS |
| Regression: approvals, staff, org chart | — | T11, T14–T24, T29–T31 | Unchanged | Unchanged | PASS |

Totals with 035 applied: 43 PASS, 0 FAIL, 0 ABORT.

Before 035 (with 034 only): T43, T44, T45 and T46 FAIL, which confirms the tests detect the gaps. T42 passes with 034 alone.

## 3. Defects found during this retest

1. The scope trigger blocked the cashier expense-payment path (T1, T2, T4, T12). Fixed by honouring the `app.spend_writer` marker set by `mark_project_expense_paid`. This regression was caught by the suite before commit.
2. T42–T46 had a JavaScript syntax error (`await` inside a callback) and a missing justification on test inserts. Both were fixed in the test file.

## 4. Open items

- **D-06 approval.** V5 removes the admin budget exemption as the recommended configuration. Management must confirm.
- **Residual RPC risk.** Other SECURITY DEFINER routines that update `projects` (migrations 007, 009, 011) can run under a budget-grant holder if that role can call them. Each must be reviewed for role gating.
- **RLS integration.** The full RLS replacement across tables, the approval workflow, delegation and frontend integration remain outstanding.
- **Live checks not performed.** Live policy and grant comparison, live migration history (S7) and hosted Supabase Auth behaviour have not been verified. Nothing has been changed on live Supabase.
- **Browser regression.** Loan, project, staff and approval flows have not been tested in the browser.
- **Rollback.** No rollback scripts exist for migrations 031–035.
- **T23 role value.** The `staff` versus `requester` value must be checked against the live `staff_role_check`.

## 5. Recommendation

Development-stage only. V1–V8 are fixed on `org-stage-3` and covered by passing embedded tests. Do not merge, apply to live Supabase or deploy until management approves D-06, the open items above are closed, and this report is formally reviewed.
