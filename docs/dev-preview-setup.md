# Development preview setup (trimeldal-dev)

Development only. This must never point at the production project `trimeldal-loans` (ref `ajcayoluzoythuguhifk`). All data is fake.

## 1. Migrations (apply in this order)

Apply the files in `supabase/migrations/` in sorted order. Do not apply anything in `superseded/`, and do not apply the rollback files. `012` does not exist in the repo, which is expected.

1. 000_baseline.sql
2. 001_stage1_foundations.sql
3. 002_full_lending_system.sql
4. 003_company_enterprise.sql
5. 004_staff_work_contact.sql
6. 005_people_processes.sql
7. 006_management_requests.sql
8. 007_project_management.sql
9. 008_notification_reads.sql
10. 009_expense_references.sql
11. 010_guard_actual_spend.sql
12. 011_audit_coverage.sql
13. 013_lock_down_anon.sql
14. 014_private_helpers_honour_is_active.sql
15. 015_revoke_anon_execute.sql
16. 016_return_for_rework_and_expense_reversal.sql
17. 017_request_form_fields.sql
18. 018_org_staff_identity.sql
19. 019_org_structure.sql
20. 020_org_ceo_role_overlap_and_chart.sql
21. 021_view_hardening.sql
22. 022_approval_rule_types.sql
23. 023_approval_routing_tiers.sql
24. 027_ceo_position_assignment_writes.sql
25. 028_approval_authority_from_positions.sql
26. 029_ceo_management_request_access.sql
27. 031_permission_model.sql
28. 032_audit_accountability.sql
29. 033_position_division.sql
30. 034_project_write_guards.sql
31. 035_permission_grant_hardening.sql
32. 036_g03_remediation.sql
33. 037_delegations_of_authority.sql
34. 038_identity_access_control.sql
35. 039_financial_authority.sql
36. 040_delegation_grantor_binding.sql
37. 041_division_access_helper.sql
38. 042_least_privilege_grants.sql
39. 043_audit_authority_tables.sql
40. 044_management_authority_separation.sql
41. 045_enterprise_money_authority.sql
42. 046_denial_audit.sql

Validation: all 42 applied in this order to an empty Postgres with the CI shim (roles, auth, storage stubs). The hosted Supabase project already provides those schemas, so the shim is not needed there.

Run them in the Supabase SQL Editor on **trimeldal-dev** only. Confirm the project name at the top of the editor before pasting. Do not use `supabase db push` unless you pass `--project-ref hvvzsgocemxeylieyvka`. The CLI link in `supabase/.temp/` points at production.

## 2. Test users

In **Authentication > Users** on trimeldal-dev, create these five users with auto-confirm on. Use any test password and store it in your password manager, not in the repo.

| Email | App role |
|---|---|
| admin.test@trimeldal.test | admin |
| manager.test@trimeldal.test | manager |
| loanofficer.test@trimeldal.test | loan_officer |
| cashier.test@trimeldal.test | cashier |
| client.test@trimeldal.test | client (client portal) |

Finance Officer is not a database role. The schema allows only `admin`, `manager`, `loan_officer`, `cashier`, and `client`. If a Finance Officer test user is needed, it must be set up as a position in the app's org screens. That is not seeded.

## 3. Sample data

After the five users exist, run `supabase/dev-seed/001_dev_sample_data.sql` in the SQL Editor on trimeldal-dev. It raises an error if a test user is missing. It is idempotent.

It creates 5 staff, 3 clients, 2 loans (one `approved` with collateral, one `draft`), and no repayments. Loans cannot become `active` without `disburse_loan`. To test disbursement, sign in as `cashier.test@trimeldal.test` and disburse the approved loan in the app.

It creates no positions, permission grants, or delegations. Those are set up in the app.

## 4. Vercel Preview configuration

`buildCommand` in `vercel.json` runs `scripts/build-config.js`, which writes a gitignored `config.js`.

Set these variables for the **Preview** environment only (Vercel > Project > Settings > Environment Variables):

- `TVL_SUPABASE_URL` = `https://hvvzsgocemxeylieyvka.supabase.co`
- `TVL_SUPABASE_ANON_KEY` = the trimeldal-dev publishable key (Settings > API Keys in the dev project)

Rules:

- Do not set `RESEND_API_KEY` or `SUPABASE_SERVICE_ROLE_KEY` for Preview. They are Production-only.
- Production keeps its current behaviour. When `VERCEL_ENV=production` and no `TVL_*` variables are set, the script uses the existing production values.
- A Preview build fails if it has no `TVL_*` variables, or if it points at the production project.
- `vercel.json` has two CSP header rules. Production and every other host get the original policy, which allows only the production Supabase host. A rule that matches only Preview hostnames (`trimeldalventures-<hash>-cassy6.vercel.app`) also allows the dev host. Header rules cannot check the environment, so the hostname pattern is what separates them. If the Preview project URL changes, update that pattern.

Local check:

```powershell
$env:VERCEL_ENV='preview'; $env:TVL_SUPABASE_URL='https://hvvzsgocemxeylieyvka.supabase.co'; $env:TVL_SUPABASE_ANON_KEY='<dev publishable key>'; node scripts/build-config.js
```

## 5. Known gaps

- `api/daily-report.js` falls back to the production URL when `SUPABASE_URL` is unset. It runs only on the Production cron, and Preview has no cron. Leave it as is.
- Repayments and disbursement need an active loan, so testers must disburse in the app first.
