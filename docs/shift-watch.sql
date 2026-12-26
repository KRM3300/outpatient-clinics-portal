-- متابعة الطلبات حسب الفترة (تجربة) — 8 ديسمبر 2026
-- طلبات تجربة المريض والخدمات الإلكترونية: كل طلب ينحسب على الفترة اللي وصل فيها، وإذا ما انحل بنهايتها يتصعّد على مشرفها،
-- وإذا ما تصرف المشرف لين نهاية الفترة اللي بعدها يتصعّد للمسؤول الأعلى.
-- وضع التجربة (mode = 'trial'): يحسب ويسجل فقط، ويظهر للمدير وحده. لا تنبيهات للمشرفين ولا تقارير داخلية.
-- إضافات فقط: جداول ودوال جديدة، بدون تعديل أي جدول قائم. لا تُنسخ أي بيانات مرضى (الطلب يُعرف بنوعه ورقمه فقط).

create table if not exists public.opd_shift_settings (
  id int primary key default 1 check (id = 1),
  mode text not null default 'trial' check (mode in ('off', 'trial', 'live')),
  start_at timestamptz not null default now(),
  grace_min int not null default 30 check (grace_min between 0 and 120),
  night_hours int not null default 8 check (night_hours between 1 and 24),
  escalate_user uuid references auth.users(id),
  last_run timestamptz,
  last_result text
);

-- مفتاح الفحص الدوري: يُولَّد داخل القاعدة، ولا يُقرأ من المتصفح
create table if not exists public.opd_shift_cron (
  id int primary key default 1 check (id = 1),
  key text not null default encode(gen_random_bytes(24), 'hex')
);
insert into public.opd_shift_cron (id) values (1) on conflict do nothing;
revoke all on public.opd_shift_cron from anon, authenticated;

-- A 7:30–11:30 · B 11:30–15:30 · C 15:30–19:30 (الأحد–الخميس) · N الليل والجمعة والسبت
create table if not exists public.opd_shift_rules (
  shift text primary key check (shift in ('A', 'B', 'C', 'N')),
  label text not null,
  supervisor uuid references auth.users(id),
  backup uuid references auth.users(id)
);

create table if not exists public.opd_shift_excuses (
  id serial primary key,
  label text not null unique check (char_length(label) between 2 and 80),
  active boolean not null default true,
  sort int not null default 0
);

create table if not exists public.opd_work_claims (
  source text not null check (source in ('pe', 'es')),
  ref text not null check (char_length(ref) between 1 and 120),
  claimed_by uuid not null default auth.uid() references auth.users(id),
  claimed_at timestamptz not null default now(),
  primary key (source, ref)
);

create table if not exists public.opd_shift_escalations (
  id bigserial primary key,
  source text not null check (source in ('pe', 'es')),
  ref text not null,
  label text not null,
  arrived_at timestamptz not null,
  shift text not null,
  due_at timestamptz not null,
  decide_by timestamptz not null,
  supervisor uuid,
  supervisor_note text,
  responsible uuid,
  responsible_kind text check (responsible_kind in ('claim', 'assigned', 'supervisor', 'dist')),
  status text not null default 'pending' check (status in ('pending', 'report', 'excused', 'escalated')),
  excuse text,
  decided_by uuid,
  decided_at timestamptz,
  escalated_at timestamptz,
  item_closed_at timestamptz,
  trial boolean not null default true,
  created_at timestamptz not null default now(),
  unique (source, ref)
);

alter table public.opd_shift_settings enable row level security;
alter table public.opd_shift_cron enable row level security;
alter table public.opd_shift_rules enable row level security;
alter table public.opd_shift_excuses enable row level security;
alter table public.opd_work_claims enable row level security;
alter table public.opd_shift_escalations enable row level security;
revoke all on public.opd_shift_settings, public.opd_shift_rules, public.opd_shift_excuses,
  public.opd_work_claims, public.opd_shift_escalations from anon;
grant select on public.opd_shift_settings, public.opd_shift_rules, public.opd_shift_escalations to authenticated;
grant select, insert, update, delete on public.opd_shift_excuses to authenticated;
grant usage on sequence public.opd_shift_excuses_id_seq to authenticated;
grant select, insert, delete on public.opd_work_claims to authenticated;

