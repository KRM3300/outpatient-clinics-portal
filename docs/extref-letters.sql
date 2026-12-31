-- سجل التحويل الخارجي: خطاب الرفض، صفحة التمريض على الجوال، الاطلاع، التأخير، المكرر (31 ديسمبر 2026)
-- القرارات في ملف المشروع claude/referral-portal-design-decisions.md
-- 1) أعمدة خطاب الرفض والأرشفة واطلاع التمريض و stage_at (وقت دخول الحالة الحالية، لعداد الأيام)
-- 2) حاوية خاصة extref-letters: الرفع والحذف للتنسيق (extref_coord)، والقراءة لمن يطّلع على السجل أو يحجز التحويل المرفوض
-- 3) صلاحية جديدة extref_view (اطلاع ومتابعة بدون تعديل) لموظفي العيادات
-- 4) التحويل المرفوض يحجزه صاحب rr_book أو clinic_book (حجز موعد إضافي)
-- 5) دوال التمريض بدون دخول برمز التمريض + حد للمحاولات الخاطئة لكل جهاز
-- 6) الأرشفة: الخطاب يبقى شهراً من آخر التاريخين (الرفع أو الموعد) ثم ينتقل لدرايف العيادات وينحذف من الحاوية

alter table public.opd_ext_referrals
  add column if not exists rej_file_path text,
  add column if not exists rej_file_name text,
  add column if not exists rej_file_at timestamptz,
  add column if not exists rej_file_by text,
  add column if not exists rej_file_archived_at timestamptz,
  add column if not exists rej_file_drive_id text,
  add column if not exists rej_archive_nonce text,
  add column if not exists nurse_ack text,
  add column if not exists nurse_ack_at timestamptz,
  add column if not exists nurse_ack_by text,
  add column if not exists stage_at timestamptz;

update public.opd_ext_referrals set stage_at = coalesce(updated_at, created_at) where stage_at is null;
alter table public.opd_ext_referrals alter column stage_at set default now();
create index if not exists opd_ext_referrals_file_idx on public.opd_ext_referrals (file_no);

create or replace function public.opd_extref_stage_bu()
returns trigger language plpgsql set search_path = '' as $f$
begin
  if new.status is distinct from old.status then new.stage_at := now(); end if;
  return new;
end $f$;
drop trigger if exists trg_extref_stage on public.opd_ext_referrals;
create trigger trg_extref_stage before update on public.opd_ext_referrals for each row execute function public.opd_extref_stage_bu();

-- محاولات الرمز الخاطئة (بدون أي بيانات مريض)
create table if not exists public.opd_extref_fails (id bigserial primary key, device text, at timestamptz not null default now());
alter table public.opd_extref_fails enable row level security;
revoke all on public.opd_extref_fails from anon, authenticated;

-- الرمز: من 4 إلى 20 حرفاً إنجليزياً أو رقماً
create or replace function public.opd_extref_code(p_code text default null)
returns text language plpgsql security definer set search_path = 'public' as $f$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  if p_code is not null then
    if p_code !~ '^[A-Za-z0-9]{4,20}$' then raise exception 'CODE_FORMAT'; end if;
    update public.opd_extref_settings set code = p_code, updated_at = now() where id = 1;
  end if;
  return (select code from public.opd_extref_settings where id = 1);
end $f$;

create or replace function public.opd_extref_can_view()
returns boolean language sql stable security definer set search_path = 'public' as $f$
  select public.opd_has_perm('extref_coord') or public.opd_has_perm('extref_view');
$f$;

-- التحقق من رمز التمريض مع الحد: 5 محاولات خاطئة لكل جهاز خلال 15 دقيقة، و100 بالساعة للكل
create or replace function public.opd_extref_nurse_ok_(p_code text, p_device text)
returns void language plpgsql security definer set search_path = 'public' as $f$
declare dv text := left(coalesce(nullif(btrim(p_device),''),'-'), 64);
begin
  if (select count(*) from public.opd_extref_fails where device = dv and at > now() - interval '15 minutes') >= 5
     or (select count(*) from public.opd_extref_fails where at > now() - interval '1 hour') >= 100 then
    raise exception 'LOCKED';
  end if;
  if coalesce(btrim(p_code),'') = '' or btrim(p_code) <> (select code from public.opd_extref_settings where id = 1) then
    insert into public.opd_extref_fails(device) values (dv);
    raise exception 'CODE';
  end if;
