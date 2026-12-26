-- الحفظ المباشر، الجزء الثاني (بعد eservices-direct.sql): المساعد، رسائل باقي الخدمات، البحث، الملاحظات، المؤشرات، والصفوف المخفية
alter table public.opd_es_messages add column if not exists hidden boolean not null default false;
alter table public.opd_es_settings add column if not exists adv jsonb, add column if not exists adv_at timestamptz;

-- صفوف المراجع للمساعد (p_days = null: كل المدة، لمعرفة الجوالات السابقة)
create or replace function public.opd_es_by_nid(p_nid text, p_days int default 90) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('ref', ref, 'sheet', sheet, 'service', service, 'ts', created_at, 'name', name, 'nid', nid, 'dob', dob, 'mobile', mobile, 'clinic', clinic,
    'doctor', doctor, 'apptDate', appt_date, 'visitDate', visit_date, 'notes', notes, 'status', status, 'staffNote', staff_note, 'employee', employee,
    'fp', coalesce(extra->>'fp', ''), 'temp', coalesce(extra->>'temp', ''), 'key', coalesce(idem_key, ''),
    'noteOk', staff_note <> '' and exists (select 1 from public.opd_es_notes n where n.sheet = r.sheet and public.opd_es_clean_(n.note) = staff_note)) order by created_at desc), '[]'::jsonb)
  from public.opd_es_requests r where nid = p_nid and p_nid ~ '^[12]\d{9}$' and (p_days is null or created_at > now() - make_interval(days => p_days));
$$;

-- اسم الموظف بنفس كتابته السابقة إذا تطابق أول اسم وآخر اسم مع واحد فقط، علشان الإنتاجية ما تنقسم
create or replace function public.opd_es_norm_(v text) returns text language sql immutable set search_path = '' as $$
  select btrim(regexp_replace(translate(coalesce(v, ''), 'أإآةى', 'اااهي'), '\s+', ' ', 'g')) $$;
