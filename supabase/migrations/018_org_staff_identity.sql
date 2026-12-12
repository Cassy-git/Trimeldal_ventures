-- 018: organisation stage 3, step 1 (docs/org-architecture-design.md section 7).
-- Adds a permanent staff_id and a database-generated employee number (TRI-EMP-NNN).
-- user_id stays the login link and primary key, so existing access rules are unchanged.

create sequence if not exists public.staff_employee_no_seq;

alter table public.staff add column if not exists staff_id uuid;
alter table public.staff add column if not exists employee_no text;

-- Backfill existing staff in creation order so numbering is stable.
with ordered as (
  select user_id, row_number() over (order by created_at, user_id) as rn
  from public.staff
  where staff_id is null
)
update public.staff s
set staff_id = gen_random_uuid(),
    employee_no = 'TRI-EMP-' || lpad(o.rn::text, 3, '0')
from ordered o
where s.user_id = o.user_id;

-- Advance the sequence past the highest number in use, so numbers are never reissued.
do $$
declare
  top_no integer;
begin
  select coalesce(max(substring(employee_no from 9)::integer), 0) into top_no from public.staff;
  if top_no > 0 then
    perform setval('public.staff_employee_no_seq', top_no, true);
  else
    perform setval('public.staff_employee_no_seq', 1, false);
  end if;
end $$;

alter table public.staff alter column staff_id set default gen_random_uuid();
alter table public.staff alter column staff_id set not null;
alter table public.staff add constraint staff_staff_id_key unique (staff_id);

alter table public.staff alter column employee_no set default
  ('TRI-EMP-' || lpad(nextval('public.staff_employee_no_seq')::text, 3, '0'));
alter table public.staff alter column employee_no set not null;
alter table public.staff add constraint staff_employee_no_key unique (employee_no);
alter table public.staff add constraint staff_employee_no_format_check check (employee_no ~ '^TRI-EMP-[0-9]{3,}$');

-- Identifiers are permanent: they can be set once at creation and never changed.
create or replace function public.staff_identity_immutable()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.staff_id is distinct from old.staff_id or new.employee_no is distinct from old.employee_no then
    raise exception 'staff_id and employee_no are permanent and cannot be changed';
  end if;
  return new;
end;
$$;

drop trigger if exists staff_identity_immutable on public.staff;
create trigger staff_identity_immutable
  before update on public.staff
  for each row execute function public.staff_identity_immutable();

revoke all on function public.staff_identity_immutable() from public, anon, authenticated;
