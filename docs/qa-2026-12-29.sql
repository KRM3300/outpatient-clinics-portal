-- [2026-12-29] فحص الجودة الشامل — إصلاحات لا تغير طريقة العمل ولا الصلاحيات.
-- 1) فريق كير لينك للتوزيع: دالة الحافة carelink كانت تقرأ opd_user_perms بمفتاح الخدمة وهو بدون صلاحية قراءة،
--    فكانت قائمة «إسناد إلى» فاضية للمشرفة والمدير. البديل: دالة لمفتاح الخدمة فقط.
create or replace function public.opd_cl_team_names()
returns text[] language sql stable security definer set search_path to ''
as $$
  select coalesce(array_agg(n order by n), '{}') from (
    select distinct btrim(m.full_name) n from public.opd_appt_members m
    where m.status = 'approved' and coalesce(btrim(m.full_name),'') <> ''
      and exists (select 1 from public.opd_user_perms u where u.user_id = m.user_id and u.perm in ('cl_staff','cl_supervisor'))) s;
$$;
revoke all on function public.opd_cl_team_names() from public, anon, authenticated;
grant execute on function public.opd_cl_team_names() to service_role;

-- 2) أداء سياسات RLS (تنبيه auth_rls_initplan): auth.uid()/auth.jwt() تُحسب مرة لكل استعلام بدل كل صف.
--    نفس الشرط حرفياً، فقط ملفوف بـ (select ...).
do $$
declare r record; q text; w text; sql text;
begin
  for r in select schemaname, tablename, policyname, qual, with_check from pg_policies
           where schemaname = 'public' and (coalesce(qual,'') || coalesce(with_check,'')) ~ '(?<!SELECT )auth\.(uid|jwt)\(\)'
  loop
    q := regexp_replace(r.qual, '(?<!SELECT )auth\.(uid|jwt)\(\)', '(select auth.\1())', 'g');
    w := regexp_replace(r.with_check, '(?<!SELECT )auth\.(uid|jwt)\(\)', '(select auth.\1())', 'g');
    sql := format('alter policy %I on %I.%I', r.policyname, r.schemaname, r.tablename);
    if q is not null then sql := sql || ' using (' || q || ')'; end if;
    if w is not null then sql := sql || ' with check (' || w || ')'; end if;
    execute sql;
  end loop;
end $$;

-- 3) opd_pe_pt_dept: تثبيت search_path (تنبيه function_search_path_mutable). نفس الناتج.
alter function public.opd_pe_pt_dept() set search_path to '';