end $f$;
revoke all on function public.opd_extref_nurse_ok_(text, text) from public, anon, authenticated;

-- طلب التمريض: الحقول الأساسية إجبارية، وتنبيه المكرر (نفس الملف ونفس العيادة وطلب مفتوح) إلا مع force
create or replace function public.opd_extref_submit(p jsonb)
returns bigint language plpgsql security definer set search_path = 'public' as $f$
declare v bigint; dup bigint; nm text := btrim(regexp_replace(coalesce(p->>'patient_name',''), '\s+', ' ', 'g'));
  mb text := regexp_replace(translate(coalesce(p->>'mobile',''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g');
  fn text := btrim(translate(coalesce(p->>'file_no',''), '٠١٢٣٤٥٦٧٨٩', '0123456789'));
  cl text := btrim(coalesce(p->>'clinic','')); dr text := btrim(coalesce(p->>'doctor','')); nn text := btrim(coalesce(p->>'nurse_name',''));
  d date;
begin
  perform public.opd_extref_nurse_ok_(p->>'code', p->>'device');
  if (select count(*) from public.opd_ext_referrals where created_at > now() - interval '1 hour') >= 60 then raise exception 'RATE'; end if;
  if mb ~ '^5\d{8}$' then mb := '0' || mb; elsif mb ~ '^9665\d{8}$' then mb := '0' || substr(mb, 4); end if;
  if mb !~ '^05\d{8}$' then raise exception 'MOBILE'; end if;
  if nm !~ '^\S+ \S+ \S+' or nm ~ '[0-9<>]' then raise exception 'NAME'; end if;
  if fn !~ '^\d{1,12}$' then raise exception 'FILE'; end if;
  if length(nn) < 2 or cl = '' or length(dr) < 2 then raise exception 'FIELDS'; end if;
  begin d := coalesce(nullif(p->>'ref_date','')::date, (now() at time zone 'Asia/Riyadh')::date); exception when others then raise exception 'DATE'; end;
  if d > (now() at time zone 'Asia/Riyadh')::date or d < (now() at time zone 'Asia/Riyadh')::date - 60 then raise exception 'DATE'; end if;
  if coalesce((p->>'force')::boolean, false) = false then
    select id into dup from public.opd_ext_referrals
      where file_no = fn and clinic = cl and status not in ('accepted','closed') order by created_at desc limit 1;
    if dup is not null then raise exception 'DUP:%', dup; end if;
  end if;
  insert into public.opd_ext_referrals(ref_date, patient_name, file_no, mobile, nurse_name, clinic, doctor, note, source)
  values (d, nm, fn, mb, left(nn,80), left(cl,80), left(dr,120), nullif(left(btrim(coalesce(p->>'note','')),500),''), 'nurse')
  returning id into v;
  return v;
end $f$;

-- عرض الطلب للتمريض: كل الحالات بدون اسم الموظف ولا الجوال، ومسار الخطاب لا يخرج
create or replace function public.opd_extref_nurse_row_(e public.opd_ext_referrals)
returns jsonb language sql stable security definer set search_path = 'public' as $f$
  select jsonb_build_object('id', e.id, 'ref_date', e.ref_date, 'patient_name', e.patient_name, 'file_no', e.file_no,
    'clinic', e.clinic, 'doctor', e.doctor, 'nurse_name', e.nurse_name, 'status', e.status, 'referral_no', e.referral_no,
    'missing_reason', e.missing_reason, 'reject_reason', e.reject_reason, 'reject_recv_date', e.reject_recv_date,
    'booked_date', r.booked_date, 'booked_time', r.booked_time, 'booking_status', r.status,
    'has_file', e.rej_file_path is not null and e.rej_file_archived_at is null,
    'file_archived', e.rej_file_archived_at is not null,
    'nurse_ack', e.nurse_ack, 'nurse_ack_at', e.nurse_ack_at,
    'days', greatest(0, ((now() at time zone 'Asia/Riyadh')::date - (coalesce(e.stage_at, e.created_at) at time zone 'Asia/Riyadh')::date)),
    'hours', floor(extract(epoch from now() - coalesce(e.stage_at, e.created_at)) / 3600))
  from (select 1) z left join public.opd_appt_requests r on r.id = e.booking_req_id;
$f$;
revoke all on function public.opd_extref_nurse_row_(public.opd_ext_referrals) from public, anon, authenticated;

create or replace function public.opd_extref_nurse_list(p_code text, p_device text, p_ids bigint[] default null, p_file text default null)
returns jsonb language plpgsql security definer set search_path = 'public' as $f$
declare fn text := btrim(translate(coalesce(p_file,''), '٠١٢٣٤٥٦٧٨٩', '0123456789'));
begin
  perform public.opd_extref_nurse_ok_(p_code, p_device);
  if fn <> '' and fn !~ '^\d{1,12}$' then raise exception 'FILE'; end if;
  return coalesce((select jsonb_agg(public.opd_extref_nurse_row_(e) order by e.created_at desc)
    from public.opd_ext_referrals e
    where (p_ids is not null and e.id = any(p_ids[1:50])) or (fn <> '' and e.file_no = fn)), '[]'::jsonb);
end $f$;

-- إجراء التمريض: «تم الاستكمال» يرجع الطلب للتنسيق، و«تم الاطلاع على الرفض» يسجل الاطلاع (ورفض التنسيق ينقفل)
create or replace function public.opd_extref_nurse_act(p_code text, p_device text, p_id bigint, p_action text, p_nurse text)
returns jsonb language plpgsql security definer set search_path = 'public' as $f$
declare e public.opd_ext_referrals; nn text := left(btrim(coalesce(p_nurse,'')),80);
begin
  perform public.opd_extref_nurse_ok_(p_code, p_device);
  if length(nn) < 2 then raise exception 'FIELDS'; end if;
  select * into e from public.opd_ext_referrals where id = p_id for update;
  if e.id is null then raise exception 'not_found'; end if;
  if p_action = 'completed' then
    if e.status <> 'missing' then raise exception 'NOT_PENDING'; end if;
    update public.opd_ext_referrals set status = 'new', nurse_ack = 'تم الاستكمال', nurse_ack_at = now(), nurse_ack_by = nn,
      coord_note = left(coalesce(coord_note || ' · ', '') || 'أكمل التمريض النواقص (' || nn || ')', 500) where id = p_id;
  elsif p_action = 'seen' then
    if e.status not in ('rejected_coord','rejected_hospital') then raise exception 'NOT_PENDING'; end if;
    update public.opd_ext_referrals set nurse_ack = 'تم الاطلاع على الرفض', nurse_ack_at = now(), nurse_ack_by = nn,
      status = case when e.status = 'rejected_coord' then 'closed' else e.status end,
      coord_note = case when e.status = 'rejected_coord' then left(coalesce(coord_note || ' · ', '') || 'اطلع التمريض على رفض التنسيق (' || nn || ')', 500) else coord_note end
    where id = p_id;
  else
    raise exception 'ACTION';
  end if;
  select * into e from public.opd_ext_referrals where id = p_id;
  return public.opd_extref_nurse_row_(e);
end $f$;

-- مسار الخطاب للتمريض (تستدعيه دالة الحافة فقط لتوقيع رابط مؤقت)
create or replace function public.opd_extref_nurse_file(p_code text, p_device text, p_id bigint)
returns text language plpgsql security definer set search_path = 'public' as $f$
declare e public.opd_ext_referrals;
begin
  perform public.opd_extref_nurse_ok_(p_code, p_device);
  select * into e from public.opd_ext_referrals where id = p_id;
  if e.id is null then raise exception 'not_found'; end if;
  if e.rej_file_archived_at is not null then raise exception 'ARCHIVED'; end if;
  if e.rej_file_path is null then raise exception 'NO_FILE'; end if;
  return e.rej_file_path;
end $f$;
revoke all on function public.opd_extref_nurse_file(text, text, bigint) from public, anon, authenticated;
grant execute on function public.opd_extref_nurse_file(text, text, bigint) to service_role;

-- السجل: اطلاع (extref_view) أو تنسيق، مع عداد الأيام وعلامة المكرر
create or replace function public.opd_extref_list(p_days integer default 120)
returns jsonb language plpgsql stable security definer set search_path = 'public' as $f$
begin
  if not public.opd_extref_can_view() then raise exception 'not_authorized'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from (
    select e.id, e.created_at, e.ref_date, e.patient_name, e.file_no, e.mobile, e.nurse_name, e.clinic, e.doctor, e.note, e.status,
      e.referral_no, e.missing_reason, e.coord_note, e.hospital_reply, e.reject_reason, e.reject_recv_date, e.booking_req_id,
      e.updated_at, e.updated_by_name, e.source, e.legacy_row, e.legacy_appt_status, e.legacy_appt_date, e.legacy_appt_time, e.legacy_reception,
      e.rej_file_path, e.rej_file_name, e.rej_file_at, e.rej_file_by, e.rej_file_archived_at, e.nurse_ack, e.nurse_ack_at, e.nurse_ack_by, e.stage_at,
      r.status as booking_status, r.booked_date, r.booked_time,
      floor(extract(epoch from now() - coalesce(e.stage_at, e.created_at)) / 3600)::int as wait_hours,
      exists (select 1 from public.opd_ext_referrals d where d.id <> e.id and d.file_no = e.file_no and d.clinic = e.clinic
              and d.status not in ('accepted','closed') and e.status not in ('accepted','closed')) as dup
    from public.opd_ext_referrals e left join public.opd_appt_requests r on r.id = e.booking_req_id
    where e.created_at > now() - make_interval(days => greatest(p_days, 1)) or e.status not in ('accepted','closed')
  ) x), '[]'::jsonb);
end $f$;

-- ربط الخطاب بالطلب بعد رفعه للحاوية (التنسيق فقط)
create or replace function public.opd_extref_set_file(p_id bigint, p_path text, p_name text)
returns jsonb language plpgsql security definer set search_path = 'public' as $f$
declare nm text;
begin
  if not public.opd_extref_can() then raise exception 'not_authorized'; end if;
  if p_path is null or p_path !~ ('^' || p_id || '/[A-Za-z0-9._-]{1,120}$') then raise exception 'PATH'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'extref-letters' and name = p_path) then raise exception 'NO_FILE'; end if;
  select full_name into nm from public.opd_appt_members where user_id = auth.uid();
  update public.opd_ext_referrals set rej_file_path = p_path, rej_file_name = left(coalesce(p_name,''),160), rej_file_at = now(), rej_file_by = nm,
    rej_file_archived_at = null, rej_file_drive_id = null, rej_archive_nonce = null, updated_at = now(), updated_by = auth.uid(), updated_by_name = nm
  where id = p_id;
  if not found then raise exception 'not_found'; end if;
  return jsonb_build_object('id', p_id, 'path', p_path);
