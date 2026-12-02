-- «عن العيادات الخارجية»: خيار عرض ثالث — 3 ديسمبر 2026
-- public = الجميع (بدون دخول) · all = موظفو العيادات (حساب معتمد) · admin = مخفي (المدير فقط)

alter table public.opd_about_sections drop constraint if exists opd_about_sections_visibility_check;
alter table public.opd_about_sections add constraint opd_about_sections_visibility_check
  check (visibility in ('public', 'all', 'admin'));

-- لمن يفتح الصفحة بدون دخول: أقسام «الجميع» فقط
create or replace function public.opd_about_public()
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'kind', s.kind, 'body', s.body, 'url', s.url,
           'visibility', s.visibility, 'sort', s.sort, 'updated_at', s.updated_at) order by s.sort, s.title), '[]'::jsonb)
  from public.opd_about_sections s
  where s.visibility = 'public';
$fn$;

-- الحساب المعتمد يرى «الجميع» و«موظفو العيادات»، والمدير يرى كل شيء
create or replace function public.opd_about_list()
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'kind', s.kind, 'body', s.body, 'url', s.url,
           'visibility', s.visibility, 'sort', s.sort, 'updated_at', s.updated_at) order by s.sort, s.title), '[]'::jsonb)
  from public.opd_about_sections s
  where public.opd_is_approved() and (s.visibility in ('public', 'all') or public.opd_kpi_is_admin());
$fn$;

revoke all on function public.opd_about_public() from public;
grant execute on function public.opd_about_public() to anon, authenticated;
