-- 022: approval rules gain a rule type. The standard tiers stay as they are; two new rule types
-- record the acting cap and the alternate CEO authority. Routing does not read them yet.
alter table public.request_approval_rules
  add column if not exists rule_type text not null default 'standard',
  add column if not exists limit_amount numeric(14,2);

alter table public.request_approval_rules drop constraint if exists request_approval_rules_rule_type_check;
alter table public.request_approval_rules add constraint request_approval_rules_rule_type_check
  check (rule_type in ('standard','acting_cap','alternate_ceo_authority'));

alter table public.request_approval_rules drop constraint if exists request_approval_rules_limit_check;
alter table public.request_approval_rules add constraint request_approval_rules_limit_check
  check ((rule_type = 'standard' and limit_amount is null) or (rule_type <> 'standard' and limit_amount > 0));

-- Acting approvers may not approve above K25,000 (day-to-day cap).
insert into public.request_approval_rules (request_type, division_id, min_amount, max_amount, approver_role, rule_type, limit_amount)
select null, null, 0, null, 'manager', 'acting_cap', 25000
where not exists (select 1 from public.request_approval_rules where rule_type = 'acting_cap');

-- When the CEO is the requester, the named alternate approver may approve up to K50,000 for that
-- transaction, bypassing the acting cap. The transaction must be flagged in the audit log.
insert into public.request_approval_rules (request_type, division_id, min_amount, max_amount, approver_role, rule_type, limit_amount)
select null, null, 0, null, 'manager', 'alternate_ceo_authority', 50000
where not exists (select 1 from public.request_approval_rules where rule_type = 'alternate_ceo_authority');

-- Allow the appointment and rule actions in the audit trail.
alter table public.audit_log drop constraint if exists audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check
  check (action in ('INSERT','UPDATE','DELETE','APPROVE','REJECT','PAY','VERIFY','OVERRIDE','RETURN','RESUBMIT','REVERSE','ASSIGN','APPOINT','EXPIRE','RULE_CHANGE'));
