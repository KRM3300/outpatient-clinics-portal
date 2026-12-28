-- كير لينك: مسارات الرعاية وجولة قائمة التحقق (28 ديسمبر 2026، قرار خالد حسب الإطار 1.7)
-- (migration carelink_pathways). كل الجداول مقفلة (RLS بدون سياسات) والوصول عبر دوال SECURITY DEFINER فقط.
-- الإدخال يدوي من المشرفة (بدون سحب تلقائي من موعد). المؤشرات للمدير فقط.
-- التجربة: الصلاحية cl_pathways (مع دور كير لينك) أو المدير.

do $$
declare d text; k text;
begin
  foreach k in array array['cl_pathways'] loop
    select pg_get_constraintdef(c.oid) into d from pg_constraint c where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
    if position(quote_literal(k) in d) = 0 then
      execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
      execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || replace(d, ']', ', ' || quote_literal(k) || '::text]');
    end if;
  end loop;
end $$;

create or replace function public.opd_clp_can() returns boolean language sql stable security definer set search_path = '' as $$
  select public.opd_kpi_is_admin() or (public.opd_cl_role() is not null and public.opd_has_perm('cl_pathways'));
$$;
create or replace function public.opd_clp_lead() returns boolean language sql stable security definer set search_path = '' as $$
  select public.opd_clp_can() and public.opd_cl_role() in ('admin', 'supervisor');
$$;
create or replace function public.opd_clp_today() returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Riyadh')::date;
$$;
create or replace function public.opd_clp_items(p text) returns text[] language sql immutable set search_path = '' as $$
  select case p
    when 'onestop' then array['الموعد مؤكد مع المريض', 'عرف تعليمات التحضير', 'عرف مسار يومه', 'حضر الموعد', 'أكمل خدمات اليوم',
                              'موعد المتابعة أو التحويل محجوز ومسجل في النظام', 'يعرف موعده القادم وأدويته']
    when 'postop' then array['الحالة مستلمة من مكتب تنسيق العمليات', 'المكالمة تمت خلال 48 إلى 72 ساعة من الخروج', 'يعرف موعد المتابعة',
                             'تلقى التثقيف: الجرح والنشاط والأدوية', 'ما عنده عرض يحتاج تصعيد، أو صُعّد لتمريض الجراحة في نفس اليوم', 'حضر موعد المتابعة']
  end;
$$;

create table if not exists public.opd_clp_cases (
  id bigserial primary key,
  pathway text not null check (pathway in ('onestop', 'postop')),
  stage int not null default 1,
  parent_id bigint references public.opd_clp_cases(id),
  clinic text,
  name text not null,
  file_no text,
  mobile text,
  outside_rass boolean not null default false,
  appt_date date,
  discharge_date date,
  col text not null default 'new' check (col in ('new', 'progress', 'waiting', 'escalated', 'done')),
  assignee uuid,
  assigned_at timestamptz,
  due_on date,
  checklist jsonb not null default '{}'::jsonb,
  attempts jsonb not null default '[]'::jsonb,
  esc_type text,
  close_reason text,
  done_at timestamptz,
  approved_at timestamptz,
  approved_by uuid,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  log jsonb not null default '[]'::jsonb
);
create index if not exists opd_clp_cases_assignee on public.opd_clp_cases (assignee);
alter table public.opd_clp_cases enable row level security;
revoke all on public.opd_clp_cases from public, anon, authenticated;
revoke all on sequence public.opd_clp_cases_id_seq from public, anon, authenticated;

create table if not exists public.opd_clp_docs (
  clinic text primary key,
  path text not null,
  version int not null default 1,
  approved_on date not null,
  uploaded_at timestamptz not null default now(),
  uploaded_by uuid default auth.uid()
);
alter table public.opd_clp_docs enable row level security;
revoke all on public.opd_clp_docs from public, anon, authenticated;

