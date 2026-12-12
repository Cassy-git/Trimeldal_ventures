-- 017: richer management request form. Adds category, priority, needed-by date, justification and
-- attachments, and enforces on the server that a spending request is justified.

alter table public.management_requests add column if not exists category text;
alter table public.management_requests add column if not exists priority text not null default 'normal';
alter table public.management_requests add column if not exists needed_by date;
alter table public.management_requests add column if not exists justification text;
alter table public.management_requests add column if not exists attachments jsonb not null default '[]'::jsonb;

alter table public.management_requests drop constraint if exists management_requests_category_check;
alter table public.management_requests add constraint management_requests_category_check
  check (category is null or category in ('equipment','property','software','staffing','marketing','legal','operations','capital','other'));

alter table public.management_requests drop constraint if exists management_requests_priority_check;
alter table public.management_requests add constraint management_requests_priority_check
  check (priority in ('low','normal','high','urgent'));

alter table public.management_requests drop constraint if exists management_requests_attachments_check;
alter table public.management_requests add constraint management_requests_attachments_check
  check (jsonb_typeof(attachments) = 'array' and jsonb_array_length(attachments) <= 10);

-- Same approver selection as 006. New: a project, purchase, expenditure or investment request must
-- have an amount above zero and a justification of at least 20 characters, checked on INSERT only so
-- older rows stay valid.
create or replace function public.assign_management_request()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_role text;
begin
  if new.id is null or trim(new.id) = '' then
    new.id := 'REQ-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.management_request_id_seq')::text, 3, '0');
  end if;
  if tg_op = 'INSERT' then
    if new.request_type <> 'other' then
      if new.amount <= 0 then
        raise exception 'A % request needs an amount above zero', new.request_type;
      end if;
      if length(trim(coalesce(new.justification, ''))) < 20 then
        raise exception 'A % request needs a justification of at least 20 characters', new.request_type;
      end if;
    end if;
    new.requested_by_user_id := coalesce(new.requested_by_user_id, auth.uid());
    select r.approver_role into v_role
    from public.request_approval_rules r
    where r.is_active
      and (r.request_type is null or r.request_type = new.request_type)
      and (r.division_id is null or r.division_id = new.division_id)
      and new.amount >= r.min_amount
      and (r.max_amount is null or new.amount <= r.max_amount)
    order by (r.request_type is not null) desc, (r.division_id is not null) desc, r.min_amount desc
    limit 1;
    new.required_role := coalesce(v_role, 'admin');
  end if;
  new.updated_at := now();
  return new;
end $$;
