-- [2026-12-29] تنبيه المهام الجديدة (مبادرة فهد عبيد، اعتمدها خالد): شريط فوق كل صفحات المنصة مع صوت.
-- يرجع مهامي التي لم أبدأها (status=new)، بدون سجل منجزات المدير (ach-)، ولا شيء في الإجازة أو برا الفترة (نفس opd_my_ping).
create or replace function public.opd_my_new_tasks()
returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare uid uuid := auth.uid();
begin
  if uid is null or not exists (select 1 from public.opd_appt_members where user_id = uid and status = 'approved') then return null; end if;
  if public.opd_ping_quiet_(uid) then return null; end if;
  if not public.opd_kpi_is_admin() and not coalesce((select all_users from public.opd_ping_settings where id = 1), false) then return null; end if;
  return jsonb_build_object(
    'n', (select count(*) from public.opd_tasks t where t.assignee = uid and t.status = 'new' and coalesce(t.source_ref, '') not like 'ach-%'),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title) order by x.created_at desc), '[]'::jsonb) from (
      select t.id, t.title, t.created_at from public.opd_tasks t where t.assignee = uid and t.status = 'new' and coalesce(t.source_ref, '') not like 'ach-%'
      order by t.created_at desc limit 5) x));
end $$;
revoke all on function public.opd_my_new_tasks() from public, anon;
grant execute on function public.opd_my_new_tasks() to authenticated;
