-- تنبيه: شغّل الأجزاء الأربعة بالترتيب (هذا، ثم -2، ثم -3، ثم -4). تشغيل هذا وحده يرجّع دوال قديمة.
-- الخدمات الإلكترونية: الحفظ المباشر في المنصة (إضافة فقط، ولا يغيّر الخدمة الحالية لين يتحول opd_es_settings.live)
-- الطلب يوصل من سكربت المراجعين أو المساعد -> opd_es_submit، والموظف يعالج من الجداول هذي، والشيت نسخة آخر اليوم.
-- كل الوصول عن طريق service_role (دالة eservices والسكربت بمفتاحه)، وما فيه قراءة ولا كتابة مباشرة من المتصفح.
-- رقم الطلب يبدأ من 100001 علشان ما يتشابه مع أرقام صفوف الشيت الحالية.

create table if not exists public.opd_es_settings (
  id int primary key default 1 check (id = 1),
  live boolean not null default false,
  gate_hash text,  -- بصمة SHA-256 لمفتاح السكربت المسموح (المفتاح نفسه في خصائص السكربت فقط)
  updated_at timestamptz not null default now(),
  adv jsonb, adv_at timestamptz  -- نسخة المواعيد المقدّمة من شيتها
);
insert into public.opd_es_settings (id) values (1) on conflict do nothing;

create sequence if not exists public.opd_es_ref_seq start 100001;

