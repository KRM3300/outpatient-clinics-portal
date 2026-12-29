-- [2026-12-29] قرار خالد: موظف تنسيق العمليات (job_title=ops) يرى في «سجل الرسائل» رسائل الحجوزات الإضافية التي حجزها هو فقط،
-- وباقي سجل العيادات يبقى مخفياً عنه. الفرز في دالة الحافة eservices (القائمة والتحديث) لا في الواجهة فقط.
create or replace function public.opd_es_ops_keys(p_uid uuid)
returns text[] language sql stable security definer set search_path to ''
as $$
  select case when exists (select 1 from public.opd_appt_members m where m.user_id = p_uid and m.job_title = 'ops' and m.role <> 'admin')
    then (select coalesce(array_agg('طلبات الحجز#BK#' || x.id::text), '{}') from public.opd_clinic_extra x
          where x.created_by = p_uid and x.created_at > now() - interval '60 days')
    else null end;
$$;
revoke all on function public.opd_es_ops_keys(uuid) from public, anon, authenticated;
grant execute on function public.opd_es_ops_keys(uuid) to service_role;
