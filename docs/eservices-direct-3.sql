-- الحفظ المباشر، الجزء الثالث (بعد eservices-direct-2.sql): إصلاحات مراجعة الجودة 27-12-2026
-- الطلب المقفل ما يتغير فوق تعديل زميل، ورسالة الاعتذار تنسحب عند التصحيح، وحالة الطلبات المعلقة تظهر في الصفحة، وتواريخ الميلاد بيومها الصحيح
alter table public.opd_es_settings add column if not exists queue jsonb, add column if not exists queue_at timestamptz;
create index if not exists opd_es_requests_emp on public.opd_es_requests (employee) where employee <> '';

create or replace function public.opd_es_by_nid(p_nid text, p_days int default 90) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('ref', ref, 'sheet', sheet, 'service', service, 'ts', created_at, 'name', name, 'nid', nid, 'dob', dob, 'mobile', mobile, 'clinic', clinic,
    'doctor', doctor, 'apptDate', appt_date, 'visitDate', visit_date, 'notes', notes, 'status', status, 'staffNote', staff_note, 'employee', employee,
    'fp', coalesce(extra->>'fp', ''), 'temp', coalesce(extra->>'temp', ''), 'hidden', coalesce(extra->>'hidden', '') = 'true', 'key', coalesce(idem_key, ''),
    'noteOk', staff_note <> '' and exists (select 1 from public.opd_es_notes n where n.sheet = r.sheet and public.opd_es_clean_(n.note) = staff_note)) order by created_at desc), '[]'::jsonb)
  from public.opd_es_requests r where nid = p_nid and p_nid ~ '^[12]\d{9}$' and (p_days is null or created_at > now() - make_interval(days => p_days));
$$;

create or replace function public.opd_es_list() returns jsonb
language sql stable security definer set search_path = '' as $$
  with sv(name, i) as (values ('تجديد الموعد',1),('إعادة جدولة تعطل النظام',2),('تعديل الموعد',3),('إلغاء الموعد',4),('الاستعلام عن موعد',5),('إثبات المراجعة',6))
  select jsonb_build_object('at', now(), 'statuses', jsonb_build_array('تم','لم يتم'),
    'queue', (select coalesce(q.queue, '{}'::jsonb) || jsonb_build_object('at', q.queue_at) from public.opd_es_settings q where q.id = 1),
    'msgStatuses', jsonb_build_array('تم','لم يتم','لا يوجد واتساب (الرجاء التواصل هاتفياً)'),
    'services', (select jsonb_object_agg(sv.name, coalesce((select jsonb_agg(jsonb_build_object(
        'row', r.ref, 'raw', r.ref, 'v', r.updated_at::text, 'ts', r.created_at, 'service', r.service, 'reason', r.reason, 'name', r.name, 'nid', r.nid, 'dob', r.dob, 'mobile', r.mobile,
        'clinic', r.clinic, 'period', r.period, 'apptDate', r.appt_date, 'doctor', r.doctor, 'notes', r.notes, 'status', r.status, 'employee', r.employee,
        'staffNote', r.staff_note, 'changed', coalesce(r.final_at::text, ''), 'employer', r.employer, 'visitDate', r.visit_date, 'arrival', r.arrival, 'endTime', r.end_time,
        'verify', coalesce(r.extra->>'verify', '')) order by r.created_at, r.ref)
      from public.opd_es_requests r where r.sheet = sv.name and coalesce(r.extra->>'hidden', '') <> 'true' and (r.final_at is null or r.final_at > now() - interval '24 hours')), '[]'::jsonb)) from sv),
    'noteOptions', (select jsonb_object_agg(sv.name, coalesce((select jsonb_agg(n.note order by n.sort, n.note) from public.opd_es_notes n where n.sheet = sv.name), '[]'::jsonb)) from sv),
    'clinics', coalesce((select jsonb_agg(c order by c) from (select distinct clinic c from public.opd_es_requests where clinic <> '' and created_at > now() - interval '90 days') q), '[]'::jsonb),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('row', m.id, 'key', m.key, 'copied', m.copied_at, 'ts', m.ts, 'name', m.name, 'mobile', m.mobile, 'clinic', m.clinic,
        'note', m.note, 'status', m.status, 'employee', m.employee, 'sentAt', coalesce(m.sent_at::text, ''), 'sla', coalesce(m.sla_hours::text, ''), 'service', split_part(m.key, '#', 1),
        'phone', case when m.mobile ~ '^05\d{8}$' then '966' || substr(m.mobile, 2) else '' end, 'badPhone', m.mobile !~ '^05\d{8}$') order by m.id)
      from public.opd_es_messages m where not m.hidden and not (m.status = 'تم' and m.sent_at < now() - interval '24 hours')), '[]'::jsonb));