drop policy if exists shift_settings_admin on public.opd_shift_settings;
create policy shift_settings_admin on public.opd_shift_settings for select to authenticated using (public.opd_kpi_is_admin());
drop policy if exists shift_rules_admin on public.opd_shift_rules;
create policy shift_rules_admin on public.opd_shift_rules for select to authenticated using (public.opd_kpi_is_admin());
drop policy if exists shift_esc_admin on public.opd_shift_escalations;
create policy shift_esc_admin on public.opd_shift_escalations for select to authenticated using (public.opd_kpi_is_admin());
drop policy if exists shift_excuses_read on public.opd_shift_excuses;
create policy shift_excuses_read on public.opd_shift_excuses for select to authenticated using (true);
drop policy if exists shift_excuses_admin on public.opd_shift_excuses;
create policy shift_excuses_admin on public.opd_shift_excuses for all to authenticated
  using (public.opd_kpi_is_admin()) with check (public.opd_kpi_is_admin());
-- الاستلام: في التجربة للمدير فقط (بعد التشغيل تُفتح لأصحاب الصلاحيات)
drop policy if exists work_claims_read on public.opd_work_claims;
create policy work_claims_read on public.opd_work_claims for select to authenticated
  using (claimed_by = auth.uid() or public.opd_kpi_is_admin());
drop policy if exists work_claims_insert on public.opd_work_claims;
create policy work_claims_insert on public.opd_work_claims for insert to authenticated
  with check (claimed_by = auth.uid() and public.opd_kpi_is_admin());
drop policy if exists work_claims_delete on public.opd_work_claims;
create policy work_claims_delete on public.opd_work_claims for delete to authenticated
  using (claimed_by = auth.uid() and public.opd_kpi_is_admin());

-- ===== حساب الفترة =====
-- الوقت يُقرأ بتوقيت الرياض. مهلة آخر الفترة (grace_min): الطلب اللي يوصل في آخر نص ساعة يتحول للفترة اللي بعدها.
create or replace function public.opd_shift_at(p timestamptz)
returns text language sql immutable set search_path = public as $$
  select case
    when extract(dow from l) in (5, 6) then 'N'
    when l::time >= time '07:30' and l::time < time '11:30' then 'A'
    when l::time >= time '11:30' and l::time < time '15:30' then 'B'
    when l::time >= time '15:30' and l::time < time '19:30' then 'C'
    else 'N' end
  from (select p at time zone 'Asia/Riyadh' as l) x
$$;

-- نهاية الفترة اللي فيها الوقت (لليل: الوقت + ساعات الليل)
create or replace function public.opd_shift_end(p timestamptz, p_night int)
returns timestamptz language sql immutable set search_path = public as $$
  select case public.opd_shift_at(p)
    when 'A' then ((p at time zone 'Asia/Riyadh')::date + time '11:30') at time zone 'Asia/Riyadh'
    when 'B' then ((p at time zone 'Asia/Riyadh')::date + time '15:30') at time zone 'Asia/Riyadh'
    when 'C' then ((p at time zone 'Asia/Riyadh')::date + time '19:30') at time zone 'Asia/Riyadh'
    else p + make_interval(hours => p_night) end
$$;

-- مهلة قرار المشرف: لطلبات الدوام = نهاية فترة الدوام التالية (الليل والويكند ما ينحسبون)، ولطلبات الليل = المهلة + ساعات الليل
create or replace function public.opd_shift_decide_by_(p_due timestamptz, p_shift text, p_night int)
returns timestamptz language plpgsql immutable set search_path = public as $$
declare d date;
begin
  if p_shift = 'N' then return p_due + make_interval(hours => p_night); end if;
  if public.opd_shift_at(p_due) <> 'N' then return public.opd_shift_end(p_due, p_night); end if;
  d := (p_due at time zone 'Asia/Riyadh')::date;
  if (p_due at time zone 'Asia/Riyadh')::time >= time '07:30' or extract(dow from d) in (5, 6) then d := d + 1; end if;
  while extract(dow from d) in (5, 6) loop d := d + 1; end loop;
  return (d + time '11:30') at time zone 'Asia/Riyadh';
end $$;

