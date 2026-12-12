# Trimeldal system audit and roadmap (2026-12-12)

Audit of the live system (repo `main` at the time of writing, database `trimeldal-loans`) against the proposed request-to-project design. Evidence is the migrations in `supabase/migrations`, the JS in `js/`, and `docs/live-schema-2026-12-11.sql`. Nothing here is new code.

## 1. What exists

| Area | State |
|---|---|
| Company management | `divisions`, `division_budgets` (with `budget_income`), `branches`, `staff` with roles, `settings`. Company dashboard at `#/company`. |
| Request management | `management_requests` (`REQ-YYYY-NNN`), type, division, amount, status `submitted/approved/rejected/cancelled/returned`. Return for rework and resubmit (016). |
| Approval management | `request_approval_rules` pick the approver role by type, division and amount. Self-approval blocked. Every decision is audited with a reason. |
| Project management | `projects` (`TRI-PROJ-NNN`), templates, stages, tasks, comments, documents checklist, closure requests, project notifications. Statuses: planned, in_progress, delayed, completed, on_hold, pending_closure. |
| Financial management | `project_expenses`: pending, approved, paid, reversed. Budget check on approval, admin override with reason, receipt on payment, `actual_spend` only written through payment (010), paid expenses immutable with admin reversal (016). |
| Document management | Storage upload for receipts and project documents. Closure checklist is a set of checkboxes. |
| Notifications | In-app feed (`notifications.js`, `project_notifications`). |
| Reporting | `#/reports` (PDF and Excel), division performance, finance tab. |
| Lending, mobile money, shareholders, cashbook | Separate working modules. Not touched by this roadmap. |
| Security | RLS on all 35 tables, anon has no table, view or function access (013, 015), views use `security_invoker`, audit log append-only, helper functions honour `is_active` (014). Local tests T1-T12 plus a rolled-back live test of 016. CI rebuilds the database from empty. |

## 2. Partially implemented

- **Financial ledger.** Budget, committed (approved plus paid) and paid are tracked, and each expense is counted once. There is no income side.
- **Closure.** Request and verify work. Evidence is a checkbox, not a required upload.
- **Roles.** Staff roles exist, but visibility is staff-or-not. Divisions are not used to restrict reads.
- **Notifications.** In-app only. No delivery status or retry.
- **Project lifecycle.** The status list lacks Draft, Pending Approval, Approved, Under Verification and Cancelled. Closure state is tracked on the closure request rather than the project.

## 3. Missing

1. Project classification (establishment, expansion, asset, technology, operational) and a rule for which requests become projects.
2. Departmental approval chains (multi-step, for example Manager then Finance). Rules today give one approver role.
3. Approval delegation when a manager is away.
4. Change requests for budget, deadline and scope, with the original baseline kept.
5. Project income, profitability and ROI.
6. Procurement (suppliers, purchase orders linked to expenses).
7. Risk register.
8. Reopening a closed project (controlled).
9. Email (`email_outbox`) and WhatsApp channels, with delivery status and retry.
10. Evidence-required closure.
11. Division-level visibility.
12. CEO Command Centre (a drill-down view over the existing dashboard and reports).

## 4. Needs modification

- Project status list (see above), carefully, because `010`, `011` and the UI depend on current values.
- `decide_management_request` and the rules table, to support multi-step approval and delegation.
- Closure flow, to require uploaded evidence per required item.

## 5. Needs integration

- Expenses to procurement (once suppliers and purchase orders exist).
- Project income to `company_transactions` and `cashbook_entries`, so reports have one source.
- Notifications to the email outbox.
- CEO Command Centre to division budgets, projects, requests and finance reports.

## 6. Security items still open

| Item | Status |
|---|---|
| Gateway logs for anon reads of the three views before 013 | Last 24 hours checked by the user: only our own probe. Earlier history not available. |
| Legal notification duty (Zambia Data Protection Act 2021) if others read data | Open, needs legal advice if earlier reads are found. |
| `CL-0001` versus `CL-2026-1001` ID format | Undecided. Count live rows by pattern first. |
| Default EXECUTE grants on future functions | Fixed for anon (015). Authenticated still gets them by default. |
| Division-level read restrictions | Not started. |
| Scheduled Supabase security advisor run | Recommendation only. |

## 7. Roadmap

Each phase is one or more numbered migrations with local tests, a rolled-back live test, then deploy.

| Phase | Scope | Why this order |
|---|---|---|
| A (done) | Anon lockdown, helper `is_active`, spend guard, audit coverage, return for rework, expense reversal | Closes live exposure and protects money. |
| B | Project lifecycle statuses and controlled transitions, evidence-required closure, reopen with reason | Fixes the core flow before adding features. |
| C | Change requests with baseline (budget, deadline, scope) | Stops budget edits outside approval. |
| D | Project income, profitability, ROI, linked to cashbook | Needed for income-generating projects. |
| E | Notification outbox: in-app plus email first, WhatsApp later; delivery status and retry | Needs an email provider decision. |
| F | Approval chains by department, delegation, project classification | Needs business rules from management. |
| G | Division-level visibility | Touches every policy and query, so after the flows are stable. |
| H | Procurement and risk register | Larger new modules. |
| I | CEO Command Centre over the finished data | Built last, because it reads from everything above. |

## 8. Decisions needed from management

- Which request types create projects, and which are ordinary operational requests.
- Approval chains per department, and who may delegate.
- Email provider, and whether WhatsApp is wanted.
- Whether the client and loan ID format should stay `CL-0001`.
