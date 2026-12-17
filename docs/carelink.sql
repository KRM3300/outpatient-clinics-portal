-- كير لينك (17 ديسمبر 2026): قسم مستقل تحت إدارة المدير.
-- صلاحيتان: cl_staff (موظفة كير لينك) و cl_supervisor (مشرفة كير لينك). المدير يشوف كل شي.
-- بيانات المرضى (مرضى الأولوية وتوحيد مواعيدهم) في شيت OPD Services Responses عبر دالة carelink، ولا تُخزَّن هنا.
-- هنا فقط: تنبيهات الأطباء على الإجراءات (بدون بيانات مرضى) والتقارير الدورية.
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''cl_staff''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''cl_staff''::text, ''cl_supervisor''::text]');
  end if;
end $$;

create or replace function public.opd_cl_role()
returns text language sql stable security definer set search_path to '' as $$
  select case when public.opd_kpi_is_admin() then 'admin'
              when public.opd_has_perm('cl_supervisor') then 'supervisor'
              when public.opd_has_perm('cl_staff') then 'staff' end;
$$;
grant execute on function public.opd_cl_role() to authenticated;
revoke all on function public.opd_cl_role() from anon;

-- ===== تنبيهات الأطباء على الإجراءات =====
create table if not exists public.opd_cl_doctor_notes (
  id bigint generated always as identity primary key,
  doctor_name text not null check (length(btrim(doctor_name)) between 3 and 120),
  clinic text check (clinic is null or length(clinic) <= 120),
  procedure text not null,
  details text check (details is null or length(details) <= 1000),
  stage text not null default 'alert' check (stage in ('alert', 'escalated')),
  created_by uuid default auth.uid(),
  created_by_name text,
  created_at timestamptz not null default now(),
  admin_note text,
  admin_at timestamptz
);
alter table public.opd_cl_doctor_notes enable row level security;
revoke all on public.opd_cl_doctor_notes from anon, authenticated;
create index if not exists opd_cl_doctor_notes_doc on public.opd_cl_doctor_notes (lower(btrim(doctor_name)), created_at);

-- تسجيل تنبيه: أول مرة «تنبيه»، والتكرار لنفس الطبيب خلال 90 يوماً «تصعيد» يطلع للمدير
create or replace function public.opd_cl_note_add(p_doctor text, p_clinic text, p_procedure text, p_details text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_prev int; v_stage text; v_id bigint;
begin
  if public.opd_cl_role() is null then raise exception 'Not authorized'; end if;
  if p_procedure not in ('حجز موعد من الطوارئ', 'متابعة مرضى التنويم', 'حجز موعد المتابعة', 'التحويل بين العيادات', 'الإحالة لجهة خارجية', 'إجراءات العيادة', 'أخرى') then
    raise exception 'اختر الإجراء';
  end if;
  if length(btrim(coalesce(p_doctor, ''))) < 3 then raise exception 'اكتب اسم الطبيب'; end if;
  if p_procedure = 'أخرى' and length(btrim(coalesce(p_details, ''))) < 3 then raise exception 'اكتب التفاصيل'; end if;
  select count(*) into v_prev from public.opd_cl_doctor_notes
   where lower(btrim(doctor_name)) = lower(btrim(p_doctor)) and created_at > now() - interval '90 days';
  v_stage := case when v_prev >= 1 then 'escalated' else 'alert' end;
  insert into public.opd_cl_doctor_notes (doctor_name, clinic, procedure, details, stage, created_by_name)
  values (btrim(p_doctor), nullif(btrim(coalesce(p_clinic, '')), ''), p_procedure, nullif(btrim(coalesce(p_details, '')), ''), v_stage, public.opd_my_full_name())
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'stage', v_stage, 'count', v_prev + 1);
end $$;

create or replace function public.opd_cl_notes_list()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if public.opd_cl_role() is null then raise exception 'Not authorized'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'doctor', n.doctor_name, 'clinic', n.clinic, 'procedure', n.procedure,
      'details', n.details, 'stage', n.stage, 'by', n.created_by_name, 'at', n.created_at, 'admin_note', n.admin_note, 'admin_at', n.admin_at,
      'count90', (select count(*) from public.opd_cl_doctor_notes x where lower(btrim(x.doctor_name)) = lower(btrim(n.doctor_name))
                    and x.created_at > now() - interval '90 days'))
    order by n.created_at desc) from (select * from public.opd_cl_doctor_notes order by created_at desc limit 300) n), '[]'::jsonb);
