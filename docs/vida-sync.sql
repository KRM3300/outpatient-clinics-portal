-- مطابقة الشيت مع Vida — 22 ديسمبر 2026
-- زر «تحديث من Vida» (رابط مفضلة يشتغل داخل Vida على جهاز المستشفى) يرسل جلسات أطباء الجدول الأسبوعي للمنصة.
-- بيانات جداول فقط (الطبيب، التاريخ، العيادة، الوقت، عدد المواعيد)، بدون أي بيانات مرضى.
-- المقارنة تصير في صفحة /schedule-check/، وكل فرق يصير مهمة لمحمد ناصر الوقيت (المصدر vida) وتنقفل لحالها لما ينحل.

-- 1) الصلاحية
alter table public.opd_user_perms drop constraint if exists opd_user_perms_perm_check;
alter table public.opd_user_perms add constraint opd_user_perms_perm_check check (perm = any (array[
  'appt_er_request','corr_view','corr_edit','bot_review','appt_fu_request','appt_er_handle','appt_fu_handle','pe_submit','pe_handle',
  'pe_supervisor','pe_alert','nc_submit','nc_view','nc_edit','kpi_view','guide_view','schedule_view','prod_view','appt_affiliate_request',
  'appt_low_back_request','appt_breast_request','appt_phc_triage_request','appt_booking_handle','appt_booking_admin','perf_report','eservices',
  'doctor_contacts','ops_handle','ops_supervisor','tasks_manage','reports_audio','reports_optic','overdue_book','overdue_supervise','pe_book',
  'prog_register','perf_guide','vq_nurse','vq_issue','vq_supervise','directory_view','doctor_leaves_view','cl_staff','cl_supervisor',
  'cl_priority_add','vida_sync']::text[]));

-- 2) مصدر المهمة
alter table public.opd_tasks drop constraint if exists opd_tasks_source_check;
alter table public.opd_tasks add constraint opd_tasks_source_check
  check (source in ('other', 'nc', 'pe', 'audit', 'meeting', 'capa', 'overdue', 'vida'));

-- 3) الجداول
create table if not exists public.opd_vida_sessions (
  emp text not null,
  d date not null,
  clinic_id int not null,
  clinic text,
  t_start time not null,
  t_end time not null,
  slots int,
  slot_min int,
  category text,
  template text,
  primary key (emp, d, clinic_id, t_start)
);
create index if not exists opd_vida_sessions_d on public.opd_vida_sessions (d);
alter table public.opd_vida_sessions enable row level security;
revoke all on public.opd_vida_sessions from anon, authenticated;

create table if not exists public.opd_vida_sync_runs (
  id bigserial primary key,
  at timestamptz not null default now(),
  by_user uuid references auth.users(id),
  d_from date not null,
  d_to date not null,
  doctors int not null,
  sessions int not null,
  missing text[] not null default '{}'
);
alter table public.opd_vida_sync_runs enable row level security;
revoke all on public.opd_vida_sync_runs from anon, authenticated;

-- فروق يستثنيها المدير (مثل عيادة معلّقة بقرار)
create table if not exists public.opd_vida_ignore (
  k text primary key check (char_length(k) <= 120),
  note text check (note is null or char_length(note) <= 300),
  by_user uuid references auth.users(id),
  at timestamptz not null default now()
);
alter table public.opd_vida_ignore enable row level security;
revoke all on public.opd_vida_ignore from anon, authenticated;

create or replace function public.opd_vida_can() returns boolean
language sql stable security definer set search_path = public as $$
  select public.opd_has_perm('vida_sync');
$$;
grant execute on function public.opd_vida_can() to authenticated;

-- 4) أطباء الجدول الأسبوعي بأرقامهم الوظيفية (للرابط داخل Vida)
create or replace function public.opd_vida_targets() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.opd_vida_can() then raise exception 'Not authorized'; end if;
  return coalesce((
    select jsonb_agg(distinct jsonb_build_object('emp', d.emp, 'name', d.full_name))
    from public.opd_clinic_schedule c, jsonb_array_elements(c.data->'SCH_DATA') e
    join public.opd_sc_doctors d on upper(trim(d.full_name)) = upper(trim(e->>'fullName'))
    where c.id = 1 and coalesce(d.emp, '') <> ''), '[]'::jsonb);
end $$;
grant execute on function public.opd_vida_targets() to authenticated;

-- 5) استلام الجلسات: يمسح نطاق التواريخ للأطباء المرسلين ثم يضيف
-- p_rows: [{emp, d, cid, clinic, s, e, n, m, cat, tpl}]
create or replace function public.opd_vida_ingest(p_from date, p_to date, p_emps text[], p_rows jsonb, p_missing text[] default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.opd_vida_can() then raise exception 'Not authorized'; end if;
  if p_to < p_from or p_to - p_from > 200 then raise exception 'range'; end if;
  if coalesce(array_length(p_emps, 1), 0) = 0 or array_length(p_emps, 1) > 500 then raise exception 'doctors'; end if;
  if jsonb_array_length(coalesce(p_rows, '[]'::jsonb)) > 30000 then raise exception 'rows'; end if;
  delete from public.opd_vida_sessions where emp = any (p_emps) and d between p_from and p_to;
  insert into public.opd_vida_sessions (emp, d, clinic_id, clinic, t_start, t_end, slots, slot_min, category, template)
  select left(r->>'emp', 20), (r->>'d')::date, (r->>'cid')::int, left(r->>'clinic', 120), (r->>'s')::time, (r->>'e')::time,
         nullif(r->>'n', '')::int, nullif(r->>'m', '')::int, left(r->>'cat', 20), left(r->>'tpl', 120)
  from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) r
  where (r->>'emp') = any (p_emps) and (r->>'d')::date between p_from and p_to
  on conflict do nothing;
  get diagnostics n = row_count;
  insert into public.opd_vida_sync_runs (by_user, d_from, d_to, doctors, sessions, missing)
  values (auth.uid(), p_from, p_to, array_length(p_emps, 1), n, coalesce(p_missing, '{}'));
  delete from public.opd_vida_sessions where d < current_date - 14;
  return jsonb_build_object('sessions', n);
