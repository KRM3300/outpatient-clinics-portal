-- 20 ديسمبر 2026: تشغيل عيادة الخلوع في التفويج، وإضافة العيون والبصريات، ومتابعة الرقم بالواتساب (موقوفة حتى يفعّلها المدير)،
-- وإلغاء حد الأيام في «مواعيد لم تُحجز».

-- 1) كان رقم الشباك/العيادة في التذاكر محدوداً بـ 4 (من أيام العلامات الحيوية فقط)، والخلوع 6 عيادات
alter table public.opd_vq_tickets drop constraint if exists opd_vq_tickets_window_no_check;
alter table public.opd_vq_tickets add constraint opd_vq_tickets_window_no_check check (window_no between 1 and 20);

-- 2) الأقسام
update public.opd_vq_services set active = true where code = 'ddh';
insert into public.opd_vq_services (code, name, unit_word, prefix, windows, sort, active, stuck_minutes) values
  ('eye', 'عيادات العيون', 'عيادة', 'ع', 3, 3, true, 15),
  ('optic', 'البصريات', 'عيادة', 'ب', 3, 4, true, 15)
on conflict (code) do nothing;
insert into public.opd_vq_windows (service, window_no)
select c.code, g from (values ('eye'), ('optic')) c(code), generate_series(1, 3) g
on conflict (service, window_no) do nothing;

-- 3) متابعة رقم الانتظار بالواتساب: المراجع هو اللي يراسل، ولا يُحفظ جوال ولا تُرسل رسالة من المنصة
alter table public.opd_vq_settings add column if not exists wa_enabled boolean not null default false;
alter table public.opd_vq_settings add column if not exists wa_phone text;
update public.opd_vq_settings set wa_phone = (select phone from public.opd_wa_services where name = 'العيادات الخارجية' limit 1) where id = 1 and wa_phone is null;

create or replace function public.opd_vq_get_settings()
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('chime', chime, 'wa', wa_enabled and wa_phone is not null, 'wa_phone', case when wa_enabled then wa_phone end)
  from public.opd_vq_settings where id = 1;
$$;

create or replace function public.opd_vq_wa_admin(p_enabled boolean default null, p_phone text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'); s public.opd_vq_settings;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if p_enabled is not null then
    if v ~ '^0\d{9}$' then v := '966' || substr(v, 2); end if;
    if v <> '' and v !~ '^966\d{9}$' then raise exception 'رقم الواتساب غير صحيح'; end if;
    if p_enabled and v = '' then raise exception 'اكتب رقم واتساب العيادات أولاً'; end if;
    update public.opd_vq_settings set wa_enabled = p_enabled, wa_phone = nullif(v, '') where id = 1;
    insert into public.opd_audit_log (action, detail) values ('vq_wa', jsonb_build_object('enabled', p_enabled));
  end if;
  select * into s from public.opd_vq_settings where id = 1;
  return jsonb_build_object('enabled', s.wa_enabled, 'phone', s.wa_phone);
end $$;

-- للمساعد: رقم مثل «خ12» ← وضعه اليوم. بدون أي بيانات مراجع، ولا تعمل إلا والخدمة مفعّلة
create or replace function public.opd_vq_wa_lookup(p_label text)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v text := regexp_replace(translate(coalesce(p_label, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\s', '', 'g'); m text[]; s public.opd_vq_services; t public.opd_vq_tickets;
begin
  if not (select wa_enabled from public.opd_vq_settings where id = 1) then return jsonb_build_object('ok', false, 'reason', 'off'); end if;
  m := regexp_match(v, '^(\D{0,2})(\d{1,4})$');
  if m is null then return jsonb_build_object('ok', false, 'reason', 'bad_number'); end if;
  select * into s from public.opd_vq_services where prefix = m[1] and active order by sort limit 1;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  select * into t from public.opd_vq_tickets where day = public.opd_vq_today() and service = s.code and num = m[2]::int;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  return jsonb_build_object('ok', true, 'label', s.prefix || t.num, 'name', s.name, 'unit', s.unit_word, 'status', t.status, 'window', t.window_no,
    'ahead', (select count(*) from public.opd_vq_tickets w where w.day = t.day and w.service = t.service and w.status = 'waiting' and w.num < t.num));
end $$;
revoke all on function public.opd_vq_wa_admin(boolean, text), public.opd_vq_wa_lookup(text) from public, anon;
grant execute on function public.opd_vq_wa_admin(boolean, text) to authenticated;
grant execute on function public.opd_vq_wa_lookup(text) to anon, authenticated;
grant execute on function public.opd_vq_get_settings() to anon, authenticated;

-- 4) «مواعيد لم تُحجز»: accept_days فاضي = بدون حد
alter table public.opd_fu_settings alter column accept_days drop not null;
alter table public.opd_fu_settings alter column accept_days drop default;
do $$
declare d text := pg_get_functiondef('public.opd_fu_save_settings(jsonb)'::regprocedure);
begin
  if position('(p->>''accept_days'')::int' in d) = 0 then raise exception 'opd_fu_save_settings changed'; end if;
  execute replace(d, '(p->>''accept_days'')::int', 'nullif(p->>''accept_days'', '''')::int');
end $$;
update public.opd_fu_settings set accept_days = null, updated_at = now() where id = 1;
