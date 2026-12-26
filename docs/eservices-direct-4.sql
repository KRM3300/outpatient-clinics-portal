-- الحفظ المباشر، الجزء الرابع (بعد eservices-direct-3.sql): الرجوع للشيت بدون ضياع ولا تكرار (إعادة فحص الجودة 27-12-2026)
-- إذا انطفى live تنقفل المنصة عن أي طلب أو حفظ: الطلب يرجع للسكربت «معلّق» وينزل في الشيت، والموظف تطلع له رسالة
create or replace function public.opd_es_live_() returns void
language plpgsql security definer set search_path = '' as $$
begin
  -- for share: الإطفاء ينتظر أي حفظ بدأ قبله، واللي بعده ينرفض
  perform 1 from public.opd_es_settings where id = 1 and live for share;
  if not found then raise exception 'انتقلت الخدمة للشيت. حدّث الصفحة وأعد الحفظ'; end if;
end $$;

create or replace function public.opd_es_submit(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c text; s text; sh text; k text; r public.opd_es_requests; nm text; mb text; ni text; bd text; cl text; nt text;
begin
  perform public.opd_es_live_();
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

create or replace function public.opd_es_update(p_ref text, p_sheet text, p_status text, p_note text, p_actor text, p_prev text default null, p_ver text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r public.opd_es_requests; n text := public.opd_es_clean_(p_note); a text := public.opd_es_clean_(p_actor, 80);
  has_opts boolean; ok boolean; inq boolean; to_msg boolean; fin boolean; k text;
begin
  perform public.opd_es_live_();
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

  -- طلب نزل في الشيت برقم مؤقت وقت الانقطاع: رسالته بمفتاحه المؤقت، فنحدّثها هي
  k := coalesce((select x.key from public.opd_es_messages x where x.key = r.sheet || '#RAW#' || (r.extra->>'temp')), r.sheet || '#RAW#' || r.ref);
  to_msg := n <> '' and r.sheet <> 'إلغاء الموعد' and (p_status = 'لم يتم' or inq);
  fin := p_status = 'تم' or to_msg or r.sheet = 'إلغاء الموعد';
  update public.opd_es_requests set status = p_status, staff_note = n, employee = a, updated_at = now(), extra = extra - 'hidden' - 'noFinal',
    final_at = case when fin then coalesce(final_at, now()) end where ref = r.ref;
  if to_msg then
    insert into public.opd_es_messages (key, ref, service, ts, name, mobile, clinic, note) values (k, r.ref, r.sheet, r.created_at, r.name, r.mobile, r.clinic, n)
    on conflict (key) do update set note = excluded.note, copied_at = now(), updated_at = now(), hidden = false,
      -- ملاحظة جديدة بعد الإرسال: ترجع الرسالة غير مرسلة علشان توصل المراجع
      status = case when public.opd_es_messages.note <> excluded.note then '' else public.opd_es_messages.status end,
      sent_at = case when public.opd_es_messages.note <> excluded.note then null else public.opd_es_messages.sent_at end;
  else
    -- تصحيح إلى «تم»: رسالة الاعتذار اللي ما انرسلت تنسحب من السجل
    update public.opd_es_messages set hidden = true, updated_at = now() where key = k and status <> 'تم' and not hidden;
  end if;
  insert into public.opd_es_events (ref, actor, action, before, after) values (r.ref, a, 'update',
    jsonb_build_object('status', r.status, 'note', r.staff_note, 'employee', r.employee), jsonb_build_object('status', p_status, 'note', n, 'employee', a));
  return jsonb_build_object('saved', true, 'message', to_msg);
end $$;

drop function if exists public.opd_es_msg(bigint, text, text, text, text);
create or replace function public.opd_es_msg(p_id bigint, p_key text, p_status text, p_actor text, p_prev text default null, p_ver text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m public.opd_es_messages; a text := public.opd_es_clean_(p_actor, 80); st text := btrim(coalesce(p_status, ''));
begin
  perform public.opd_es_live_();
  if a = '' then raise exception 'تعذر تحديد اسم الموظف من الحساب'; end if;
  select * into m from public.opd_es_messages where id = p_id and key = p_key for update;
  if not found then raise exception 'الرسالة غير موجودة'; end if;
  if m.hidden then raise exception 'الرسالة انسحبت لأن الطلب تغيّر إلى «تم». حدّث الصفحة'; end if;
  if (p_ver is not null and m.updated_at <> p_ver::timestamptz) or (p_ver is null and p_prev is not null and m.status <> p_prev) then raise exception 'الرسالة تحدّثت من موظف ثاني (%). حدّث الصفحة', coalesce(nullif(m.employee, ''), 'غير محدد'); end if;
  update public.opd_es_messages set status = st, employee = a, updated_at = now(), sent_at = case when st <> '' then now() end,
    sla_hours = case when st <> '' then round(extract(epoch from now() - copied_at)::numeric / 3600, 1) end where id = m.id;
  insert into public.opd_es_events (ref, msg_key, actor, action, before, after) values (m.ref, m.key, a, 'message',
    jsonb_build_object('status', m.status, 'employee', m.employee), jsonb_build_object('status', st, 'employee', a));
  return jsonb_build_object('saved', true);
end $$;

create or replace function public.opd_es_put_msg(p_key text, p_name text, p_mobile text, p_clinic text, p_note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n text := public.opd_es_clean_(p_note); k text := btrim(p_key); i int := 1;
begin
  perform public.opd_es_live_();
  if length(k) < 5 or public.opd_es_clean_(p_name) = '' or n = '' then return jsonb_build_object('ok', false, 'error', 'بيانات الرسالة ناقصة'); end if;
  if p_mobile !~ '^05\d{8}$' then return jsonb_build_object('ok', false, 'error', 'رقم الجوال غير صحيح'); end if;
  perform pg_advisory_xact_lock(hashtext(k));
  if exists (select 1 from public.opd_es_messages where (key = k or starts_with(key, k || '#')) and status <> 'تم' and note = n) then return jsonb_build_object('ok', true, 'data', jsonb_build_object('added', false)); end if;
  while exists (select 1 from public.opd_es_messages where key = k) loop i := i + 1; k := btrim(p_key) || '#' || i; end loop;
  insert into public.opd_es_messages (key, service, name, mobile, clinic, note) values (k, split_part(k, '#', 1), public.opd_es_clean_(p_name, 120), p_mobile, public.opd_es_clean_(p_clinic, 80), n);
  return jsonb_build_object('ok', true, 'data', jsonb_build_object('added', true));
end $$;

create or replace function public.opd_es_edit_note(p_sheet text, p_prev text, p_note text, p_actor text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n text := public.opd_es_clean_(p_note, 501);
begin
  perform public.opd_es_live_();
  if n = '' or length(n) > 500 or n like '=%' then raise exception 'أدخل ملاحظة نصية من ١ إلى ٥٠٠ حرف'; end if;
  if n <> public.opd_es_clean_(p_prev) and exists (select 1 from public.opd_es_notes where sheet = p_sheet and public.opd_es_clean_(note) = n) then raise exception 'هذه الصيغة موجودة أو محجوزة لرد الاستعلام'; end if;
  if p_sheet = 'الاستعلام عن موعد' and 'لا يوجد موعد' in (n, public.opd_es_clean_(p_prev)) then raise exception 'هذه الصيغة موجودة أو محجوزة لرد الاستعلام'; end if;
  update public.opd_es_notes set note = n where sheet = p_sheet and public.opd_es_clean_(note) = public.opd_es_clean_(p_prev);
  if not found then raise exception 'تغيّرت الملاحظة. حدّث الصفحة ثم حاول مجددًا'; end if;
  insert into public.opd_es_events (actor, action, before, after) values (p_actor, 'editNote', jsonb_build_object('sheet', p_sheet, 'note', p_prev), jsonb_build_object('note', n));
  return jsonb_build_object('options', (select jsonb_agg(note order by sort, note) from public.opd_es_notes where sheet = p_sheet));
end $$;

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
    'messages', coalesce((select jsonb_agg(jsonb_build_object('row', m.id, 'key', m.key, 'v', m.updated_at::text, 'copied', m.copied_at, 'ts', m.ts, 'name', m.name, 'mobile', m.mobile, 'clinic', m.clinic,
        'note', m.note, 'status', m.status, 'employee', m.employee, 'sentAt', coalesce(m.sent_at::text, ''), 'sla', coalesce(m.sla_hours::text, ''), 'service', split_part(m.key, '#', 1),
        'phone', case when m.mobile ~ '^05\d{8}$' then '966' || substr(m.mobile, 2) else '' end, 'badPhone', m.mobile !~ '^05\d{8}$') order by m.id)
      from public.opd_es_messages m where not m.hidden and not (m.status = 'تم' and m.sent_at < now() - interval '24 hours')), '[]'::jsonb));
$$;

create or replace function public.opd_es_import(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a int; b int;
begin
  if (select live from public.opd_es_settings where id = 1) then raise exception 'النقل مقفل بعد التشغيل'; end if;
  insert into public.opd_es_requests (ref, sheet, service, source, created_at, name, nid, dob, mobile, clinic, period, doctor, reason, appt_date, notes, employer, visit_date, arrival, end_time, status, staff_note, employee, final_at, idem_key, extra, updated_at)
  select x->>'ref', x->>'sheet', coalesce(x->>'service', ''), coalesce(nullif(x->>'source', ''), 'صفحة المريض'), (x->>'ts')::timestamptz, coalesce(x->>'name', ''), coalesce(x->>'nid', ''), coalesce(x->>'dob', ''), coalesce(x->>'mobile', ''),
    coalesce(x->>'clinic', ''), coalesce(x->>'period', ''), coalesce(x->>'doctor', ''), coalesce(x->>'reason', ''), coalesce(x->>'apptDate', ''), coalesce(x->>'notes', ''), coalesce(x->>'employer', ''),
    coalesce(x->>'visitDate', ''), coalesce(x->>'arrival', ''), coalesce(x->>'endTime', ''), case when x->>'status' in ('تم','لم يتم') then x->>'status' else '' end, coalesce(x->>'staffNote', ''), coalesce(x->>'employee', ''),
    case when x->>'hidden' = 'true' or x->>'status' = 'تم' or (x->>'status' = 'لم يتم' and (coalesce(x->>'staffNote', '') <> '' or x->>'sheet' = 'إلغاء الموعد')) then coalesce(nullif(x->>'changed', '')::timestamptz, (x->>'ts')::timestamptz) end,
    case when nullif(x->>'key', '') is not null and not exists (select 1 from public.opd_es_requests z where z.idem_key = x->>'key' and z.ref <> x->>'ref') then x->>'key' end,
    jsonb_strip_nulls(jsonb_build_object('oldStatus', case when coalesce(x->>'status', '') not in ('', 'تم', 'لم يتم') then x->>'status' end, 'fp', nullif(x->>'fp', ''), 'requester', nullif(x->>'requester', ''),
      'verify', nullif(x->>'verify', ''), 'hidden', nullif(x->>'hidden', ''), 'noFinal', case when coalesce(x->>'changed', '') = '' then 'true' end)), 'epoch'
  from jsonb_array_elements(coalesce(p->'requests', '[]'::jsonb)) x
  on conflict (ref) do update set status = excluded.status, staff_note = excluded.staff_note, employee = excluded.employee, final_at = excluded.final_at, extra = (public.opd_es_requests.extra - 'hidden' - 'noFinal' - 'oldStatus') || excluded.extra
    where public.opd_es_requests.sheet = excluded.sheet;
  get diagnostics a = row_count;
  insert into public.opd_es_messages (key, ref, service, copied_at, ts, name, mobile, clinic, note, status, employee, sent_at, sla_hours, hidden, updated_at)
  select x->>'key', (select q.ref from public.opd_es_requests q where q.ref = x->>'ref'), split_part(x->>'key', '#', 1), (x->>'copied')::timestamptz, coalesce(nullif(x->>'ts', ''), x->>'copied')::timestamptz,
    coalesce(x->>'name', ''), coalesce(x->>'mobile', ''), coalesce(x->>'clinic', ''), coalesce(x->>'note', ''),
    case when x->>'status' in ('تم','لم يتم','لا يوجد واتساب (الرجاء التواصل هاتفياً)') then x->>'status' else '' end, coalesce(x->>'employee', ''),
    coalesce(nullif(x->>'sentAt', '')::timestamptz, case when x->>'status' = 'تم' then (x->>'copied')::timestamptz end), nullif(x->>'sla', '')::numeric, coalesce(x->>'hidden', '') = 'true', 'epoch'
  from jsonb_array_elements(coalesce(p->'messages', '[]'::jsonb)) x
  on conflict (key) do update set note = excluded.note, status = excluded.status, employee = excluded.employee, sent_at = excluded.sent_at, copied_at = excluded.copied_at, hidden = excluded.hidden;
  get diagnostics b = row_count;
  return jsonb_build_object('ok', true, 'requests', a, 'messages', b);
end $$;

-- الرسائل المنسحبة ما تنزل في الشيت، فلا تدخل في المقارنة قبل التحويل
create or replace function public.opd_es_check() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('total', (select count(*) from public.opd_es_requests), 'messages', (select count(*) from public.opd_es_messages where not hidden),
    'open', coalesce((select jsonb_agg(sheet || '#' || ref order by sheet || '#' || ref collate "C") from public.opd_es_requests where final_at is null), '[]'::jsonb),
    'unsent', coalesce((select jsonb_agg(key order by key collate "C") from public.opd_es_messages where status <> 'تم' and not hidden), '[]'::jsonb));
$$;

-- وقت التحويل من القاعدة نفسها: بداية حساب «آخر نقل»
create or replace function public.opd_es_go_live(p_live boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  update public.opd_es_settings set live = p_live, updated_at = now() where id = 1;
  insert into public.opd_es_events (actor, action, after) values ('النظام', 'live', to_jsonb(p_live));
  return jsonb_build_object('ok', true, 'live', p_live, 'at', now());
end $$;

-- was = حالة الصف في الشيت وقت آخر نقل (p_last)، علشان بعد الرجوع الطارئ ما نكتب فوق شغل الموظف في الشيت
drop function if exists public.opd_es_export(timestamptz);
create or replace function public.opd_es_export(p_since timestamptz, p_last timestamptz default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('at', now(),
    'requests', coalesce((select jsonb_agg(to_jsonb(r) || case when p_last is null then '{}'::jsonb else jsonb_build_object('was', coalesce(
        (select e.before from public.opd_es_events e where e.ref = r.ref and e.action = 'update' and e.at >= p_last order by e.id limit 1),
        jsonb_build_object('status', r.status, 'note', r.staff_note, 'employee', r.employee))) end order by r.ref) from public.opd_es_requests r where r.updated_at >= p_since), '[]'::jsonb),
    'messages', coalesce((select jsonb_agg(to_jsonb(m) || case when p_last is null then '{}'::jsonb else jsonb_build_object('was', coalesce(
        (select e.before from public.opd_es_events e where e.msg_key = m.key and e.action = 'message' and e.at >= p_last order by e.id limit 1),
        jsonb_build_object('status', m.status, 'employee', m.employee))) end order by m.id) from public.opd_es_messages m where m.updated_at >= p_since), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('sheet', e.before->>'sheet', 'previous', e.before->>'note', 'note', e.after->>'note') order by e.id) from public.opd_es_events e where e.action = 'editNote'), '[]'::jsonb));
$$;
create index if not exists opd_es_events_ref on public.opd_es_events (ref, id);
create index if not exists opd_es_events_msg on public.opd_es_events (msg_key, id) where msg_key is not null;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'opd\_es\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