create table if not exists public.opd_es_requests (
  ref text primary key default nextval('public.opd_es_ref_seq')::text,  -- الطلبات المنقولة تحتفظ برقمها القديم، وإثبات المراجعة يبدأ بـ P
  sheet text not null check (sheet in ('تجديد الموعد','إعادة جدولة تعطل النظام','تعديل الموعد','إلغاء الموعد','الاستعلام عن موعد','إثبات المراجعة')),
  service text not null,
  source text not null default 'صفحة المريض',
  created_at timestamptz not null default now(),
  name text not null, nid text not null, dob text not null, mobile text not null,
  clinic text not null default '', period text not null default '', doctor text not null default '',
  reason text not null default '', appt_date text not null default '', notes text not null default '',
  employer text not null default '', visit_date text not null default '', arrival text not null default '', end_time text not null default '',
  status text not null default '' check (status in ('','تم','لم يتم')),
  staff_note text not null default '', employee text not null default '',
  final_at timestamptz,
  idem_key text unique, extra jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
create index if not exists opd_es_requests_open on public.opd_es_requests (sheet, created_at) where final_at is null;
create index if not exists opd_es_requests_nid on public.opd_es_requests (nid, created_at desc);
create index if not exists opd_es_requests_upd on public.opd_es_requests (updated_at);

create table if not exists public.opd_es_messages (
  id bigint generated always as identity primary key,
  key text not null unique,
  ref text references public.opd_es_requests(ref),
  service text not null, copied_at timestamptz not null default now(), ts timestamptz not null default now(),
  name text not null, mobile text not null, clinic text not null default '', note text not null,
  status text not null default '' check (status in ('','تم','لم يتم','لا يوجد واتساب (الرجاء التواصل هاتفياً)')),
  employee text not null default '', sent_at timestamptz, sla_hours numeric,
  updated_at timestamptz not null default now()
);
create index if not exists opd_es_messages_upd on public.opd_es_messages (updated_at);

-- ملاحظات الموظف المعتمدة لكل خدمة (تُنقل من قوائم الشيت وقت التحويل)
create table if not exists public.opd_es_notes (
  sheet text not null, note text not null, sort int not null default 0, primary key (sheet, note)
);

-- سجل كل حركة: مين، متى، قبل وبعد
create table if not exists public.opd_es_events (
  id bigint generated always as identity primary key, at timestamptz not null default now(),
  ref text, msg_key text, actor text not null, action text not null, before jsonb, after jsonb
);

do $$ declare t text; begin
  foreach t in array array['opd_es_settings','opd_es_requests','opd_es_messages','opd_es_notes','opd_es_events'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
  end loop;
end $$;
revoke all on sequence public.opd_es_ref_seq from public, anon, authenticated;
-- دوال المنصة تقرأ حالة التشغيل مباشرة: الأعمدة اللازمة فقط، وبصمة المفتاح تبقى مقفلة
grant select (id, live, adv, adv_at), update (adv, adv_at) on table public.opd_es_settings to service_role;

create or replace function public.opd_es_clean_(v text, n int default 500) returns text
language sql immutable set search_path = '' as $$ select left(btrim(regexp_replace(coalesce(v, ''), '\s+', ' ', 'g')), n) $$;

-- صيغة رد الموعد نفسها في الشيت: من 7:30 ص إلى 7:30 م
create or replace function public.opd_es_appt_ok_(v text) returns boolean
language plpgsql immutable set search_path = '' as $$
declare m text[]; h int;
begin
  m := regexp_match(v, '^موعدكم في عيادة .{2,60} يوم (?:الأحد|الاثنين|الثلاثاء|الأربعاء|الخميس) \d{2}/\d{2}/\d{4} الساعة (\d{1,2}):(\d{2}) (ص|م)$');
  if m is null then return false; end if;
  h := m[1]::int % 12 + case when m[3] = 'م' then 12 else 0 end;
  return h * 60 + m[2]::int between 450 and 1170;
end $$;

-- استقبال طلب. نفس المفتاح مرتين = نفس الطلب (إعادة الإرسال ما تكرر)
create or replace function public.opd_es_submit(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c text; s text; sh text; k text; r public.opd_es_requests; nm text; mb text; ni text; bd text; cl text; nt text;
begin
  s := public.opd_es_clean_(p->>'service', 60);
  sh := case s when 'تجديد الموعد' then 'تجديد الموعد' when 'تعديل الموعد' then 'تعديل الموعد' when 'إلغاء الموعد' then 'إلغاء الموعد'
               when 'استعلام عن موعد' then 'الاستعلام عن موعد' when 'إثبات مراجعة' then 'إثبات المراجعة' end;
  if sh is null then return jsonb_build_object('ok', false, 'error', 'اختر الخدمة'); end if;
  k := nullif(btrim(p->>'key'), '');
  if k is null or length(k) not between 8 and 100 then return jsonb_build_object('ok', false, 'error', 'مفتاح الطلب غير صالح'); end if;
  select * into r from public.opd_es_requests where idem_key = k;
  if found then return jsonb_build_object('ok', true, 'ref', r.ref, 'duplicate', true); end if;

  nm := public.opd_es_clean_(p->>'name', 120); ni := btrim(coalesce(p->>'nid', '')); mb := btrim(coalesce(p->>'mobile', ''));
  bd := public.opd_es_clean_(p->>'dob', 40); cl := public.opd_es_clean_(p->>'clinic', 80); nt := public.opd_es_clean_(p->>'notes');
  if array_length(string_to_array(nm, ' '), 1) is null or array_length(string_to_array(nm, ' '), 1) < 3 then return jsonb_build_object('ok', false, 'error', 'اكتب الاسم ثلاثياً على الأقل'); end if;
  if ni !~ '^[12]\d{9}$' then return jsonb_build_object('ok', false, 'error', 'رقم الهوية غير صحيح'); end if;
  if mb !~ '^05\d{8}$' then return jsonb_build_object('ok', false, 'error', 'رقم الجوال غير صحيح'); end if;
  if bd !~ '\d{4}' then return jsonb_build_object('ok', false, 'error', 'تاريخ الميلاد غير صحيح'); end if;
  if s <> 'استعلام عن موعد' and cl = '' then return jsonb_build_object('ok', false, 'error', 'اختر العيادة'); end if;
  if s = 'تجديد الموعد' and p->>'reason' like 'أخرى%' and nt = '' then return jsonb_build_object('ok', false, 'error', 'اكتب سبب عدم الحضور في خانة الملاحظات'); end if;
  if s = 'استعلام عن موعد' and nt like 'طلب تحديث رقم الجوال%' then
    c := (regexp_match(nt, '^طلب تحديث رقم الجوال إلى (05\d{8})'))[1];
    if c is null then return jsonb_build_object('ok', false, 'error', 'رقم الجوال الجديد غير صحيح'); end if;
    if c = mb then return jsonb_build_object('ok', false, 'error', 'الرقم الجديد نفس الرقم الحالي'); end if;
  end if;
  if s = 'إثبات مراجعة' then
    foreach c in array array['employer','doctor','visitDate','arrival','endTime'] loop
      if public.opd_es_clean_(p->>c) = '' then return jsonb_build_object('ok', false, 'error', 'أكمل جميع الحقول المطلوبة'); end if;
    end loop;
  end if;
  if s = 'تجديد الموعد' and nt like 'إعادة جدولة بعد تعطل النظام%' then sh := 'إعادة جدولة تعطل النظام'; end if;

  insert into public.opd_es_requests (ref, sheet, service, source, name, nid, dob, mobile, clinic, period, doctor, reason, appt_date, notes, employer, visit_date, arrival, end_time, idem_key, extra, created_at)
  values (case when s = 'إثبات مراجعة' then 'P' else '' end || nextval('public.opd_es_ref_seq'), sh, s, coalesce(nullif(public.opd_es_clean_(p->>'source', 40), ''), 'صفحة المريض'), nm, ni, bd, mb, cl, public.opd_es_clean_(p->>'period', 80), public.opd_es_clean_(p->>'doctor', 120),
    public.opd_es_clean_(coalesce(nullif(p->>'reason', ''), p->>'purpose')), public.opd_es_clean_(p->>'apptDate', 40), nt, public.opd_es_clean_(p->>'employer', 120),
    public.opd_es_clean_(p->>'visitDate', 40), public.opd_es_clean_(p->>'arrival', 40), public.opd_es_clean_(p->>'endTime', 40), k,
    coalesce(p->'extra', '{}'::jsonb), least(now(), coalesce((p->>'ts')::timestamptz, now())))
  on conflict (idem_key) do nothing returning * into r;
  if r.ref is null then
    select * into r from public.opd_es_requests where idem_key = k;
    return jsonb_build_object('ok', true, 'ref', r.ref, 'duplicate', true);
  end if;
  return jsonb_build_object('ok', true, 'ref', r.ref, 'duplicate', false, 'sheet', sh);
end $$;

-- القائمة بنفس شكل رد السكربت الحالي، علشان صفحة الموظفين ما تتغير. المنتهي يختفي بعد 24 ساعة مثل الشيت
create or replace function public.opd_es_list() returns jsonb
language sql stable security definer set search_path = '' as $$
  with sv(name, i) as (values ('تجديد الموعد',1),('إعادة جدولة تعطل النظام',2),('تعديل الموعد',3),('إلغاء الموعد',4),('الاستعلام عن موعد',5),('إثبات المراجعة',6))
  select jsonb_build_object('at', now(), 'statuses', jsonb_build_array('تم','لم يتم'),
    'msgStatuses', jsonb_build_array('تم','لم يتم','لا يوجد واتساب (الرجاء التواصل هاتفياً)'),
    'services', (select jsonb_object_agg(sv.name, coalesce((select jsonb_agg(jsonb_build_object(
        'row', r.ref, 'raw', r.ref, 'ts', r.created_at, 'service', r.service, 'reason', r.reason, 'name', r.name, 'nid', r.nid, 'dob', r.dob, 'mobile', r.mobile,
        'clinic', r.clinic, 'period', r.period, 'apptDate', r.appt_date, 'doctor', r.doctor, 'notes', r.notes, 'status', r.status, 'employee', r.employee,
        'staffNote', r.staff_note, 'changed', coalesce(r.final_at::text, ''), 'employer', r.employer, 'visitDate', r.visit_date, 'arrival', r.arrival, 'endTime', r.end_time,
        'verify', coalesce(r.extra->>'verify', '')) order by r.created_at, r.ref)
      from public.opd_es_requests r where r.sheet = sv.name and (r.final_at is null or r.final_at > now() - interval '24 hours')), '[]'::jsonb)) from sv),
    'noteOptions', (select jsonb_object_agg(sv.name, coalesce((select jsonb_agg(n.note order by n.sort, n.note) from public.opd_es_notes n where n.sheet = sv.name), '[]'::jsonb)) from sv),
    'clinics', coalesce((select jsonb_agg(c order by c) from (select distinct clinic c from public.opd_es_requests where clinic <> '' and created_at > now() - interval '90 days') q), '[]'::jsonb),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('row', m.id, 'key', m.key, 'copied', m.copied_at, 'ts', m.ts, 'name', m.name, 'mobile', m.mobile, 'clinic', m.clinic,
        'note', m.note, 'status', m.status, 'employee', m.employee, 'sentAt', coalesce(m.sent_at::text, ''), 'sla', coalesce(m.sla_hours::text, ''), 'service', split_part(m.key, '#', 1),
        'phone', case when m.mobile ~ '^05\d{8}$' then '966' || substr(m.mobile, 2) else '' end, 'badPhone', m.mobile !~ '^05\d{8}$') order by m.id)
      from public.opd_es_messages m where not (m.status = 'تم' and m.sent_at < now() - interval '24 hours')), '[]'::jsonb));
