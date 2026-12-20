-- كير لينك: مرضى الأولوية (20 ديسمبر 2026)
-- cl_supervisor (مشرفة كير لينك) و cl_staff (موظفة كير لينك): القائمة كاملة والمتابعة. cl_priority_add: توثيق مريض أولوية فقط بدون رؤية القائمة.
-- بيانات المرضى في شيت OPD Services Responses عبر دالة carelink، ولا تُخزَّن هنا.
-- تنبيهات الأطباء والتقارير الدورية مؤجلة حتى اعتماد الوصف الوظيفي (محفوظة في فرع carelink).
do $$
declare d text; k text;
begin
  foreach k in array array['cl_staff', 'cl_supervisor', 'cl_priority_add'] loop
    select pg_get_constraintdef(c.oid) into d from pg_constraint c where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
    if position(quote_literal(k) in d) = 0 then
      execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
      execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || replace(d, ']', ', ' || quote_literal(k) || '::text]');
    end if;
  end loop;
end $$;

create or replace function public.opd_cl_role()
returns text language sql stable security definer set search_path to '' as $$
  select case when public.opd_kpi_is_admin() then 'admin'
              when public.opd_has_perm('cl_supervisor') then 'supervisor'
              when public.opd_has_perm('cl_staff') then 'staff' end;
$$;
revoke all on function public.opd_cl_role() from public, anon;
grant execute on function public.opd_cl_role() to authenticated;