create table if not exists public.opd_cl_rounds (
  id bigserial primary key,
  run_date date not null,
  period smallint not null check (period between 1 and 3),
  user_id uuid not null,
  results jsonb not null default '[]'::jsonb,
  tracer text check (tracer is null or char_length(tracer) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (run_date, period, user_id)
);
alter table public.opd_cl_rounds enable row level security;
revoke all on public.opd_cl_rounds from public, anon, authenticated;
revoke all on sequence public.opd_cl_rounds_id_seq from public, anon, authenticated;

-- بنود الجولة: قالب في جدول قوائم التحقق (تتعدّل من صفحة قوائم التحقق بدون برمجة)
insert into public.opd_checklist_templates (name, job_title, items, active, sort)
select 'جولة كير لينك في العيادات', 'cl_round', '["العيادات بدأت في وقتها","الوصول والتفويج (المحطتان 1 و4)","العلامات الحيوية","مريض واحد في غرفة الكشف","خروج مكتمل: الموعد والطلبات مسجلة في النظام، والمريض يعرف موعده والتحويل والأدوية والتحاليل","الأمن الصحي وقت الذروة","اللوحات المعتمدة فقط (أسبوعي)"]'::jsonb, true, 90
where not exists (select 1 from public.opd_checklist_templates where job_title = 'cl_round');

-- ===== مساعدات =====
create or replace function public.opd_clp_name(p uuid) returns text language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(btrim(m.full_name), ''), '') from public.opd_appt_members m where m.user_id = p;
$$;
revoke all on function public.opd_clp_name(uuid) from public, anon, authenticated;

create or replace function public.opd_clp_log_(c public.opd_clp_cases, act text, extra jsonb default '{}'::jsonb) returns jsonb language sql stable security definer set search_path = '' as $$
  select c.log || jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', act) || extra);
$$;
revoke all on function public.opd_clp_log_(public.opd_clp_cases, text, jsonb) from public, anon, authenticated;

create or replace function public.opd_clp_get_(p_id bigint, p_write boolean) returns public.opd_clp_cases language plpgsql stable security definer set search_path = '' as $$
declare c public.opd_clp_cases;
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  select * into c from public.opd_clp_cases where id = p_id;
  if c.id is null then raise exception 'الحالة غير موجودة، حدّث الصفحة'; end if;
  if not public.opd_clp_lead() and c.assignee is distinct from auth.uid() then raise exception 'الحالة مو مكلفة لك'; end if;
  if p_write and c.approved_at is not null and not public.opd_clp_lead() then raise exception 'الحالة معتمدة ومقفلة'; end if;
  return c;
end $$;
revoke all on function public.opd_clp_get_(bigint, boolean) from public, anon, authenticated;

create or replace function public.opd_clp_team() returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.user_id, 'name', btrim(m.full_name)) order by btrim(m.full_name)), '[]')
  from public.opd_appt_members m
  where m.status = 'approved' and exists (select 1 from public.opd_user_perms u where u.user_id = m.user_id and u.perm in ('cl_staff', 'cl_supervisor'));
$$;
revoke all on function public.opd_clp_team() from public, anon, authenticated;

-- ===== القائمة =====
create or replace function public.opd_clp_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare lead boolean := public.opd_clp_lead(); t date := public.opd_clp_today();
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'role', public.opd_cl_role(), 'lead', lead, 'admin', public.opd_kpi_is_admin(), 'me', auth.uid(), 'today', t,
    'items', jsonb_build_object('onestop', to_jsonb(public.opd_clp_items('onestop')), 'postop', to_jsonb(public.opd_clp_items('postop'))),
    'team', case when lead then public.opd_clp_team() else '[]'::jsonb end,
    'docs', (select coalesce(jsonb_agg(jsonb_build_object('clinic', d.clinic, 'path', d.path, 'version', d.version, 'approved_on', d.approved_on)), '[]') from public.opd_clp_docs d),
    'cases', (select coalesce(jsonb_agg(to_jsonb(c) - 'created_by' - 'approved_by' || jsonb_build_object('assignee_name', public.opd_clp_name(c.assignee)) order by c.due_on nulls last, c.id), '[]')
              from public.opd_clp_cases c
              where (lead or c.assignee = auth.uid()) and (c.approved_at is null or c.approved_at > now() - interval '30 days')));
end $$;