end $f$;

-- إجراء التنسيق: رفض المستشفى يحتاج السبب والتاريخ والخطاب
create or replace function public.opd_extref_update(p_id bigint, p jsonb)
returns jsonb language plpgsql security definer set search_path = 'public' as $f$
declare e public.opd_ext_referrals; st text := p->>'status'; nm text; rid uuid;
begin
  if not public.opd_extref_can() then raise exception 'not_authorized'; end if;
  select * into e from public.opd_ext_referrals where id = p_id for update;
  if e.id is null then raise exception 'not_found'; end if;
  if st not in ('missing','referred','rejected_coord','accepted','rejected_hospital','closed') then raise exception 'STATUS'; end if;
  if st = 'referred' and coalesce(btrim(p->>'referral_no'),'') = '' and coalesce(e.referral_no,'') = '' then raise exception 'REFNO'; end if;
  if st in ('missing','rejected_coord') and coalesce(btrim(p->>'missing_reason'),'') = '' then raise exception 'REASON'; end if;
  if st = 'rejected_hospital' then
    if coalesce(btrim(p->>'reject_reason'),'') = '' then raise exception 'REJREASON'; end if;
    if coalesce(p->>'reject_recv_date','') = '' then raise exception 'REJDATE'; end if;
    if e.rej_file_path is null then raise exception 'REJFILE'; end if;
  end if;
  select full_name into nm from public.opd_appt_members where user_id = auth.uid();
  update public.opd_ext_referrals set status = st,
    referral_no = coalesce(nullif(btrim(p->>'referral_no'),''), referral_no),
    missing_reason = case when st in ('missing','rejected_coord') then btrim(p->>'missing_reason') else missing_reason end,
    coord_note = coalesce(nullif(left(btrim(coalesce(p->>'coord_note','')),500),''), coord_note),
    hospital_reply = case when st = 'accepted' then 'مقبول' when st = 'rejected_hospital' then 'مرفوض' else hospital_reply end,
    reject_reason = case when st = 'rejected_hospital' then left(btrim(p->>'reject_reason'),300) else reject_reason end,
    reject_recv_date = case when st = 'rejected_hospital' then (p->>'reject_recv_date')::date else reject_recv_date end,
    nurse_ack = case when st in ('missing','rejected_coord','rejected_hospital') then null else nurse_ack end,
    updated_at = now(), updated_by = auth.uid(), updated_by_name = nm
  where id = p_id returning * into e;
  if st = 'rejected_hospital' and e.booking_req_id is null then
    insert into public.opd_appt_requests(kind, requested_by, requester_name, source_facility, clinic_name, doctor_name, patient_name, patient_identifier, patient_mobile, diagnosis_reason, request_note, referring_doctor, status)
    values ('rejected_referral', auth.uid(), coalesce(nm,'التنسيق الطبي'), 'التنسيق الطبي - تحويل خارجي', e.clinic, e.doctor, e.patient_name, e.file_no, e.mobile,
      e.reject_reason, 'رقم الإحالة: ' || coalesce(e.referral_no,'—') || ' · تحويل رقم ' || e.id, e.doctor, 'pending')
    returning id into rid;
    update public.opd_ext_referrals set booking_req_id = rid where id = p_id;
  end if;
  return jsonb_build_object('id', p_id, 'status', st, 'booking', rid);
