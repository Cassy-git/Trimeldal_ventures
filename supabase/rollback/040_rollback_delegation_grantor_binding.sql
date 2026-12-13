-- ---------------------------------------------------------------------------
-- Rollback for 040 (delegation grantor binding).
-- Removes only the grantor check. No data is changed or deleted; delegation
-- rows and their audit history are preserved.
-- ---------------------------------------------------------------------------
begin;

drop trigger if exists delegations_bind_grantor on public.delegations;
drop function if exists public.bind_delegation_grantor();

commit;
