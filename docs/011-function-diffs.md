# 011 function-body diffs against live baseline

Baseline: docs/live-functions-2026-12-11.sql (live, read-only, whitespace-normalised).
Candidate: supabase/migrations/011_audit_coverage.sql.
Comparison is token-level, because the baseline is whitespace-normalised.

## log_audit_event
Intended: adds `entity_type` and `ip` (via `audit_request_ip()`) to the insert. Body otherwise unchanged.
Unintended: none. Verdict: safe.

## decide_management_request
Intended: captures `v_before`, adds the APPROVE/REJECT `write_audit_decision` call with the comment as reason.
Unintended: none. Guards, messages, update columns and `returning` identical to live. Verdict: safe.

## decide_project_expense
Intended: removes `and v_role <> 'admin'` from the budget check, so admins are no longer exempt; changes the over-budget message; adds `v_before` and the audit call.
Unintended: none in the SQL.
Follow-up: js/notifications.js still calls this RPC for expenditure, so an over-budget approval from the notifications panel has no override path (see DEC-002).
Verdict: SQL safe. UI for the project page is wired to `admin_override_expense`.

## decide_project_closure
Intended: captures `v_before`, adds the VERIFY/REJECT audit call.
Unintended: none. The projects update block is identical to live. Verdict: safe.

## mark_project_expense_paid
Intended: captures `v_before`, adds `set_config('app.spend_writer', ..., true)` before the projects update (010 guard marker), adds the PAY audit call.
Unintended: none. Expense update, payment_ref sequence and projects update identical to live. Verdict: safe.

## Fixes made during review
- `write_audit_decision` was revoked only from `public`. The default ACL grants EXECUTE to anon, authenticated and service_role, so it is now revoked from all four.
- `admin_override_expense` is also revoked from anon; granted to authenticated only (it checks the role internally).

## Not covered
- Functions created before 011 may carry the same default-ACL grants. Out of scope for 011; to record in DECISIONS.md.