end $f$;

-- التحويل المرفوض يحجزه rr_book أو clinic_book
create or replace function public.opd_appt_can_handle(p_id uuid)
returns boolean language sql stable security definer set search_path = '' as $f$
  select exists(select 1 from public.opd_appt_requests r where r.id=p_id and
    (public.opd_has_perm('appt_booking_handle') or
     (r.kind='emergency' and public.opd_has_perm('appt_er_handle')) or
     (r.kind='followup' and public.opd_has_perm('appt_fu_handle')) or
     (r.kind='rejected_referral' and (public.opd_has_perm('rr_book') or public.opd_has_perm('clinic_book')))));
$f$;

create or replace function public.opd_rr_pending()
returns table(id uuid, created_at timestamptz, patient_name text, patient_identifier text, patient_mobile text, clinic_name text, doctor_name text, reason text, note text)
language plpgsql stable security definer set search_path = 'public' as $f$
begin
  if not (public.opd_has_perm('rr_book') or public.opd_has_perm('clinic_book')) then raise exception 'not_authorized'; end if;
  return query select r.id, r.created_at, r.patient_name, r.patient_identifier, r.patient_mobile, r.clinic_name, r.doctor_name, r.diagnosis_reason, r.request_note
    from public.opd_appt_requests r where r.kind='rejected_referral' and r.status in ('pending','processing') order by r.created_at;