-- ===== الإدخال والتكليف (المشرفة والمدير) =====
create or replace function public.opd_clp_add(p jsonb) returns bigint language plpgsql security definer set search_path = '' as $$
declare v public.opd_clp_cases; a uuid := nullif(p->>'assignee', '')::uuid; v_id bigint;
begin
  if not public.opd_clp_lead() then raise exception 'Not authorized'; end if;
  v.pathway := p->>'pathway';
  if v.pathway not in ('onestop', 'postop') then raise exception 'اختر المسار'; end if;
  v.name := left(btrim(regexp_replace(coalesce(p->>'name', ''), '\s+', ' ', 'g')), 120);
  if char_length(v.name) < 3 then raise exception 'اكتب اسم المريض'; end if;
  v.mobile := regexp_replace(coalesce(p->>'mobile', ''), '\D', '', 'g');
  if v.mobile !~ '^05\d{8}$' then raise exception 'رقم الجوال غير صحيح'; end if;
  v.file_no := nullif(regexp_replace(coalesce(p->>'file_no', ''), '\D', '', 'g'), '');
  v.clinic := nullif(left(btrim(coalesce(p->>'clinic', '')), 120), '');
  if v.clinic is null then raise exception 'اختر العيادة'; end if;
  v.outside_rass := coalesce((p->>'outside_rass')::boolean, false);
  v.appt_date := nullif(p->>'appt_date', '')::date;
  v.discharge_date := nullif(p->>'discharge_date', '')::date;
  if v.pathway = 'onestop' and v.appt_date is null then raise exception 'اكتب تاريخ الموعد'; end if;
  if v.pathway = 'postop' and v.discharge_date is null then raise exception 'اكتب تاريخ الخروج'; end if;
  if a is not null and not (public.opd_clp_team() @> jsonb_build_array(jsonb_build_object('id', a))) then raise exception 'الفنية مو من فريق كير لينك'; end if;
  insert into public.opd_clp_cases (pathway, clinic, name, file_no, mobile, outside_rass, appt_date, discharge_date, assignee, assigned_at, due_on, log)
  values (v.pathway, v.clinic, v.name, v.file_no, v.mobile, v.outside_rass, v.appt_date, v.discharge_date, a,
          case when a is not null then now() end, case when a is not null then public.opd_clp_today() + 14 end,
          jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', 'إدخال', 'to', public.opd_clp_name(a))))
  returning opd_clp_cases.id into v_id;
  return v_id;
end $$;

create or replace function public.opd_clp_assign(p_id bigint, p_assignee uuid) returns void language plpgsql security definer set search_path = '' as $$
declare c public.opd_clp_cases;
begin
  if not public.opd_clp_lead() then raise exception 'Not authorized'; end if;
  c := public.opd_clp_get_(p_id, true);
  if p_assignee is not null and not (public.opd_clp_team() @> jsonb_build_array(jsonb_build_object('id', p_assignee))) then raise exception 'الفنية مو من فريق كير لينك'; end if;
  update public.opd_clp_cases set assignee = p_assignee, assigned_at = now(), due_on = public.opd_clp_today() + 14,
    log = public.opd_clp_log_(c, 'تكليف', jsonb_build_object('to', public.opd_clp_name(p_assignee))) where id = p_id;
end $$;

-- ===== قائمة التحقق =====
create or replace function public.opd_clp_check(p_id bigint, p_item int, p_val boolean) returns void language plpgsql security definer set search_path = '' as $$
declare c public.opd_clp_cases;
begin
  c := public.opd_clp_get_(p_id, true);
  if c.col = 'done' then raise exception 'الحالة مكتملة. انقلها لعمود ثاني قبل التعديل'; end if;
  if p_item < 1 or p_item > array_length(public.opd_clp_items(c.pathway), 1) then raise exception 'بند غير صحيح'; end if;
  update public.opd_clp_cases set checklist = case when p_val then checklist || jsonb_build_object(p_item::text, true) else checklist - p_item::text end,
    log = public.opd_clp_log_(c, case when p_val then 'تم البند' else 'إلغاء البند' end, jsonb_build_object('item', p_item)) where id = p_id;
end $$;

-- ===== محاولة الاتصال =====
create or replace function public.opd_clp_attempt(p_id bigint, p_result text, p_concern boolean, p_note text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.opd_clp_cases; t date := public.opd_clp_today(); n int; ans int; v_col text; reason text; esc text;
begin
  c := public.opd_clp_get_(p_id, true);
  if c.col = 'done' then raise exception 'الحالة مكتملة'; end if;
  if p_result not in ('ردّ', 'لم يرد', 'رقم غير صحيح') then raise exception 'اختر نتيجة الاتصال'; end if;
  if p_result = 'ردّ' and p_concern is null then raise exception 'حدد: عنده عرض أو قلق طبي؟'; end if;
  if exists (select 1 from jsonb_array_elements(c.attempts) a where a->>'day' = t::text) then raise exception 'سجّلت محاولة اليوم. المحاولة الثانية في يوم ثاني'; end if;
  v_col := c.col; esc := c.esc_type;
  if p_result = 'ردّ' and p_concern then v_col := 'escalated'; esc := 'قلق طبي';
  elsif c.col = 'new' then v_col := 'progress'; end if;
  c.attempts := c.attempts || jsonb_build_array(jsonb_build_object('day', t, 'at', now(), 'result', p_result, 'concern', coalesce(p_concern, false),
                 'note', nullif(left(btrim(coalesce(p_note, '')), 500), ''), 'by', public.opd_clp_name(auth.uid())));
  n := jsonb_array_length(c.attempts);
  select count(*) into ans from jsonb_array_elements(c.attempts) a where a->>'result' = 'ردّ';
  if ans = 0 and n >= 3 then v_col := 'done'; reason := 'تعذّر التواصل'; end if;
  update public.opd_clp_cases set attempts = c.attempts, col = v_col, esc_type = esc,
    close_reason = coalesce(reason, close_reason), done_at = case when reason is not null then now() else done_at end,
    log = public.opd_clp_log_(c, 'محاولة اتصال', jsonb_build_object('result', p_result, 'concern', coalesce(p_concern, false))) where id = p_id;
  return jsonb_build_object('col', v_col, 'attempts', n, 'closed', reason is not null);
end $$;

-- ===== النقل بين الأعمدة =====
create or replace function public.opd_clp_move(p_id bigint, p_col text, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare c public.opd_clp_cases; lead boolean := public.opd_clp_lead(); r text := nullif(left(btrim(coalesce(p_reason, '')), 300), ''); full_ boolean;
begin
  c := public.opd_clp_get_(p_id, true);
  if p_col not in ('new', 'progress', 'waiting', 'escalated', 'done') then raise exception 'عمود غير صحيح'; end if;
  if p_col = c.col then return; end if;
  if p_col = 'new' and not lead then raise exception 'النقل لعمود «جديدة» للمشرفة'; end if;
  if c.approved_at is not null and not lead then raise exception 'الحالة معتمدة'; end if;
  if p_col = 'escalated' and (r is null or r not in ('قلق طبي', 'طبيب', 'تمريض', 'قسم آخر')) then raise exception 'اختر جهة التصعيد'; end if;
  full_ := (select count(*) from jsonb_object_keys(c.checklist)) >= array_length(public.opd_clp_items(c.pathway), 1);
  if p_col = 'done' and not full_ and r is null then raise exception 'قائمة التحقق ناقصة: اكتب سبب الإقفال'; end if;
  update public.opd_clp_cases set col = p_col,
    esc_type = case when p_col = 'escalated' then r else esc_type end,
    close_reason = case when p_col = 'done' then case when full_ then null else r end else null end,
    done_at = case when p_col = 'done' then now() else null end,
    approved_at = null, approved_by = null,
    log = public.opd_clp_log_(c, 'نقل', jsonb_build_object('from', c.col, 'to', p_col, 'reason', r)) where id = p_id;
end $$;

create or replace function public.opd_clp_approve(p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
declare c public.opd_clp_cases;
begin
  if not public.opd_clp_lead() then raise exception 'الاعتماد للمشرفة'; end if;
  c := public.opd_clp_get_(p_id, true);
  if c.col <> 'done' then raise exception 'الحالة مو مكتملة'; end if;
  update public.opd_clp_cases set approved_at = now(), approved_by = auth.uid(), log = public.opd_clp_log_(c, 'اعتماد') where id = p_id;
end $$;

-- محطة جديدة لنفس المريض (للمشرفة أو الفنية المكلفة)
create or replace function public.opd_clp_next(p_id bigint, p_clinic text, p_date date) returns bigint language plpgsql security definer set search_path = '' as $$
declare c public.opd_clp_cases; v_id bigint;
begin
  c := public.opd_clp_get_(p_id, false);
  insert into public.opd_clp_cases (pathway, stage, parent_id, clinic, name, file_no, mobile, outside_rass, appt_date, discharge_date, assignee, assigned_at, due_on, log)
  values (c.pathway, c.stage + 1, c.id, coalesce(nullif(btrim(p_clinic), ''), c.clinic), c.name, c.file_no, c.mobile, c.outside_rass,
          case when c.pathway = 'onestop' then coalesce(p_date, c.appt_date) else c.appt_date end, c.discharge_date,
          c.assignee, now(), public.opd_clp_today() + 14,
          jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', 'محطة جديدة', 'from', c.id)))
  returning opd_clp_cases.id into v_id;
  update public.opd_clp_cases set log = public.opd_clp_log_(c, 'فُتحت محطة جديدة', jsonb_build_object('case', v_id)) where opd_clp_cases.id = c.id;
  return v_id;
end $$;

-- ===== تعليمات العيادات (المدير يرفع، الفريق يقرأ) =====
create or replace function public.opd_clp_doc_set(p_clinic text, p_path text, p_approved date) returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if p_path !~ '^clp/' then raise exception 'مسار غير صحيح'; end if;
  insert into public.opd_clp_docs (clinic, path, version, approved_on) values (p_clinic, p_path, 1, p_approved)
  on conflict (clinic) do update set path = excluded.path, version = public.opd_clp_docs.version + 1, approved_on = excluded.approved_on, uploaded_at = now(), uploaded_by = auth.uid();
end $$;

-- ===== الجولة =====
create or replace function public.opd_clr_state(p_date date default null) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d date := coalesce(p_date, public.opd_clp_today());
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  return jsonb_build_object('today', public.opd_clp_today(),
    'items', (select items from public.opd_checklist_templates where job_title = 'cl_round' and active order by sort limit 1),
    'mine', (select coalesce(jsonb_agg(jsonb_build_object('period', r.period, 'results', r.results, 'tracer', r.tracer, 'at', r.updated_at) order by r.period), '[]')
             from public.opd_cl_rounds r where r.run_date = d and r.user_id = auth.uid()));
end $$;

create or replace function public.opd_clr_save(p_period int, p_results jsonb, p_tracer text) returns void language plpgsql security definer set search_path = '' as $$
declare items jsonb; n int; x jsonb; clean jsonb := '[]'::jsonb; i int; weekly boolean;
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  if p_period not between 1 and 3 then raise exception 'اختر الفترة'; end if;
  select t.items into items from public.opd_checklist_templates t where t.job_title = 'cl_round' and t.active order by t.sort limit 1;
  n := coalesce(jsonb_array_length(items), 0);
  if n = 0 then raise exception 'بنود الجولة غير موجودة'; end if;
  for i in 1..n loop
    weekly := (items->>(i - 1)) ~ 'أسبوعي';
    x := null;
    select e into x from jsonb_array_elements(coalesce(p_results, '[]')) e where (e->>'i')::int = i limit 1;
    if x is null or x->'ok' is null or jsonb_typeof(x->'ok') <> 'boolean' then
      if weekly then continue; end if;
      raise exception 'حدد مطابق أو غير مطابق للبند %', i;
    end if;
    if not (x->>'ok')::boolean and char_length(btrim(coalesce(x->>'note', ''))) < 3 then raise exception 'اكتب ملاحظة للبند غير المطابق %', i; end if;
    clean := clean || jsonb_build_array(jsonb_build_object('i', i, 'item', items->>(i - 1), 'ok', (x->>'ok')::boolean,
               'note', case when (x->>'ok')::boolean then null else left(btrim(x->>'note'), 500) end));
  end loop;
  insert into public.opd_cl_rounds (run_date, period, user_id, results, tracer)
  values (public.opd_clp_today(), p_period, auth.uid(), clean, nullif(left(btrim(coalesce(p_tracer, '')), 500), ''))
  on conflict (run_date, period, user_id) do update set results = excluded.results, tracer = excluded.tracer, updated_at = now();
end $$;

-- ===== المؤشرات (المدير فقط) =====
create or replace function public.opd_clp_stats() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t date := public.opd_clp_today();
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'paths', (select coalesce(jsonb_agg(q order by q->>'pathway'), '[]') from (
      select jsonb_build_object('pathway', p, 'total', count(*), 'done', count(*) filter (where col = 'done'),
        'done_ontime', count(*) filter (where col = 'done' and done_at::date <= due_on),
        'due_passed', count(*) filter (where due_on < t or col = 'done'),
        'approved', count(*) filter (where approved_at is not null),
        'unreach', count(*) filter (where close_reason = 'تعذّر التواصل'),
        'att_yes', count(*) filter (where checklist ? (case when p = 'onestop' then '4' else '6' end)),
        'att_base', count(*) filter (where coalesce(appt_date, '9999-12-31') < t),
        'call72', count(*) filter (where p = 'postop' and checklist ? '2'),
        'call_base', count(*) filter (where p = 'postop' and discharge_date <= t - 3),
        'esc', (select coalesce(jsonb_object_agg(k, v), '{}') from (select esc_type k, count(*) v from public.opd_clp_cases e where e.pathway = p and e.esc_type is not null group by esc_type) z)) q
      from (select pathway p, * from public.opd_clp_cases) c group by p) s),
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('name', public.opd_clp_name(assignee), 'total', n, 'done', d, 'ontime', o) order by public.opd_clp_name(assignee)), '[]') from (
      select assignee, count(*) n, count(*) filter (where col = 'done') d, count(*) filter (where col = 'done' and done_at::date <= due_on) o
      from public.opd_clp_cases where assignee is not null group by assignee) s),
    'round', jsonb_build_object(
      'rounds', (select count(*) from public.opd_cl_rounds),
      'ok', (select count(*) from public.opd_cl_rounds r, jsonb_array_elements(r.results) e where (e->>'ok')::boolean),
      'nok', (select count(*) from public.opd_cl_rounds r, jsonb_array_elements(r.results) e where not (e->>'ok')::boolean),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('item', item, 'ok', ok, 'nok', nok) order by i), '[]') from (
          select (e->>'i')::int i, max(e->>'item') item, count(*) filter (where (e->>'ok')::boolean) ok, count(*) filter (where not (e->>'ok')::boolean) nok
          from public.opd_cl_rounds r, jsonb_array_elements(r.results) e group by 1) z)));
end $$;

do $$
declare f text;
begin
  foreach f in array array['opd_clp_can()', 'opd_clp_lead()', 'opd_clp_list()', 'opd_clp_add(jsonb)', 'opd_clp_assign(bigint, uuid)', 'opd_clp_check(bigint, int, boolean)',
    'opd_clp_attempt(bigint, text, boolean, text)', 'opd_clp_move(bigint, text, text)', 'opd_clp_approve(bigint)', 'opd_clp_next(bigint, text, date)',
    'opd_clp_doc_set(text, text, date)', 'opd_clr_state(date)', 'opd_clr_save(int, jsonb, text)', 'opd_clp_stats()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;

-- ملفات تعليمات العيادات: حاوية خاصة، القراءة لفريق المسارات والرفع للمدير
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('opd-clp-docs', 'opd-clp-docs', false, 10485760, array['application/pdf', 'image/png', 'image/jpeg'])
on conflict (id) do nothing;
create policy clp_docs_read on storage.objects for select to authenticated using (bucket_id = 'opd-clp-docs' and public.opd_clp_can());
create policy clp_docs_write on storage.objects for insert to authenticated with check (bucket_id = 'opd-clp-docs' and public.opd_kpi_is_admin());