end $$;
grant execute on function public.opd_vida_ingest(date, date, text[], jsonb, text[]) to authenticated;

-- 6) قراءة الصفحة
create or replace function public.opd_vida_data(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.opd_vida_can() then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'run', (select to_jsonb(r) - 'by_user' || jsonb_build_object('by', (select m.full_name from public.opd_appt_members m where m.user_id = r.by_user limit 1))
            from public.opd_vida_sync_runs r order by r.at desc limit 1),
    'sessions', coalesce((select jsonb_agg(jsonb_build_array(s.emp, s.d, s.clinic_id, s.clinic, to_char(s.t_start, 'HH24:MI'), to_char(s.t_end, 'HH24:MI'), s.slots, s.slot_min, s.category, s.template) order by s.d, s.t_start)
                          from public.opd_vida_sessions s where s.d between p_from and p_to), '[]'::jsonb),
    'ignore', coalesce((select jsonb_object_agg(k, coalesce(note, '')) from public.opd_vida_ignore), '{}'::jsonb),
    'doctors', public.opd_vida_targets(),
    'admin', public.opd_kpi_is_admin());
end $$;
grant execute on function public.opd_vida_data(date, date) to authenticated;

create or replace function public.opd_vida_ignore_set(p_k text, p_note text, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if p_on then
    insert into public.opd_vida_ignore (k, note, by_user) values (left(p_k, 120), left(p_note, 300), auth.uid())
    on conflict (k) do update set note = excluded.note, by_user = excluded.by_user, at = now();
  else
    delete from public.opd_vida_ignore where k = p_k;
  end if;
end $$;
grant execute on function public.opd_vida_ignore_set(text, text, boolean) to authenticated;

-- 7) مزامنة المهام: p_open = [{k, title, details, first}] الفروق المفتوحة بعد الاستثناءات
-- المسند له والمنشئ من إعداد «مواعيد تحتاج حجز» (محمد ناصر الوقيت باسم حساب المدير)
create or replace function public.opd_vida_task_sync(p_open jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s public.opd_ovd_task_settings; n_new int; n_upd int; n_done int;
begin
  if not public.opd_vida_can() then raise exception 'Not authorized'; end if;
  if jsonb_array_length(coalesce(p_open, '[]'::jsonb)) > 400 then raise exception 'too many'; end if;
  select * into s from public.opd_ovd_task_settings where id = 1;
  if not found then return jsonb_build_object('skipped', true); end if;

  insert into public.opd_tasks (title, details, priority, status, assignee, created_by, due, source, source_ref)
  select left(e->>'title', 200), left(e->>'details', 2000), 'normal', 'new', s.assignee, s.creator,
         case when coalesce(e->>'first', '') ~ '^\d{4}-\d{2}-\d{2}$' then (e->>'first')::date - 3 end, 'vida', left(e->>'k', 120)
  from jsonb_array_elements(coalesce(p_open, '[]'::jsonb)) e
  where coalesce(e->>'k', '') <> ''
    and not exists (select 1 from public.opd_tasks t where t.source = 'vida' and t.source_ref = e->>'k' and t.status <> 'done');
  get diagnostics n_new = row_count;

  update public.opd_tasks t set details = left(e->>'details', 2000)
  from jsonb_array_elements(coalesce(p_open, '[]'::jsonb)) e
  where t.source = 'vida' and t.source_ref = e->>'k' and t.status <> 'done' and t.details is distinct from left(e->>'details', 2000);
  get diagnostics n_upd = row_count;

  with c as (
    update public.opd_tasks t set status = 'done'
    where t.source = 'vida' and t.status <> 'done'
      and not exists (select 1 from jsonb_array_elements(coalesce(p_open, '[]'::jsonb)) e where e->>'k' = t.source_ref)
    returning t.id)
  insert into public.opd_task_comments (task_id, author, body)
  select c.id, s.creator, 'انحل الفرق: Vida صار مطابق للشيت في آخر تحديث، أو استثناه المدير.' from c;
  get diagnostics n_done = row_count;

  return jsonb_build_object('created', n_new, 'updated', n_upd, 'closed', n_done);
end $$;
grant execute on function public.opd_vida_task_sync(jsonb) to authenticated;

-- 8) الصلاحية لمحمد ناصر الوقيت (المنفذ) + اطلاع الإجازات اللازم للمقارنة
insert into public.opd_user_perms (user_id, perm, granted_by)
values ('6d1fb31b-d67e-47df-8679-a34c67d67f55', 'vida_sync', '32b73b9b-ec97-42d2-be51-7d37c865dccc'),
       ('6d1fb31b-d67e-47df-8679-a34c67d67f55', 'doctor_leaves_view', '32b73b9b-ec97-42d2-be51-7d37c865dccc')
on conflict do nothing;
