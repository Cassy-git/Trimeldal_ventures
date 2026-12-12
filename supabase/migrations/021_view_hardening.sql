-- 021: the org chart is read-only for signed-in users, even if a write grant is added by default later.
revoke insert, update, delete, truncate, references, trigger on public.v_org_chart from authenticated;