create or replace function public.opd_es_actor(p_name text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare n text := public.opd_es_clean_(p_name, 80); k text := public.opd_es_norm_(p_name); f text; l text; hit text[];
begin
  f := split_part(k, ' ', 1); l := regexp_replace(k, '^.* ', '');
  if f = '' or f = l then return n; end if;
  select array_agg(e) into hit from (select distinct employee e from public.opd_es_requests where employee <> '') q
    where split_part(public.opd_es_norm_(e), ' ', 1) = f and regexp_replace(public.opd_es_norm_(e), '^.* ', '') = l;
  if n = any (coalesce(hit, '{}')) or array_length(hit, 1) is distinct from 1 then return n; end if;
  return hit[1];
end $$;

-- رسالة من خدمة ثانية (طلبات الحجز، حجز موعد إضافي): نفس الملاحظة ما تتكرر ما دامت ما انرسلت
create or replace function public.opd_es_put_msg(p_key text, p_name text, p_mobile text, p_clinic text, p_note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n text := public.opd_es_clean_(p_note); k text := btrim(p_key); i int := 1;
begin
  if length(k) < 5 or public.opd_es_clean_(p_name) = '' or n = '' then return jsonb_build_object('ok', false, 'error', 'بيانات الرسالة ناقصة'); end if;
  if p_mobile !~ '^05\d{8}$' then return jsonb_build_object('ok', false, 'error', 'رقم الجوال غير صحيح'); end if;
  perform pg_advisory_xact_lock(hashtext(k));
  if exists (select 1 from public.opd_es_messages where (key = k or starts_with(key, k || '#')) and status <> 'تم' and note = n) then return jsonb_build_object('ok', true, 'data', jsonb_build_object('added', false)); end if;
  while exists (select 1 from public.opd_es_messages where key = k) loop i := i + 1; k := btrim(p_key) || '#' || i; end loop;
  insert into public.opd_es_messages (key, service, name, mobile, clinic, note) values (k, split_part(k, '#', 1), public.opd_es_clean_(p_name, 120), p_mobile, public.opd_es_clean_(p_clinic, 80), n);
  return jsonb_build_object('ok', true, 'data', jsonb_build_object('added', true));
end $$;

create or replace function public.opd_es_search(p_nid text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('source', sheet, 'fullName', name, 'clinic', clinic, 'doctor', doctor, 'timestamp', created_at, 'status', status, 'employee', employee, 'notes', staff_note) order by created_at desc), '[]'::jsonb)
  from public.opd_es_requests where nid = p_nid and p_nid ~ '^\d{10}$';
$$;

create or replace function public.opd_es_edit_note(p_sheet text, p_prev text, p_note text, p_actor text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n text := public.opd_es_clean_(p_note, 501);
begin
  if n = '' or length(n) > 500 or n like '=%' then raise exception 'أدخل ملاحظة نصية من ١ إلى ٥٠٠ حرف'; end if;
  if n <> public.opd_es_clean_(p_prev) and exists (select 1 from public.opd_es_notes where sheet = p_sheet and public.opd_es_clean_(note) = n) then raise exception 'هذه الصيغة موجودة أو محجوزة لرد الاستعلام'; end if;
  if p_sheet = 'الاستعلام عن موعد' and 'لا يوجد موعد' in (n, public.opd_es_clean_(p_prev)) then raise exception 'هذه الصيغة موجودة أو محجوزة لرد الاستعلام'; end if;
  update public.opd_es_notes set note = n where sheet = p_sheet and public.opd_es_clean_(note) = public.opd_es_clean_(p_prev);
  if not found then raise exception 'تغيّرت الملاحظة. حدّث الصفحة ثم حاول مجددًا'; end if;
  insert into public.opd_es_events (actor, action, before, after) values (p_actor, 'editNote', jsonb_build_object('sheet', p_sheet, 'note', p_prev), jsonb_build_object('note', n));
  return jsonb_build_object('options', (select jsonb_agg(note order by sort, note) from public.opd_es_notes where sheet = p_sheet));
end $$;

create or replace function public.opd_es_set_notes(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.opd_es_notes (sheet, note, sort)
  select k.key, x.note, x.i from jsonb_each(p) k cross join lateral jsonb_array_elements_text(k.value) with ordinality x(note, i) where btrim(x.note) <> ''
  on conflict (sheet, note) do update set sort = excluded.sort;
  return jsonb_build_object('ok', true, 'notes', (select count(*) from public.opd_es_notes));
end $$;

-- الإحصائية والمؤشرات بنفس تعريفات الشيت (التجديد والتعديل والإلغاء، بتاريخ الرياض). أعداد فقط
create or replace function public.opd_es_stats(p_from date, p_to date) returns jsonb
language sql stable security definer set search_path = '' as $$
  with r as (
    select q.*, (created_at at time zone 'Asia/Riyadh')::date d, coalesce(extra->>'hidden', '') = 'true' hid,
      (status = '' or (status = 'لم يتم' and staff_note = '' and sheet in ('تجديد الموعد','إعادة جدولة تعطل النظام','تعديل الموعد'))) pend
    from public.opd_es_requests q
    where (p_from is null or (created_at at time zone 'Asia/Riyadh')::date >= p_from) and (p_to is null or (created_at at time zone 'Asia/Riyadh')::date <= p_to)),
  s as (select * from r where sheet in ('تجديد الموعد','تعديل الموعد','إلغاء الموعد')),
  m as (
    select x.*, (copied_at at time zone 'Asia/Riyadh')::date d, coalesce(q.service, 'غير محدد') svc,
      case when note ~ 'تعذر|لا يمكن|غير متاح|غير متوفر|لم يتم|نعتذر|يرجى مراجعة' then 'تعذر تقديم الخدمة' when note ~ 'موعد' then 'موعد' when note = '' then 'بدون ملاحظة' else 'أخرى' end cat
    from public.opd_es_messages x left join public.opd_es_requests q on q.ref = x.ref
    where (p_from is null or (copied_at at time zone 'Asia/Riyadh')::date >= p_from) and (p_to is null or (copied_at at time zone 'Asia/Riyadh')::date <= p_to)),
  e as (
    select emp, sum(t) t, sum(a) a, sum(b) b, sum(c) c, sum(n) n from (
      select employee emp, count(*) t, count(*) filter (where status = 'تم') a, count(*) filter (where status = 'لم يتم') b, 0 c, 0 n from s where employee <> '' group by 1
      union all
      select coalesce(nullif(employee, ''), 'غير محدد'), 0, 0, 0, count(*) filter (where status = 'تم'), count(*) filter (where status like 'لا يوجد واتساب%') from m
      where status = 'تم' or status like 'لا يوجد واتساب%' group by 1) z group by 1),
  ns as (select case when reason like 'أخرى%' then 'أخرى' else regexp_replace(btrim(regexp_replace(reason, '\s*\(.*\)\s*\.?$', '')), '\.+$', '') end l,
      case when reason like 'أخرى%' then '' else replace(coalesce((regexp_match(reason, '\((.*)\)\s*\.?$'))[1], ''), 'للجمهور', 'للمستفيد') end t from s where sheet = 'تجديد الموعد' and reason <> '')
  select jsonb_build_object(
    'esvc', jsonb_build_object('from', coalesce(p_from::text, ''), 'to', coalesce(p_to::text, ''), 'at', now(),
      'total', (select count(*) from s), 'renew', (select count(*) from s where sheet = 'تجديد الموعد'), 'modify', (select count(*) from s where sheet = 'تعديل الموعد'), 'cancel', (select count(*) from s where sheet = 'إلغاء الموعد'),
      'done', (select count(*) from s where not pend and status = 'تم'), 'notDone', (select count(*) from s where not pend and status = 'لم يتم'),
      'hiddenNoStatus', (select count(*) from s where pend and hid), 'pending', (select count(*) from s where pend and not hid),
      'overdue', (select count(*) from s where pend and not hid and created_at < now() - interval '24 hours'),
      'avgCloseHours', (select round(avg(extract(epoch from final_at - created_at) / 3600)::numeric, 1) from s where not pend and final_at >= created_at and not coalesce(extra->>'noFinal', '') = 'true'),
      'msgSent', (select count(*) from m where status = 'تم'), 'msgFail', (select count(*) from m where status not in ('', 'تم')), 'msgPending', (select count(*) from m where status = '' and not hidden),
      'employees', coalesce((select jsonb_agg(jsonb_build_array(emp, t, a, b, c, n, t + c + n) order by t + c + n desc, emp) from e), '[]'::jsonb),
      'noShow', coalesce((select jsonb_agg(jsonb_build_array(l, c, t) order by c desc, l) from (select l, count(*) c, max(t) t from ns group by l) z), '[]'::jsonb),
      'notes', coalesce((select jsonb_agg(jsonb_build_array(n, c) order by c desc, n) from (select staff_note n, count(*) c from s where staff_note <> '' group by 1 order by 2 desc, 1 limit 30) z), '[]'::jsonb)),
    'esvcX', jsonb_build_object(
      'received', coalesce((select jsonb_agg(jsonb_build_array(k, c) order by c desc, k) from (select service k, count(*) c from r where sheet <> 'إثبات المراجعة' group by 1) z), '[]'::jsonb),
      'receivedTotal', (select count(*) from r where sheet <> 'إثبات المراجعة'),
      'receivedDaily', coalesce((select jsonb_object_agg(d, c) from (select d, count(*) c from r where sheet <> 'إثبات المراجعة' group by 1) z), '{}'::jsonb),
      'bySource', coalesce((select jsonb_agg(jsonb_build_array(k, c) order by c desc, k) from (select source k, count(*) c from r where sheet <> 'إثبات المراجعة' group by 1) z), '[]'::jsonb),
      'msg', jsonb_build_object('total', (select count(*) from m), 'sent', (select count(*) from m where status = 'تم'), 'fail', (select count(*) from m where status = 'لم يتم'),
        'noWa', (select count(*) from m where status like '%واتساب%'), 'pending', (select count(*) from m where status = ''),
        'byService', coalesce((select jsonb_agg(jsonb_build_array(svc, c, a) order by c desc, svc) from (select svc, count(*) c, count(*) filter (where status = 'تم') a from m group by 1) z), '[]'::jsonb),
        'byCat', coalesce((select jsonb_agg(jsonb_build_array(cat, c) order by c desc, cat) from (select cat, count(*) c from m group by 1) z), '[]'::jsonb),
        'notes', coalesce((select jsonb_agg(jsonb_build_array(n, c) order by c desc, n) from (select left(note, 80) n, count(*) c from m where note <> '' group by 1 having count(*) >= 3 order by 2 desc, 1 limit 15) z), '[]'::jsonb),
        'daily', coalesce((select jsonb_object_agg(d, c) from (select d, count(*) c from m where status = 'تم' group by 1) z), '{}'::jsonb))));
$$;

-- النسخ المحدثة من دوال الجزء الأول (المخفي ما يطلع للموظفين، ونقل مفاتيح طلبات المساعد)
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
  on conflict (ref) do update set status = excluded.status, staff_note = excluded.staff_note, employee = excluded.employee, final_at = excluded.final_at, extra = excluded.extra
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
      from public.opd_es_requests r where r.sheet = sv.name and coalesce(r.extra->>'hidden', '') <> 'true' and (r.final_at is null or r.final_at > now() - interval '24 hours')), '[]'::jsonb)) from sv),
    'noteOptions', (select jsonb_object_agg(sv.name, coalesce((select jsonb_agg(n.note order by n.sort, n.note) from public.opd_es_notes n where n.sheet = sv.name), '[]'::jsonb)) from sv),
    'clinics', coalesce((select jsonb_agg(c order by c) from (select distinct clinic c from public.opd_es_requests where clinic <> '' and created_at > now() - interval '90 days') q), '[]'::jsonb),
    'messages', coalesce((select jsonb_agg(jsonb_build_object('row', m.id, 'key', m.key, 'copied', m.copied_at, 'ts', m.ts, 'name', m.name, 'mobile', m.mobile, 'clinic', m.clinic,
        'note', m.note, 'status', m.status, 'employee', m.employee, 'sentAt', coalesce(m.sent_at::text, ''), 'sla', coalesce(m.sla_hours::text, ''), 'service', split_part(m.key, '#', 1),
        'phone', case when m.mobile ~ '^05\d{8}$' then '966' || substr(m.mobile, 2) else '' end, 'badPhone', m.mobile !~ '^05\d{8}$') order by m.id)
      from public.opd_es_messages m where not m.hidden and not (m.status = 'تم' and m.sent_at < now() - interval '24 hours')), '[]'::jsonb));