$$;

create or replace function public.opd_es_count() returns int
language sql stable security definer set search_path = '' as $$
  select (select count(*) from public.opd_es_requests where status = '' or (status = 'لم يتم' and staff_note = '' and sheet in ('تجديد الموعد','تعديل الموعد')))::int
       + (select count(*) from public.opd_es_messages where status <> 'تم')::int;
$$;

create or replace function public.opd_es_update(p_ref text, p_sheet text, p_status text, p_note text, p_actor text, p_prev text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r public.opd_es_requests; n text := public.opd_es_clean_(p_note); a text := public.opd_es_clean_(p_actor, 80);
  has_opts boolean; ok boolean; inq boolean; to_msg boolean; fin boolean; k text;
begin
  if a = '' then raise exception 'تعذر تحديد اسم الموظف من الحساب'; end if;
  if coalesce(p_status, '') not in ('تم','لم يتم') then raise exception 'اختر الحالة: تم أو لم يتم'; end if;
  select * into r from public.opd_es_requests where ref = p_ref and sheet = p_sheet for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  -- موظف ثاني خلّصه قبلك: ما نكتب فوقه
  if p_prev is not null and r.status <> p_prev then raise exception 'الطلب تحدّث من موظف ثاني (%). حدّث الصفحة', coalesce(nullif(r.employee, ''), 'غير محدد'); end if;
  inq := r.sheet = 'الاستعلام عن موعد';
  has_opts := exists (select 1 from public.opd_es_notes where sheet = r.sheet);
  ok := n = '' or n = r.staff_note or exists (select 1 from public.opd_es_notes where sheet = r.sheet and public.opd_es_clean_(note) = n)
     or (inq and (n = 'لا يوجد موعد' or public.opd_es_appt_ok_(n) or n in ('تم تحديث رقم جوالكم في الملف الطبي إلى الرقم الجديد','تعذر تحديث رقم الجوال إلكترونياً، نأمل مراجعة استقبال العيادات الخارجية مع الهوية الوطنية')))
     or (r.sheet in ('تجديد الموعد','تعديل الموعد') and p_status = 'لم يتم' and public.opd_es_appt_ok_(n));
  if not has_opts and not inq then n := ''; ok := true; end if;
  if not ok then raise exception 'اختر الملاحظة من القائمة'; end if;

  to_msg := n <> '' and r.sheet <> 'إلغاء الموعد' and (p_status = 'لم يتم' or inq);
  fin := p_status = 'تم' or to_msg or r.sheet = 'إلغاء الموعد';
  update public.opd_es_requests set status = p_status, staff_note = n, employee = a, updated_at = now(),
    final_at = case when fin then coalesce(final_at, now()) end where ref = r.ref;
  if to_msg then
    k := r.sheet || '#RAW#' || r.ref;
    insert into public.opd_es_messages (key, ref, service, ts, name, mobile, clinic, note) values (k, r.ref, r.sheet, r.created_at, r.name, r.mobile, r.clinic, n)
    on conflict (key) do update set note = excluded.note, copied_at = now(), updated_at = now(),
      -- ملاحظة جديدة بعد الإرسال: ترجع الرسالة غير مرسلة علشان توصل المراجع
      status = case when public.opd_es_messages.note <> excluded.note then '' else public.opd_es_messages.status end,
      sent_at = case when public.opd_es_messages.note <> excluded.note then null else public.opd_es_messages.sent_at end;
  end if;
  insert into public.opd_es_events (ref, actor, action, before, after) values (r.ref, a, 'update',
    jsonb_build_object('status', r.status, 'note', r.staff_note, 'employee', r.employee), jsonb_build_object('status', p_status, 'note', n, 'employee', a));
  return jsonb_build_object('saved', true, 'message', to_msg);
end $$;

create or replace function public.opd_es_msg(p_id bigint, p_key text, p_status text, p_actor text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m public.opd_es_messages; a text := public.opd_es_clean_(p_actor, 80); st text := btrim(coalesce(p_status, ''));
begin
  if a = '' then raise exception 'تعذر تحديد اسم الموظف من الحساب'; end if;
  select * into m from public.opd_es_messages where id = p_id and key = p_key for update;
  if not found then raise exception 'الرسالة غير موجودة'; end if;
  update public.opd_es_messages set status = st, employee = a, updated_at = now(), sent_at = case when st <> '' then now() end,
    sla_hours = case when st <> '' then round(extract(epoch from now() - copied_at)::numeric / 3600, 1) end where id = m.id;
  insert into public.opd_es_events (ref, msg_key, actor, action, before, after) values (m.ref, m.key, a, 'message',
    jsonb_build_object('status', m.status, 'employee', m.employee), jsonb_build_object('status', st, 'employee', a));
  return jsonb_build_object('saved', true);
end $$;

-- صفوف المراجع للمساعد: السكربت يطبّق عليها نفس شروط التحقق الحالية (الجوال والميلاد)
create or replace function public.opd_es_by_nid(p_nid text, p_days int default 90) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('ref', ref, 'sheet', sheet, 'service', service, 'ts', created_at, 'name', name, 'nid', nid, 'dob', dob, 'mobile', mobile, 'clinic', clinic,
    'doctor', doctor, 'apptDate', appt_date, 'notes', notes, 'status', status, 'staffNote', staff_note, 'employee', employee) order by created_at desc), '[]'::jsonb)
  from public.opd_es_requests where nid = p_nid and p_nid ~ '^[12]\d{9}$' and created_at > now() - make_interval(days => p_days);