-- هل الموظف في إجازة معتمدة في هذا اليوم (الربط بالرقم الوظيفي مع جدول الموظفين)
create or replace function public.opd_shift_on_leave(p_user uuid, p_day date)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.opd_appt_members m
    join public.opd_team t on t.employee_no is not null and t.employee_no = m.employee_no
    join public.opd_team_leaves l on l.staff_id = t.id and l.status = 'approved'
    where m.user_id = p_user and p_day between l.start_date and l.end_date)
$$;

create or replace function public.opd_shift_name_(p uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce((select full_name from public.opd_appt_members where user_id = p limit 1), '')
$$;

-- الطلبات المفتوحة الآن: تجربة المريض من القاعدة + الخدمات الإلكترونية من السكربت (نوع ورقم ووقت فقط)
-- p_es: [{"sheet": "تجديد الموعد", "key": "…", "row": 12, "ts": "ISO"}]
create or replace function public.opd_shift_items_(p_es jsonb)
returns table (source text, ref text, label text, arrived_at timestamptz, assigned uuid)
language sql stable security definer set search_path = public as $$
  select 'pe', c.id::text, coalesce(nullif(c.request_type, ''), c.case_type, 'بلاغ'), c.created_at, c.assigned_to
  from public.opd_pe_cases c where c.status <> 'closed'
  union all
  select 'es', (e->>'sheet') || '#' || (e->>'key'), (e->>'sheet') || ' – صف ' || coalesce(e->>'row', ''),
         (e->>'ts')::timestamptz, null::uuid
  from jsonb_array_elements(coalesce(p_es, '[]'::jsonb)) e
  where coalesce(e->>'ts', '') <> ''
$$;

-- تفاصيل كل طلب: الفترة، المهلة، المشرف (أو البديل)، المسؤول
create or replace function public.opd_shift_plan_(p_es jsonb)
returns table (source text, ref text, label text, arrived_at timestamptz, shift text, due_at timestamptz,
               decide_by timestamptz, supervisor uuid, supervisor_note text, responsible uuid, responsible_kind text)
language plpgsql stable security definer set search_path = public as $$
declare s public.opd_shift_settings; r record; sh text; due timestamptz; sup uuid; note text; rule public.opd_shift_rules;
begin
  select * into s from public.opd_shift_settings where id = 1;
  for r in select * from public.opd_shift_items_(p_es) loop
    sh := public.opd_shift_at(r.arrived_at + make_interval(mins => s.grace_min));
    due := case when sh = 'N' then r.arrived_at + make_interval(hours => s.night_hours)
                else public.opd_shift_end(r.arrived_at + make_interval(mins => s.grace_min), s.night_hours) end;
    select * into rule from public.opd_shift_rules where opd_shift_rules.shift = sh;
    sup := rule.supervisor; note := null;
    if sup is not null and public.opd_shift_on_leave(sup, (due at time zone 'Asia/Riyadh')::date) then
      if rule.backup is not null then sup := rule.backup; note := 'المشرف في إجازة، البديل';
      else sup := s.escalate_user; note := 'المشرف في إجازة، للمسؤول الأعلى'; end if;
    end if;
    source := r.source; ref := r.ref; label := r.label; arrived_at := r.arrived_at; shift := sh; due_at := due;
    decide_by := public.opd_shift_decide_by_(due, sh, s.night_hours);
    supervisor := sup; supervisor_note := note;
    select w.claimed_by into responsible from public.opd_work_claims w where w.source = r.source and w.ref = r.ref;
    if responsible is not null then responsible_kind := 'claim';
    elsif r.assigned is not null then responsible := r.assigned; responsible_kind := 'assigned';
    else responsible := sup; responsible_kind := 'supervisor'; end if;
    return next;
  end loop;
end $$;

-- الفحص الدوري: يسجل التصعيدات الجديدة، ويحوّل المتأخر للمسؤول الأعلى، ويقيد إقفال الطلب
create or replace function public.opd_shift_run(p_key text, p_es jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s public.opd_shift_settings; n_new int := 0; n_up int := 0; n_closed int := 0; n_open int := 0;
begin
  if p_key is null or p_key <> (select key from public.opd_shift_cron where id = 1) then
    raise exception 'not_authorized';
  end if;
  select * into s from public.opd_shift_settings where id = 1;
  if s.mode = 'off' then return jsonb_build_object('mode', 'off'); end if;

  create temp table if not exists _shift_plan on commit drop as select * from public.opd_shift_plan_(p_es);
  select count(*) into n_open from _shift_plan;

  insert into public.opd_shift_escalations (source, ref, label, arrived_at, shift, due_at, decide_by, supervisor,
         supervisor_note, responsible, responsible_kind, trial)
  select p.source, p.ref, p.label, p.arrived_at, p.shift, p.due_at, p.decide_by, p.supervisor, p.supervisor_note,
         p.responsible, p.responsible_kind, s.mode = 'trial'
  from _shift_plan p
  where p.arrived_at >= s.start_at and now() > p.due_at
  on conflict (source, ref) do nothing;
  get diagnostics n_new = row_count;

  update public.opd_shift_escalations e set status = 'escalated', escalated_at = now()
  where e.status = 'pending' and now() > e.decide_by;
  get diagnostics n_up = row_count;

  update public.opd_shift_escalations e set item_closed_at = now()
  where e.item_closed_at is null and not exists (select 1 from _shift_plan p where p.source = e.source and p.ref = e.ref);
  get diagnostics n_closed = row_count;

  update public.opd_shift_settings set last_run = now(),
    last_result = format('مفتوح %s · تصعيد جديد %s · للمسؤول الأعلى %s · انقفل %s', n_open, n_new, n_up, n_closed)
  where id = 1;
  return jsonb_build_object('open', n_open, 'new', n_new, 'escalated', n_up, 'closed', n_closed);
end $$;
revoke all on function public.opd_shift_run(text, jsonb) from public, anon, authenticated;
grant execute on function public.opd_shift_run(text, jsonb) to service_role;

-- معاينة للمدير: الطلبات المفتوحة الآن ومتى بتتصعّد ولمن (تستدعيها الدالة الوسيطة بعد التحقق من المدير)
create or replace function public.opd_shift_preview(p_key text, p_es jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.opd_shift_settings;
begin
  if p_key is null or p_key <> (select key from public.opd_shift_cron where id = 1) then raise exception 'not_authorized'; end if;
  select * into s from public.opd_shift_settings where id = 1;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'source', p.source, 'ref', p.ref, 'label', p.label, 'arrived_at', p.arrived_at, 'shift', p.shift,
      'due_at', p.due_at, 'decide_by', p.decide_by, 'supervisor', public.opd_shift_name_(p.supervisor),
      'supervisor_note', p.supervisor_note, 'responsible', public.opd_shift_name_(p.responsible),
      'responsible_kind', p.responsible_kind, 'counts', p.arrived_at >= s.start_at) order by p.due_at)
    from public.opd_shift_plan_(p_es) p), '[]'::jsonb);
