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

-- 4) فهارس للمفاتيح الأجنبية غير المفهرسة (41 مفتاحاً، تنبيه unindexed_foreign_keys). لا يغير أي سلوك.
do $$
declare r record; cols text; nm text;
begin
  for r in
    select c.conrelid::regclass tbl, c.conname, c.conrelid, c.conkey from pg_constraint c
    where c.contype = 'f' and c.connamespace = 'public'::regnamespace
      and not exists (select 1 from pg_index i where i.indrelid = c.conrelid and (i.indkey::int2[])[0:cardinality(c.conkey)-1] = c.conkey)
  loop
    select string_agg(quote_ident(a.attname), ', ' order by k.ord) into cols
      from unnest(r.conkey) with ordinality k(attnum, ord) join pg_attribute a on a.attrelid = r.conrelid and a.attnum = k.attnum;
    nm := left('ix_' || replace(r.conname, '_fkey', ''), 63);
    execute format('create index if not exists %I on %s (%s)', nm, r.tbl, cols);
  end loop;
end $$;
