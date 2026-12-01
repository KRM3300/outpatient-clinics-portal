-- خدمة الواتساب: أقسام المستشفى وأرقامها — 1 ديسمبر 2026
-- القراءة للجميع (صفحة المريض والمنصة)، والتعديل لحساب المدير فقط. الأرقام تُدخل من صفحة الإدارة، لا تُكتب هنا.

create table if not exists public.opd_wa_services (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 2 and 80),
  name_en text check (name_en is null or length(name_en) <= 80),
  phone text not null check (phone ~ '^966[1-9][0-9]{7,8}$'),
  note text check (note is null or length(note) <= 200),
  sort integer not null default 100,
  active boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid()
);
alter table public.opd_wa_services enable row level security;
revoke all on public.opd_wa_services from anon, authenticated;

-- يحوّل أي صيغة سعودية إلى 966XXXXXXXXX
create or replace function public.opd_wa_phone(p text) returns text
language plpgsql immutable set search_path = '' as $fn$
declare d text := regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[^0-9]', '', 'g');
begin
  if d like '00966%' then d := substr(d, 3); end if;
  if d like '0%' then d := '966' || substr(d, 2);
  elsif d !~ '^966' then d := '966' || d; end if;
  if d !~ '^966[1-9][0-9]{7,8}$' then raise exception 'رقم غير صحيح. اكتبه بصيغة 05xxxxxxxx أو 016xxxxxxx'; end if;
  return d;
end $fn$;

-- القائمة المعروضة (عامة)
create or replace function public.opd_wa_list()
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'name_en', s.name_en, 'phone', s.phone, 'note', s.note) order by s.sort, s.name), '[]'::jsonb)
  from public.opd_wa_services s where s.active;
$fn$;

-- كل الأقسام بما فيها المخفية (للمدير)
create or replace function public.opd_wa_admin_list()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return coalesce((select jsonb_agg(to_jsonb(s) order by s.sort, s.name) from public.opd_wa_services s), '[]'::jsonb);
end $fn$;

-- إضافة أو تعديل: p = {id?, name, name_en?, phone, note?, sort?, active?}
create or replace function public.opd_wa_save(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $fn$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_phone text; v_old jsonb;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم القسم.'; end if;
  v_phone := public.opd_wa_phone(p->>'phone');
  if v_id is null then
    insert into public.opd_wa_services (name, name_en, phone, note, sort, active)
    values (btrim(p->>'name'), nullif(btrim(coalesce(p->>'name_en', '')), ''), v_phone, nullif(btrim(coalesce(p->>'note', '')), ''),
            coalesce((p->>'sort')::int, (select coalesce(max(sort), 0) + 10 from public.opd_wa_services)), coalesce((p->>'active')::boolean, true))
    returning id into v_id;
    insert into public.opd_audit_log (action, target, detail) values ('wa_add', v_id, jsonb_build_object('name', p->>'name', 'phone', v_phone));
  else
    select to_jsonb(s) into v_old from public.opd_wa_services s where s.id = v_id;
    if v_old is null then raise exception 'القسم غير موجود.'; end if;
    update public.opd_wa_services set name = btrim(p->>'name'), name_en = nullif(btrim(coalesce(p->>'name_en', '')), ''), phone = v_phone,
      note = nullif(btrim(coalesce(p->>'note', '')), ''), sort = coalesce((p->>'sort')::int, sort), active = coalesce((p->>'active')::boolean, active),
      updated_at = now(), updated_by = auth.uid()
    where id = v_id;
    insert into public.opd_audit_log (action, target, detail) values ('wa_edit', v_id,
      jsonb_build_object('name', p->>'name', 'old_phone', v_old->>'phone', 'phone', v_phone, 'active', coalesce((p->>'active')::boolean, (v_old->>'active')::boolean)));
  end if;
  return v_id;
end $fn$;

create or replace function public.opd_wa_delete(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_old jsonb;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  select to_jsonb(s) into v_old from public.opd_wa_services s where s.id = p_id;
  delete from public.opd_wa_services where id = p_id;
  insert into public.opd_audit_log (action, target, detail) values ('wa_delete', p_id, jsonb_build_object('name', v_old->>'name', 'phone', v_old->>'phone'));
end $fn$;

revoke all on function public.opd_wa_phone(text), public.opd_wa_list(), public.opd_wa_admin_list(), public.opd_wa_save(jsonb), public.opd_wa_delete(uuid) from public;
grant execute on function public.opd_wa_list() to anon, authenticated;
grant execute on function public.opd_wa_admin_list(), public.opd_wa_save(jsonb), public.opd_wa_delete(uuid) to authenticated;