$$;

-- تحديث الشيت آخر اليوم: كل ما تغيّر بعد آخر نقل
create or replace function public.opd_es_export(p_since timestamptz) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('at', now(),
    'requests', coalesce((select jsonb_agg(to_jsonb(r) - 'idem_key' order by r.ref) from public.opd_es_requests r where r.updated_at >= p_since), '[]'::jsonb),
    'messages', coalesce((select jsonb_agg(to_jsonb(m) order by m.id) from public.opd_es_messages m where m.updated_at >= p_since), '[]'::jsonb));
$$;

-- نقل طلبات الشيت الحالية بأرقامها. يُعاد بأمان قبل التشغيل، ويرفض بعده علشان ما يكتب فوق شغل الموظفين
create or replace function public.opd_es_import(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a int; b int;
begin
  if (select live from public.opd_es_settings where id = 1) then raise exception 'النقل مقفل بعد التشغيل'; end if;
  insert into public.opd_es_requests (ref, sheet, service, source, created_at, name, nid, dob, mobile, clinic, period, doctor, reason, appt_date, notes, employer, visit_date, arrival, end_time, status, staff_note, employee, final_at, extra, updated_at)
  select x->>'ref', x->>'sheet', coalesce(x->>'service', ''), 'الشيت', (x->>'ts')::timestamptz, coalesce(x->>'name', ''), coalesce(x->>'nid', ''), coalesce(x->>'dob', ''), coalesce(x->>'mobile', ''),
    coalesce(x->>'clinic', ''), coalesce(x->>'period', ''), coalesce(x->>'doctor', ''), coalesce(x->>'reason', ''), coalesce(x->>'apptDate', ''), coalesce(x->>'notes', ''), coalesce(x->>'employer', ''),
    coalesce(x->>'visitDate', ''), coalesce(x->>'arrival', ''), coalesce(x->>'endTime', ''), case when x->>'status' in ('تم','لم يتم') then x->>'status' else '' end, coalesce(x->>'staffNote', ''), coalesce(x->>'employee', ''),
    case when x->>'status' = 'تم' or (x->>'status' = 'لم يتم' and (coalesce(x->>'staffNote', '') <> '' or x->>'sheet' = 'إلغاء الموعد')) then coalesce(nullif(x->>'changed', '')::timestamptz, (x->>'ts')::timestamptz) end,
    case when coalesce(x->>'status', '') not in ('', 'تم', 'لم يتم') then jsonb_build_object('oldStatus', x->>'status') else '{}'::jsonb end, 'epoch'
  from jsonb_array_elements(coalesce(p->'requests', '[]'::jsonb)) x
  on conflict (ref) do update set status = excluded.status, staff_note = excluded.staff_note, employee = excluded.employee, final_at = excluded.final_at, extra = excluded.extra
    where public.opd_es_requests.sheet = excluded.sheet;
  get diagnostics a = row_count;
  insert into public.opd_es_messages (key, ref, service, copied_at, ts, name, mobile, clinic, note, status, employee, sent_at, sla_hours, updated_at)
  select x->>'key', (select q.ref from public.opd_es_requests q where q.ref = x->>'ref'), split_part(x->>'key', '#', 1), (x->>'copied')::timestamptz, coalesce(nullif(x->>'ts', ''), x->>'copied')::timestamptz,
    coalesce(x->>'name', ''), coalesce(x->>'mobile', ''), coalesce(x->>'clinic', ''), coalesce(x->>'note', ''),
    case when x->>'status' in ('تم','لم يتم','لا يوجد واتساب (الرجاء التواصل هاتفياً)') then x->>'status' else '' end, coalesce(x->>'employee', ''),
    coalesce(nullif(x->>'sentAt', '')::timestamptz, case when x->>'status' = 'تم' then (x->>'copied')::timestamptz end), nullif(x->>'sla', '')::numeric, 'epoch'
  from jsonb_array_elements(coalesce(p->'messages', '[]'::jsonb)) x
  on conflict (key) do update set note = excluded.note, status = excluded.status, employee = excluded.employee, sent_at = excluded.sent_at, copied_at = excluded.copied_at;
  get diagnostics b = row_count;
  return jsonb_build_object('ok', true, 'requests', a, 'messages', b);
end $$;

create or replace function public.opd_es_gate_ok(p_hash text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select gate_hash = p_hash from public.opd_es_settings where id = 1 and length(gate_hash) = 64), false);
$$;

-- أعداد وأرقام المفتوح للمطابقة مع الشيت قبل التشغيل
create or replace function public.opd_es_check() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('total', (select count(*) from public.opd_es_requests), 'messages', (select count(*) from public.opd_es_messages),
    'open', coalesce((select jsonb_agg(sheet || '#' || ref order by sheet || '#' || ref collate "C") from public.opd_es_requests where final_at is null), '[]'::jsonb),
    'unsent', coalesce((select jsonb_agg(key order by key collate "C") from public.opd_es_messages where status <> 'تم'), '[]'::jsonb));
$$;

create or replace function public.opd_es_go_live(p_live boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  update public.opd_es_settings set live = p_live, updated_at = now() where id = 1;
  insert into public.opd_es_events (actor, action, after) values ('النظام', 'live', to_jsonb(p_live));
  return jsonb_build_object('ok', true, 'live', p_live);
end $$;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'opd\_es\_%' and p.proname <> 'opd_es_register' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