end $f$;

-- مسار الخطاب لصاحب الحجز من طلب الحجز (عشان يشوف الخطاب وهو يحجز)
create or replace function public.opd_rr_letter(p_req uuid)
returns text language plpgsql stable security definer set search_path = 'public' as $f$
begin
  if not (public.opd_has_perm('rr_book') or public.opd_has_perm('clinic_book') or public.opd_extref_can_view()) then raise exception 'not_authorized'; end if;
  return (select rej_file_path from public.opd_ext_referrals where booking_req_id = p_req and rej_file_archived_at is null);
end $f$;

-- الحاوية الخاصة
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('extref-letters', 'extref-letters', false, 5242880, array['application/pdf','image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 5242880, allowed_mime_types = array['application/pdf','image/jpeg','image/png','image/webp'];

create or replace function public.opd_extref_can_read_letter_(p_name text)
returns boolean language sql stable security definer set search_path = 'public' as $f$
  select public.opd_extref_can_view()
    or ((public.opd_has_perm('rr_book') or public.opd_has_perm('clinic_book'))
        and exists (select 1 from public.opd_ext_referrals e join public.opd_appt_requests r on r.id = e.booking_req_id
                    where e.rej_file_path = p_name));
$f$;

drop policy if exists "extref letters read" on storage.objects;
drop policy if exists "extref letters insert" on storage.objects;
drop policy if exists "extref letters update" on storage.objects;
drop policy if exists "extref letters delete" on storage.objects;
create policy "extref letters read" on storage.objects for select to authenticated
  using (bucket_id = 'extref-letters' and public.opd_extref_can_read_letter_(name));
create policy "extref letters insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'extref-letters' and public.opd_extref_can());
create policy "extref letters update" on storage.objects for update to authenticated
  using (bucket_id = 'extref-letters' and public.opd_extref_can());
create policy "extref letters delete" on storage.objects for delete to authenticated
  using (bucket_id = 'extref-letters' and public.opd_extref_can());

-- الأرشفة (دالة الحافة extref-nurse بمفتاح الخدمة): المستحق = شهر من آخر التاريخين
create or replace function public.opd_extref_archive_due(p_limit int default 20)
returns table(id bigint, path text, name text, patient text, file_no text, ref_date date)
language sql stable security definer set search_path = 'public' as $f$
  select e.id, e.rej_file_path, e.rej_file_name, e.patient_name, e.file_no, e.ref_date
  from public.opd_ext_referrals e left join public.opd_appt_requests r on r.id = e.booking_req_id
  where e.rej_file_path is not null and e.rej_file_archived_at is null
    and greatest((e.rej_file_at at time zone 'Asia/Riyadh')::date, coalesce(r.booked_date, (e.rej_file_at at time zone 'Asia/Riyadh')::date)) + 30
        <= (now() at time zone 'Asia/Riyadh')::date
  order by e.rej_file_at limit greatest(1, least(p_limit, 50));
$f$;

create or replace function public.opd_extref_archive_mark(p_id bigint, p_drive_id text)
returns void language plpgsql security definer set search_path = 'public' as $f$
begin
  update public.opd_ext_referrals set rej_file_archived_at = now(), rej_file_drive_id = left(p_drive_id, 200), rej_archive_nonce = null
  where id = p_id and rej_file_path is not null and rej_file_archived_at is null;
end $f$;

revoke all on function public.opd_extref_archive_due(int) from public, anon, authenticated;
revoke all on function public.opd_extref_archive_mark(bigint, text) from public, anon, authenticated;
grant execute on function public.opd_extref_archive_due(int) to service_role;
grant execute on function public.opd_extref_archive_mark(bigint, text) to service_role;

revoke all on function public.opd_extref_submit(jsonb) from public;
revoke all on function public.opd_extref_nurse_list(text, text, bigint[], text) from public;
revoke all on function public.opd_extref_nurse_act(text, text, bigint, text, text) from public;
grant execute on function public.opd_extref_submit(jsonb) to anon, authenticated;
grant execute on function public.opd_extref_nurse_list(text, text, bigint[], text) to anon, authenticated;
grant execute on function public.opd_extref_nurse_act(text, text, bigint, text, text) to anon, authenticated;
revoke all on function public.opd_extref_set_file(bigint, text, text) from public, anon;
grant execute on function public.opd_extref_set_file(bigint, text, text) to authenticated;
revoke all on function public.opd_extref_can_view() from public, anon;
grant execute on function public.opd_extref_can_view() to authenticated;
revoke all on function public.opd_rr_letter(uuid) from public, anon;
grant execute on function public.opd_rr_letter(uuid) to authenticated;
revoke all on function public.opd_extref_can_read_letter_(text) from public, anon;
grant execute on function public.opd_extref_can_read_letter_(text) to authenticated;


-- ============================================================
-- migration extref_nurse_code_fail_persist (31-12-2026)
-- دوال التمريض ترجع {error} بدل raise حتى يُحفظ سجل المحاولات الخاطئة (opd_extref_fails)
-- الصيغة الحالية من قاعدة البيانات (تحل محل ما فوقها لنفس الدوال):
-- ============================================================
CREATE OR REPLACE FUNCTION public.opd_extref_code(p_code text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  if p_code is not null then
    if p_code !~ '^[A-Za-z0-9]{4,20}$' then raise exception 'CODE_FORMAT'; end if;
    update public.opd_extref_settings set code = p_code, updated_at = now() where id = 1;
  end if;
  return (select code from public.opd_extref_settings where id = 1);
end $function$
;

CREATE OR REPLACE FUNCTION public.opd_extref_nurse_act(p_code text, p_device text, p_id bigint, p_action text, p_nurse text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare e public.opd_ext_referrals; er text; nn text := left(btrim(coalesce(p_nurse,'')),80);
begin
  er := public.opd_extref_nurse_chk_(p_code, p_device);
  if er is not null then return jsonb_build_object('error', er); end if;
  if length(nn) < 2 then return jsonb_build_object('error','FIELDS'); end if;
  select * into e from public.opd_ext_referrals where id = p_id for update;
  if e.id is null then return jsonb_build_object('error','NOT_FOUND'); end if;
  if p_action = 'completed' then
    if e.status <> 'missing' then return jsonb_build_object('error','NOT_PENDING'); end if;
    update public.opd_ext_referrals set status = 'new', nurse_ack = 'تم الاستكمال', nurse_ack_at = now(), nurse_ack_by = nn,
      coord_note = left(coalesce(coord_note || ' · ', '') || 'أكمل التمريض النواقص (' || nn || ')', 500) where id = p_id;
  elsif p_action = 'seen' then
    if e.status not in ('rejected_coord','rejected_hospital') then return jsonb_build_object('error','NOT_PENDING'); end if;
    update public.opd_ext_referrals set nurse_ack = 'تم الاطلاع على الرفض', nurse_ack_at = now(), nurse_ack_by = nn,
      status = case when e.status = 'rejected_coord' then 'closed' else e.status end,
      coord_note = case when e.status = 'rejected_coord' then left(coalesce(coord_note || ' · ', '') || 'اطلع التمريض على رفض التنسيق (' || nn || ')', 500) else coord_note end
    where id = p_id;
  else
    return jsonb_build_object('error','ACTION');
  end if;
  select * into e from public.opd_ext_referrals where id = p_id;
  return jsonb_build_object('row', public.opd_extref_nurse_row_(e));
end $function$
;

CREATE OR REPLACE FUNCTION public.opd_extref_nurse_chk_(p_code text, p_device text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare dv text := left(coalesce(nullif(btrim(p_device),''),'-'), 64);
begin
  if (select count(*) from public.opd_extref_fails where device = dv and at > now() - interval '15 minutes') >= 5
     or (select count(*) from public.opd_extref_fails where at > now() - interval '1 hour') >= 100 then
    return 'LOCKED';
  end if;
  if coalesce(btrim(p_code),'') = '' or btrim(p_code) <> (select code from public.opd_extref_settings where id = 1) then
    insert into public.opd_extref_fails(device) values (dv);
    return 'CODE';
  end if;
  return null;
end $function$
;

CREATE OR REPLACE FUNCTION public.opd_extref_nurse_file(p_code text, p_device text, p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare e public.opd_ext_referrals; er text;
begin
  er := public.opd_extref_nurse_chk_(p_code, p_device);
  if er is not null then return jsonb_build_object('error', er); end if;
  select * into e from public.opd_ext_referrals where id = p_id;
  if e.id is null then return jsonb_build_object('error','NOT_FOUND'); end if;
  if e.rej_file_archived_at is not null then return jsonb_build_object('error','ARCHIVED'); end if;
  if e.rej_file_path is null then return jsonb_build_object('error','NO_FILE'); end if;
  return jsonb_build_object('path', e.rej_file_path, 'name', e.rej_file_name);
end $function$
;

CREATE OR REPLACE FUNCTION public.opd_extref_nurse_list(p_code text, p_device text, p_ids bigint[] DEFAULT NULL::bigint[], p_file text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare er text; fn text := btrim(translate(coalesce(p_file,''), '٠١٢٣٤٥٦٧٨٩', '0123456789'));
begin
  er := public.opd_extref_nurse_chk_(p_code, p_device);
  if er is not null then return jsonb_build_object('error', er); end if;
  if fn <> '' and fn !~ '^\d{1,12}$' then return jsonb_build_object('error','FILE'); end if;
  return jsonb_build_object('rows', coalesce((select jsonb_agg(public.opd_extref_nurse_row_(e) order by e.created_at desc)
    from public.opd_ext_referrals e
    where (p_ids is not null and e.id = any(p_ids[1:50])) or (fn <> '' and e.file_no = fn)), '[]'::jsonb));
end $function$
;

CREATE OR REPLACE FUNCTION public.opd_extref_nurse_submit(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v bigint; dup bigint; er text; nm text := btrim(regexp_replace(coalesce(p->>'patient_name',''), '\s+', ' ', 'g'));
  mb text := regexp_replace(translate(coalesce(p->>'mobile',''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '\D', '', 'g');
  fn text := btrim(translate(coalesce(p->>'file_no',''), '٠١٢٣٤٥٦٧٨٩', '0123456789'));
  cl text := btrim(coalesce(p->>'clinic','')); dr text := btrim(coalesce(p->>'doctor','')); nn text := btrim(coalesce(p->>'nurse_name',''));
  d date := (now() at time zone 'Asia/Riyadh')::date;
begin
  er := public.opd_extref_nurse_chk_(p->>'code', p->>'device');
  if er is not null then return jsonb_build_object('error', er); end if;
  if (select count(*) from public.opd_ext_referrals where created_at > now() - interval '1 hour') >= 60 then return jsonb_build_object('error','RATE'); end if;
  if mb ~ '^5\d{8}$' then mb := '0' || mb; elsif mb ~ '^9665\d{8}$' then mb := '0' || substr(mb, 4); end if;
  if fn !~ '^\d{1,12}$' then return jsonb_build_object('error','FILE'); end if;
  if nm !~ '^\S+ \S+ \S+' or nm ~ '[0-9<>]' or length(nm) > 120 then return jsonb_build_object('error','NAME'); end if;
  if mb !~ '^05\d{8}$' then return jsonb_build_object('error','MOBILE'); end if;
  if length(nn) < 2 or length(cl) < 2 or length(dr) < 2 then return jsonb_build_object('error','FIELDS'); end if;
  if coalesce((p->>'force')::boolean, false) = false then
    select id into dup from public.opd_ext_referrals
      where file_no = fn and clinic = left(cl,80) and status not in ('accepted','closed') order by created_at desc limit 1;
    if dup is not null then return jsonb_build_object('error','DUP','dup', public.opd_extref_nurse_row_(e)) from public.opd_ext_referrals e where e.id = dup; end if;
  end if;
  insert into public.opd_ext_referrals(ref_date, patient_name, file_no, mobile, nurse_name, clinic, doctor, note, source)
  values (d, nm, fn, mb, left(nn,80), left(cl,80), left(dr,120), nullif(left(btrim(coalesce(p->>'note','')),500),''), 'nurse')
  returning id into v;
  return jsonb_build_object('id', v, 'row', (select public.opd_extref_nurse_row_(e) from public.opd_ext_referrals e where e.id = v));
end $function$
;

CREATE OR REPLACE FUNCTION public.opd_extref_submit(p jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r jsonb;
begin
  r := public.opd_extref_nurse_submit(p || jsonb_build_object('force', true));
  if r ? 'error' then raise exception '%', r->>'error'; end if;
  return (r->>'id')::bigint;
end $function$
;

-- migration extref_code_min8 (31-12-2026): الرمز 8-20 خانة وفيه حرف ورقم
-- opd_extref_code: p_code !~ '^[A-Za-z0-9]{8,20}$' or p_code !~ '[A-Za-z]' or p_code !~ '[0-9]' => CODE_FORMAT

-- migration extref_archive_mark_returns_path (31-12-2026): opd_extref_archive_mark يرجع مسار الملف، و opd_extref_archive_leftovers(limit) لإكمال حذف ملفات مؤرشفة بقيت في المخزن (service_role فقط)

-- migration extref_audit_log (31-12-2026): opd_extref_log + trg_extref_log (opd_ext_referrals) + trg_extref_log_booking (opd_appt_requests) + opd_extref_log_get(p_id) لأصحاب extref_coord/extref_view

-- migration extref_letter_optional (31-12-2026): opd_extref_update لا يشترط rej_file_path لـ rejected_hospital

-- migration extref_old_page_closed (31-12-2026): revoke execute opd_extref_submit from anon, authenticated (للإرجاع: grant)

-- migration coord_department (31-12-2026): med_coord_head، extref_head، extref_view في القيد، opd_extref_is_head، opd_extref_team_stats (مجاميع فقط)