$$;

-- النسخة تتغير مع كل حفظ (p_ver)، والصفحة القديمة اللي ما ترسلها تبقى على فحص الحالة (p_prev)
drop function if exists public.opd_es_update(text, text, text, text, text, text);
create or replace function public.opd_es_update(p_ref text, p_sheet text, p_status text, p_note text, p_actor text, p_prev text default null, p_ver text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r public.opd_es_requests; n text := public.opd_es_clean_(p_note); a text := public.opd_es_clean_(p_actor, 80);
  has_opts boolean; ok boolean; inq boolean; to_msg boolean; fin boolean; k text;
begin
  if a = '' then raise exception 'تعذر تحديد اسم الموظف من الحساب'; end if;
  if coalesce(p_status, '') not in ('تم','لم يتم') then raise exception 'اختر الحالة: تم أو لم يتم'; end if;
  select * into r from public.opd_es_requests where ref = p_ref and sheet = p_sheet for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  -- موظف ثاني خلّصه قبلك: ما نكتب فوقه
  if (p_ver is not null and r.updated_at <> p_ver::timestamptz) or (p_ver is null and p_prev is not null and r.status <> p_prev) then raise exception 'الطلب تحدّث من موظف ثاني (%). حدّث الصفحة', coalesce(nullif(r.employee, ''), 'غير محدد'); end if;
  inq := r.sheet = 'الاستعلام عن موعد';
  has_opts := exists (select 1 from public.opd_es_notes where sheet = r.sheet);
  ok := n = '' or n = r.staff_note or exists (select 1 from public.opd_es_notes where sheet = r.sheet and public.opd_es_clean_(note) = n)
     or (inq and (n = 'لا يوجد موعد' or public.opd_es_appt_ok_(n) or n in ('تم تحديث رقم جوالكم في الملف الطبي إلى الرقم الجديد','تعذر تحديث رقم الجوال إلكترونياً، نأمل مراجعة استقبال العيادات الخارجية مع الهوية الوطنية')))
     or (r.sheet in ('تجديد الموعد','إعادة جدولة تعطل النظام','تعديل الموعد') and p_status = 'لم يتم' and public.opd_es_appt_ok_(n));
  if not has_opts and not inq then n := ''; ok := true; end if;
  if not ok then raise exception 'اختر الملاحظة من القائمة'; end if;

  to_msg := n <> '' and r.sheet <> 'إلغاء الموعد' and (p_status = 'لم يتم' or inq);
  fin := p_status = 'تم' or to_msg or r.sheet = 'إلغاء الموعد';
  update public.opd_es_requests set status = p_status, staff_note = n, employee = a, updated_at = now(), extra = extra - 'hidden' - 'noFinal',
    final_at = case when fin then coalesce(final_at, now()) end where ref = r.ref;
  if to_msg then
    k := r.sheet || '#RAW#' || r.ref;
    insert into public.opd_es_messages (key, ref, service, ts, name, mobile, clinic, note) values (k, r.ref, r.sheet, r.created_at, r.name, r.mobile, r.clinic, n)
    on conflict (key) do update set note = excluded.note, copied_at = now(), updated_at = now(), hidden = false,
      -- ملاحظة جديدة بعد الإرسال: ترجع الرسالة غير مرسلة علشان توصل المراجع
      status = case when public.opd_es_messages.note <> excluded.note then '' else public.opd_es_messages.status end,
      sent_at = case when public.opd_es_messages.note <> excluded.note then null else public.opd_es_messages.sent_at end;
  else
    -- تصحيح إلى «تم»: رسالة الاعتذار اللي ما انرسلت تنسحب من السجل
    update public.opd_es_messages set hidden = true, updated_at = now() where key = r.sheet || '#RAW#' || r.ref and status <> 'تم' and not hidden;
  end if;
  insert into public.opd_es_events (ref, actor, action, before, after) values (r.ref, a, 'update',
    jsonb_build_object('status', r.status, 'note', r.staff_note, 'employee', r.employee), jsonb_build_object('status', p_status, 'note', n, 'employee', a));
  return jsonb_build_object('saved', true, 'message', to_msg);
end $$;

drop function if exists public.opd_es_msg(bigint, text, text, text);
create or replace function public.opd_es_msg(p_id bigint, p_key text, p_status text, p_actor text, p_prev text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m public.opd_es_messages; a text := public.opd_es_clean_(p_actor, 80); st text := btrim(coalesce(p_status, ''));
begin
  if a = '' then raise exception 'تعذر تحديد اسم الموظف من الحساب'; end if;
  select * into m from public.opd_es_messages where id = p_id and key = p_key for update;
  if not found then raise exception 'الرسالة غير موجودة'; end if;
  if m.hidden then raise exception 'الرسالة انسحبت لأن الطلب تغيّر إلى «تم». حدّث الصفحة'; end if;
  if p_prev is not null and m.status <> p_prev then raise exception 'الرسالة تحدّثت من موظف ثاني (%). حدّث الصفحة', coalesce(nullif(m.employee, ''), 'غير محدد'); end if;
  update public.opd_es_messages set status = st, employee = a, updated_at = now(), sent_at = case when st <> '' then now() end,
    sla_hours = case when st <> '' then round(extract(epoch from now() - copied_at)::numeric / 3600, 1) end where id = m.id;
  insert into public.opd_es_events (ref, msg_key, actor, action, before, after) values (m.ref, m.key, a, 'message',
    jsonb_build_object('status', m.status, 'employee', m.employee), jsonb_build_object('status', st, 'employee', a));
  return jsonb_build_object('saved', true);
end $$;

-- تقرير السكربت كل 10 دقائق: كم طلب معلّق وكم مرفوض (أعداد فقط). إذا انقطع التقرير تنبّه الصفحة
create or replace function public.opd_es_queue(p jsonb) returns jsonb
language sql security definer set search_path = '' as $$
  update public.opd_es_settings set queue_at = now(), queue = jsonb_build_object('pending', coalesce((p->>'pending')::int, 0), 'rejected', coalesce((p->>'rejected')::int, 0), 'oldest', nullif(p->>'oldest', '')) where id = 1
  returning jsonb_build_object('ok', true);
$$;

-- تحديث الشيت: مع مفتاح الطلب، وتعديلات الملاحظات (للرجوع)
create or replace function public.opd_es_export(p_since timestamptz) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('at', now(),
    'requests', coalesce((select jsonb_agg(to_jsonb(r) order by r.ref) from public.opd_es_requests r where r.updated_at >= p_since), '[]'::jsonb),
    'messages', coalesce((select jsonb_agg(to_jsonb(m) order by m.id) from public.opd_es_messages m where m.updated_at >= p_since), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('sheet', e.before->>'sheet', 'previous', e.before->>'note', 'note', e.after->>'note') order by e.id) from public.opd_es_events e where e.action = 'editNote'), '[]'::jsonb));
$$;

-- تاريخ منقول من خلية تاريخ كان ينحفظ بتوقيت عالمي (ناقص يوم). يرجع ليومه في الرياض. قيم الوقت الخاطئة في 1899 و1900 ما تنلمس
create or replace function public.opd_es_day_(v text) returns text language sql stable set search_path = '' as $$
  select case when v ~ '^\d{4}-\d\d-\d\dT(21:00:00|20:53:08)\.000Z$' and v !~ '^0000' then to_char(v::timestamptz at time zone 'Asia/Riyadh', 'YYYY-MM-DD') else v end;
$$;
update public.opd_es_requests set dob = public.opd_es_day_(dob), appt_date = public.opd_es_day_(appt_date), updated_at = case when updated_at > 'epoch' then now() else updated_at end
  where public.opd_es_day_(dob) <> dob or public.opd_es_day_(appt_date) <> appt_date;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'opd\_es\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