$$;

create or replace function public.opd_es_count() returns int
language sql stable security definer set search_path = '' as $$
  select (select count(*) from public.opd_es_requests where coalesce(extra->>'hidden', '') <> 'true' and (status = '' or (status = 'لم يتم' and staff_note = '' and sheet in ('تجديد الموعد','إعادة جدولة تعطل النظام','تعديل الموعد'))))::int
       + (select count(*) from public.opd_es_messages where status <> 'تم' and not hidden)::int;
$$;

create or replace function public.opd_es_check() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('total', (select count(*) from public.opd_es_requests), 'messages', (select count(*) from public.opd_es_messages),
    'open', coalesce((select jsonb_agg(sheet || '#' || ref order by sheet || '#' || ref collate "C") from public.opd_es_requests where final_at is null), '[]'::jsonb),
    'unsent', coalesce((select jsonb_agg(key order by key collate "C") from public.opd_es_messages where status <> 'تم' and not hidden), '[]'::jsonb));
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
    on conflict (key) do update set note = excluded.note, copied_at = now(), updated_at = now(),
      -- ملاحظة جديدة بعد الإرسال: ترجع الرسالة غير مرسلة علشان توصل المراجع
      status = case when public.opd_es_messages.note <> excluded.note then '' else public.opd_es_messages.status end,
      sent_at = case when public.opd_es_messages.note <> excluded.note then null else public.opd_es_messages.sent_at end;
  end if;
  insert into public.opd_es_events (ref, actor, action, before, after) values (r.ref, a, 'update',
    jsonb_build_object('status', r.status, 'note', r.staff_note, 'employee', r.employee), jsonb_build_object('status', p_status, 'note', n, 'employee', a));
  return jsonb_build_object('saved', true, 'message', to_msg);
end $$;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'opd\_es\_%' and p.proname <> 'opd_es_register' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;
