-- [2026-12-29] «إعادة فتح للتصحيح» في طلبات الحجز الموحدة والخدمات الإلكترونية (قرار خالد):
-- يفتحها من أقفل الطلب أو المدير فقط، خلال 7 أيام من الإقفال (المدير بلا حد)، والسبب إلزامي ويُسجَّل.
-- رسالة المراجع غير المرسلة تُسحب، والمرسلة يُنبَّه عنها.

-- 1) طلبات الحجز الموحدة: من أقفل = آخر من سجّل حالة الإقفال في opd_appt_audit (احتياطاً assigned_to)
create or replace function public.opd_booking_closer_(p_id uuid)
returns uuid language sql stable security definer set search_path to ''
as $$
  select coalesce(
    (select a.actor_id from public.opd_appt_audit a where a.request_id = p_id
       and (a.action in ('booked', 'rejected', 'done', 'rr_booked') or a.details->>'status' in ('booked', 'rejected', 'unable', 'cancelled'))
     order by a.created_at desc limit 1),
    (select r.assigned_to from public.opd_appt_requests r where r.id = p_id));
$$;
revoke all on function public.opd_booking_closer_(uuid) from public, anon, authenticated;

create or replace function public.opd_booking_reopen(p_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path to ''
as $$
declare r public.opd_appt_requests; adm boolean := public.opd_kpi_is_admin(); rsn text := left(btrim(coalesce(p_reason, '')), 300);
  k text := 'طلبات الحجز#BK#' || p_id::text; sent boolean := false;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  if char_length(rsn) < 3 then raise exception 'اكتب سبب إعادة الفتح'; end if;
  select * into r from public.opd_appt_requests where id = p_id for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if r.status not in ('booked', 'unable', 'rejected', 'cancelled') then raise exception 'الطلب مفتوح أصلاً'; end if;
  if not adm then
    if public.opd_booking_closer_(p_id) is distinct from auth.uid() then raise exception 'إعادة الفتح لمن أقفل الطلب أو للمدير فقط'; end if;
    if r.closed_at is not null and r.closed_at < now() - interval '7 days' then raise exception 'مضى أكثر من 7 أيام على الإقفال، تواصل مع المدير'; end if;
  end if;
  update public.opd_appt_requests set status = 'processing', closed_at = null, booked_date = null, booking_reference = null,
    rejection_reason = null, updated_at = now() where id = p_id;
  select exists (select 1 from public.opd_es_messages m where m.key = k and m.status = 'تم') into sent;
  update public.opd_es_messages set hidden = true, updated_at = now() where key = k and status <> 'تم' and not hidden;
  insert into public.opd_appt_audit (request_id, actor_id, action, details)
  values (p_id, auth.uid(), 'reopen', jsonb_build_object('previous', r.status, 'booked_date', r.booked_date, 'booking_reference', r.booking_reference,
    'rejection_reason', r.rejection_reason, 'handler_note', r.handler_note, 'closed_at', r.closed_at, 'reason', rsn, 'msg_sent', sent));
  return jsonb_build_object('reopened', true, 'msgSent', sent);
end $$;
revoke all on function public.opd_booking_reopen(uuid, text) from public, anon;
grant execute on function public.opd_booking_reopen(uuid, text) to authenticated;

-- يعرف الواجهة: هل لي إعادة فتح هذه الطلبات المقفلة (بدون كشف من أقفل)
create or replace function public.opd_booking_can_reopen(p_ids uuid[])
returns uuid[] language sql stable security definer set search_path to ''
as $$
  select coalesce(array_agg(r.id), '{}') from public.opd_appt_requests r
  where r.id = any (p_ids) and r.status in ('booked', 'unable', 'rejected', 'cancelled') and auth.uid() is not null
    and (public.opd_kpi_is_admin() or (public.opd_booking_closer_(r.id) = auth.uid() and (r.closed_at is null or r.closed_at >= now() - interval '7 days')));
$$;
revoke all on function public.opd_booking_can_reopen(uuid[]) from public, anon;
grant execute on function public.opd_booking_can_reopen(uuid[]) to authenticated;

-- 2) الخدمات الإلكترونية: تُستدعى من دالة الحافة eservices فقط (تمرر اسم الموظف من حسابه وكونه مديراً)
create or replace function public.opd_es_reopen(p_ref text, p_sheet text, p_reason text, p_actor text, p_admin boolean)
returns jsonb language plpgsql security definer set search_path to ''
as $$
declare r public.opd_es_requests; rsn text := public.opd_es_clean_(p_reason, 300); a text := public.opd_es_clean_(p_actor, 80);
  k text; sent boolean := false;