end $$;

-- المدير: ملاحظة على التصعيد (رفع للإدارة الطبية أو غيره)
create or replace function public.opd_cl_note_admin(p_id bigint, p_note text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  update public.opd_cl_doctor_notes set admin_note = nullif(btrim(coalesce(p_note, '')), ''), admin_at = now() where id = p_id;
end $$;

create or replace function public.opd_cl_doctor_names()
returns jsonb language sql stable security definer set search_path to '' as $$
  select case when public.opd_cl_role() is null then '[]'::jsonb else
    coalesce((select jsonb_agg(distinct jsonb_build_object('name', full_name, 'clinic', clinic)) from public.opd_vida_doctors where full_name is not null), '[]'::jsonb) end;
$$;

-- ===== التقارير الدورية: الموظفة ← المشرفة ← المدير =====
create table if not exists public.opd_cl_reports (
  id bigint generated always as identity primary key,
  author uuid not null default auth.uid(),
  author_name text,
  period_from date not null,
  period_to date not null,
  done text not null check (length(btrim(done)) between 3 and 4000),
  issues text check (issues is null or length(issues) <= 4000),
  suggestions text check (suggestions is null or length(suggestions) <= 4000),
  status text not null default 'submitted' check (status in ('submitted', 'reviewed')),
  sup_note text,
  sup_by_name text,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  check (period_to >= period_from)
);
alter table public.opd_cl_reports enable row level security;
revoke all on public.opd_cl_reports from anon, authenticated;

create or replace function public.opd_cl_report_add(p_from date, p_to date, p_done text, p_issues text, p_suggestions text)
returns bigint language plpgsql security definer set search_path to '' as $$
declare v_id bigint;
begin
  if public.opd_cl_role() is null then raise exception 'Not authorized'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'حدد الفترة'; end if;
  if length(btrim(coalesce(p_done, ''))) < 3 then raise exception 'اكتب وش سويتي في الفترة'; end if;
  insert into public.opd_cl_reports (author_name, period_from, period_to, done, issues, suggestions)
  values (public.opd_my_full_name(), p_from, p_to, btrim(p_done), nullif(btrim(coalesce(p_issues, '')), ''), nullif(btrim(coalesce(p_suggestions, '')), ''))
  returning id into v_id;
  return v_id;
end $$;

-- الموظفة تشوف تقاريرها، والمشرفة والمدير يشوفون الكل
create or replace function public.opd_cl_reports_list()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare r text := public.opd_cl_role();
begin
  if r is null then raise exception 'Not authorized'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'author', x.author_name, 'mine', x.author = auth.uid(), 'from', x.period_from, 'to', x.period_to,
      'done', x.done, 'issues', x.issues, 'suggestions', x.suggestions, 'status', x.status, 'sup_note', x.sup_note, 'sup_by', x.sup_by_name,
      'reviewed_at', x.reviewed_at, 'at', x.created_at) order by x.created_at desc)
    from public.opd_cl_reports x where r in ('admin', 'supervisor') or x.author = auth.uid()), '[]'::jsonb);
end $$;

-- المشرفة: مراجعة التقرير وملاحظتها، فيرتفع للمدير
create or replace function public.opd_cl_report_review(p_id bigint, p_note text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if public.opd_cl_role() not in ('admin', 'supervisor') then raise exception 'Not authorized'; end if;
  update public.opd_cl_reports set status = 'reviewed', sup_note = nullif(btrim(coalesce(p_note, '')), ''), sup_by_name = public.opd_my_full_name(), reviewed_at = now()
   where id = p_id and author <> auth.uid();
  if not found then raise exception 'التقرير غير موجود أو تقريرك أنت'; end if;
end $$;

revoke all on function public.opd_cl_note_add(text, text, text, text), public.opd_cl_notes_list(), public.opd_cl_note_admin(bigint, text),
  public.opd_cl_doctor_names(), public.opd_cl_report_add(date, date, text, text, text), public.opd_cl_reports_list(),
  public.opd_cl_report_review(bigint, text) from public, anon;
grant execute on function public.opd_cl_note_add(text, text, text, text), public.opd_cl_notes_list(), public.opd_cl_note_admin(bigint, text),
  public.opd_cl_doctor_names(), public.opd_cl_report_add(date, date, text, text, text), public.opd_cl_reports_list(),
  public.opd_cl_report_review(bigint, text) to authenticated;
