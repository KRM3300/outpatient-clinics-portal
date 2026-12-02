-- صفحة «عن العيادات الخارجية»: أقسام يعدّلها المدير من المنصة — 3 ديسمبر 2026
-- المحتوى نفسه في قاعدة البيانات فقط (لا يُكتب هنا).

create table if not exists public.opd_about_sections (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 120),
  kind text not null default 'content' check (kind in ('content', 'link')),
  body text check (body is null or length(body) <= 3000000),
  url text check (url is null or url ~ '^https://'),
  visibility text not null default 'all' check (visibility in ('all', 'admin')),
  sort integer not null default 100,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid()
);
alter table public.opd_about_sections enable row level security;
revoke all on public.opd_about_sections from anon, authenticated;

-- القائمة: أي حساب معتمد يرى أقسام «الكل»، والمدير يرى كل شيء
create or replace function public.opd_about_list()
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'kind', s.kind, 'body', s.body, 'url', s.url,
           'visibility', s.visibility, 'sort', s.sort, 'updated_at', s.updated_at) order by s.sort, s.title), '[]'::jsonb)
  from public.opd_about_sections s
  where public.opd_is_approved() and (s.visibility = 'all' or public.opd_kpi_is_admin());
$fn$;

create or replace function public.opd_about_save(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $fn$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_kind text := coalesce(nullif(p->>'kind', ''), 'content');
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if length(btrim(coalesce(p->>'title', ''))) < 2 then raise exception 'اكتب عنوان القسم.'; end if;
  if v_kind = 'link' and coalesce(p->>'url', '') !~ '^https://' then raise exception 'الرابط لازم يبدأ بـ https://'; end if;
  if v_id is null then
    insert into public.opd_about_sections (title, kind, body, url, visibility, sort)
    values (btrim(p->>'title'), v_kind, nullif(p->>'body', ''), nullif(btrim(coalesce(p->>'url', '')), ''),
            coalesce(nullif(p->>'visibility', ''), 'all'),
            coalesce((p->>'sort')::int, (select coalesce(max(sort), 0) + 10 from public.opd_about_sections)))
    returning id into v_id;
    insert into public.opd_audit_log (action, target, detail) values ('about_add', v_id, jsonb_build_object('title', p->>'title'));
  else
    update public.opd_about_sections set title = btrim(p->>'title'), kind = v_kind, body = nullif(p->>'body', ''),
      url = nullif(btrim(coalesce(p->>'url', '')), ''), visibility = coalesce(nullif(p->>'visibility', ''), visibility),
      sort = coalesce((p->>'sort')::int, sort), updated_at = now(), updated_by = auth.uid()
    where id = v_id;
    if not found then raise exception 'القسم غير موجود.'; end if;
    insert into public.opd_audit_log (action, target, detail) values ('about_edit', v_id, jsonb_build_object('title', p->>'title'));
  end if;
  return v_id;
end $fn$;

create or replace function public.opd_about_delete(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_title text;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  delete from public.opd_about_sections where id = p_id returning title into v_title;
  insert into public.opd_audit_log (action, target, detail) values ('about_delete', p_id, jsonb_build_object('title', v_title));
end $fn$;

revoke all on function public.opd_about_list(), public.opd_about_save(jsonb), public.opd_about_delete(uuid) from public;
grant execute on function public.opd_about_list(), public.opd_about_save(jsonb), public.opd_about_delete(uuid) to authenticated;