end $$;
revoke all on function public.opd_shift_preview(text, jsonb) from public, anon, authenticated;
grant execute on function public.opd_shift_preview(text, jsonb) to service_role;

-- مفتاح الفحص للدالة الوسيطة فقط
create or replace function public.opd_shift_key_()
returns text language sql stable security definer set search_path = public as $$
  select key from public.opd_shift_cron where id = 1
$$;
revoke all on function public.opd_shift_key_() from public, anon, authenticated;
grant execute on function public.opd_shift_key_() to service_role;

-- قائمة التصعيدات مع الأسماء (للمدير)
create or replace function public.opd_shift_list(p_days int default 14)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  return jsonb_build_object(
    'settings', (select jsonb_build_object('mode', mode, 'start_at', start_at, 'grace_min', grace_min, 'night_hours', night_hours,
                   'escalate', public.opd_shift_name_(escalate_user), 'last_run', last_run, 'last_result', last_result)
                 from public.opd_shift_settings where id = 1),
    'rules', (select jsonb_agg(jsonb_build_object('shift', shift, 'label', label, 'supervisor', public.opd_shift_name_(supervisor),
                'backup', public.opd_shift_name_(backup)) order by case shift when 'A' then 1 when 'B' then 2 when 'C' then 3 else 4 end)
              from public.opd_shift_rules),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'source', e.source, 'ref', e.ref, 'label', e.label,
                'arrived_at', e.arrived_at, 'shift', e.shift, 'due_at', e.due_at, 'decide_by', e.decide_by,
                'supervisor', public.opd_shift_name_(e.supervisor), 'supervisor_note', e.supervisor_note,
                'responsible', public.opd_shift_name_(e.responsible), 'responsible_kind', e.responsible_kind,
                'status', e.status, 'excuse', e.excuse, 'decided_by', public.opd_shift_name_(e.decided_by),
                'decided_at', e.decided_at, 'escalated_at', e.escalated_at, 'item_closed_at', e.item_closed_at, 'trial', e.trial)
                order by e.due_at desc)
              from public.opd_shift_escalations e where e.created_at > now() - make_interval(days => p_days)), '[]'::jsonb));
