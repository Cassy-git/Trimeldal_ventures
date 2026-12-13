-- ---------------------------------------------------------------------------
-- 040: Bind delegation grantor to the signed-in staff member (Phase 4 Step 2).
-- 037 let a delegator record any staff member as granted_by. The grantor is the audit
-- evidence for a delegation, so for signed-in callers it must be the delegator themselves.
-- Mirrors bind_permission_grantor() in 035. Database-owner sessions (auth.uid() is null)
-- are unaffected, as in 035.
-- ---------------------------------------------------------------------------
begin;

create or replace function public.bind_delegation_grantor()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    return new;
  end if;
  if new.granted_by is distinct from public.current_staff_id() then
    raise exception 'granted_by must be the signed-in staff member' using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists delegations_bind_grantor on public.delegations;
create trigger delegations_bind_grantor
  before insert on public.delegations
  for each row execute function public.bind_delegation_grantor();

revoke all on function public.bind_delegation_grantor() from public, anon, authenticated;

commit;