begin
  if a = '' then raise exception 'تعذر تحديد اسم الموظف من الحساب'; end if;
  if char_length(rsn) < 3 then raise exception 'اكتب سبب إعادة الفتح'; end if;
  select * into r from public.opd_es_requests where ref = p_ref and sheet = p_sheet for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if coalesce(r.status, '') not in ('تم', 'لم يتم') then raise exception 'الطلب مفتوح أصلاً'; end if;
  if not coalesce(p_admin, false) then
    if public.opd_es_norm_(r.employee) is distinct from public.opd_es_norm_(a) then raise exception 'إعادة الفتح لمن أقفل الطلب أو للمدير فقط'; end if;
    if coalesce(r.final_at, r.updated_at) < now() - interval '7 days' then raise exception 'مضى أكثر من 7 أيام على الإقفال، تواصل مع المدير'; end if;
  end if;
  k := coalesce((select x.key from public.opd_es_messages x where x.key = r.sheet || '#RAW#' || (r.extra->>'temp')), r.sheet || '#RAW#' || r.ref);
  select exists (select 1 from public.opd_es_messages m where m.key = k and m.status = 'تم' and not m.hidden) into sent;
  update public.opd_es_messages set hidden = true, updated_at = now() where key = k and status <> 'تم' and not hidden;
  update public.opd_es_requests set status = '', final_at = null, updated_at = now(), extra = extra - 'hidden' where ref = r.ref and sheet = r.sheet;
  insert into public.opd_es_events (ref, actor, action, before, after) values (r.ref, a, 'reopen',
    jsonb_build_object('status', r.status, 'note', r.staff_note, 'employee', r.employee, 'final_at', r.final_at),
    jsonb_build_object('status', '', 'reason', rsn, 'msg_sent', sent));
  return jsonb_build_object('reopened', true, 'msgSent', sent);
end $$;
revoke all on function public.opd_es_reopen(text, text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.opd_es_reopen(text, text, text, text, boolean) to service_role;

-- البحث برقم الهوية: يرجع المرجع والخدمة ووقت الإقفال حتى تعرض الواجهة زر إعادة الفتح
create or replace function public.opd_es_search(p_nid text)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('source', sheet, 'fullName', name, 'clinic', clinic, 'doctor', doctor, 'timestamp', created_at, 'status', status, 'employee', employee, 'notes', staff_note,
    'ref', ref, 'finalAt', coalesce(final_at, case when status in ('تم', 'لم يتم') then updated_at end)) order by created_at desc), '[]'::jsonb)
  from public.opd_es_requests where nid = p_nid and p_nid ~ '^\d{10}$';
$function$;

-- 3) عدد مرات إعادة الفتح للمدير فقط (في إحصائية الصفحتين)
create or replace function public.opd_reopen_counts(p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare f timestamptz := coalesce(p_from, '2000-01-01')::timestamp at time zone 'Asia/Riyadh';
  t timestamptz := (coalesce(p_to, (now() at time zone 'Asia/Riyadh')::date) + 1)::timestamp at time zone 'Asia/Riyadh';
begin
  if not public.opd_kpi_is_admin() then raise exception 'غير مصرح'; end if;
  return jsonb_build_object(
    'booking', (select count(*) from public.opd_appt_audit where action = 'reopen' and created_at >= f and created_at < t),
    'eservices', (select count(*) from public.opd_es_events where action = 'reopen' and at >= f and at < t));
end $$;
revoke all on function public.opd_reopen_counts(date, date) from public, anon;
grant execute on function public.opd_reopen_counts(date, date) to authenticated;