end $$;
grant execute on function public.opd_shift_list(int) to authenticated;

-- قرار المشرف (في التجربة يجربه المدير فقط): اعتماد التقرير أو مبرر مقبول
create or replace function public.opd_shift_decide(p_id bigint, p_action text, p_excuse text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  if p_action not in ('report', 'excused', 'reset') then raise exception 'إجراء غير معروف'; end if;
  if p_action = 'excused' and coalesce(btrim(p_excuse), '') = '' then raise exception 'اختر المبرر'; end if;
  update public.opd_shift_escalations set
    status = case p_action when 'reset' then 'pending' else p_action end,
    excuse = case when p_action = 'excused' then left(btrim(p_excuse), 200) else null end,
    decided_by = case when p_action = 'reset' then null else auth.uid() end,
    decided_at = case when p_action = 'reset' then null else now() end
  where id = p_id;
end $$;
grant execute on function public.opd_shift_decide(bigint, text, text) to authenticated;

-- ===== الإعداد الأولي =====
insert into public.opd_shift_settings (id, mode, escalate_user)
values (1, 'trial', '6d1fb31b-d67e-47df-8679-a34c67d67f55') on conflict (id) do nothing;   -- محمد ناصر الوقيت
insert into public.opd_shift_rules (shift, label, supervisor, backup) values
  ('A', '7:30 ص – 11:30 ص', 'eb938e5d-544e-4ec9-b302-360a6414d1fa', '596d6302-dba2-4e66-b61c-f37a31aa0775'),  -- عايد الحربي / محمد الجمعه
  ('B', '11:30 ص – 3:30 م', 'c16e1e58-e7c6-4715-aafa-1a05a5f031aa', 'cbd7b6c7-af6e-4d09-a240-b4e96d4ff339'),  -- ماجد العساف / فهد عبيد الحربي
  ('C', '3:30 م – 7:30 م', '78c097aa-fb1f-4a8f-aa27-deced6542e18', 'c8c752c7-a692-4fde-aeba-543a23ec64b1'),   -- عبدالله المطيري / بدر الحصيني
  ('N', '7:30 م – 7:30 ص والجمعة والسبت', 'dc79b1c8-ef32-4d93-b733-1187e57d92e4', null)                      -- عبدالعزيز علي الحربي
on conflict (shift) do nothing;
insert into public.opd_shift_excuses (label, sort) values
  ('النظام واقف', 1), ('المريض ما يرد', 2), ('ينتظر رد قسم ثاني', 3), ('طلب مكرر', 4)
on conflict (label) do nothing;

-- الفحص كل 15 دقيقة (pg_cron ← الدالة الوسيطة shiftwatch)
create extension if not exists pg_cron with schema pg_catalog;
select cron.unschedule('opd-shift-watch') where exists (select 1 from cron.job where jobname = 'opd-shift-watch');
select cron.schedule('opd-shift-watch', '*/15 * * * *', $cron$
  select net.http_post(
    url := 'https://omugonzzrulsdpnycact.supabase.co/functions/v1/shiftwatch',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', (select key from public.opd_shift_cron where id = 1)),
    body := '{"action":"run"}'::jsonb,
    timeout_milliseconds := 60000)
$cron$);

-- الدالة الوسيطة shiftwatch تعمل بمفتاح الخدمة
grant select, insert, update on public.opd_shift_settings, public.opd_shift_escalations, public.opd_shift_rules, public.opd_work_claims to service_role;
grant select on public.opd_shift_cron to service_role;
