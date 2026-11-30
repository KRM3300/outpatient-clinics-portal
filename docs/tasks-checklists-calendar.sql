-- المهام (كانبان) وقوائم التحقق اليومية والتقويم وصفحتي — 1 ديسمبر 2026. إضافة فقط، بدون بيانات مرضى.
-- الصلاحية: tasks_manage = «المهام والقوائم: مشرف» (يكلّف أي موظف، ويدير قوالب القوائم وأحداث التقويم).
-- أي موظف معتمد: يشوف مهامه ويحدّث حالتها ويعلّق، ويعبّي قائمة التحقق الخاصة بوظيفته.

do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''tasks_manage''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''tasks_manage''::text]');
  end if;
end $$;

create or replace function public.opd_is_approved() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.opd_appt_members where user_id = auth.uid() and status = 'approved');
$$;
revoke all on function public.opd_is_approved() from public, anon;
grant execute on function public.opd_is_approved() to authenticated;

-- أسماء الموظفين المعتمدين (للتكليف والعرض) — لحساب معتمد فقط
create or replace function public.opd_member_names() returns table (user_id uuid, full_name text, job_title text)
language sql stable security definer set search_path = public as $$
  select m.user_id, coalesce(nullif(btrim(m.full_name), ''), 'بدون اسم'), m.job_title
  from public.opd_appt_members m
  where m.status = 'approved' and public.opd_is_approved()
  order by 2;
$$;
revoke all on function public.opd_member_names() from public, anon;
grant execute on function public.opd_member_names() to authenticated;

-- ===== المهام =====
create table if not exists public.opd_tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) between 3 and 200),
  details text check (details is null or char_length(details) <= 2000),
  priority text not null default 'normal' check (priority in ('low', 'normal', 'high')),
  status text not null default 'new' check (status in ('new', 'doing', 'waiting', 'done')),
  assignee uuid not null references auth.users(id),
  created_by uuid not null default auth.uid() references auth.users(id),
  due date,
  source text not null default 'other' check (source in ('other', 'nc', 'pe', 'audit', 'meeting', 'capa')),
  source_ref text check (source_ref is null or char_length(source_ref) <= 120),
  recurrence text check (recurrence in ('daily', 'weekly', 'monthly')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  done_at timestamptz
);
create index if not exists opd_tasks_assignee on public.opd_tasks (assignee, status);
alter table public.opd_tasks enable row level security;
revoke all on public.opd_tasks from anon;
grant select, insert, update, delete on public.opd_tasks to authenticated;
drop policy if exists tasks_read on public.opd_tasks;
create policy tasks_read on public.opd_tasks for select to authenticated
  using (public.opd_is_approved() and (assignee = auth.uid() or created_by = auth.uid() or public.opd_has_perm('tasks_manage')));
drop policy if exists tasks_insert on public.opd_tasks;
create policy tasks_insert on public.opd_tasks for insert to authenticated
  with check (public.opd_is_approved() and created_by = auth.uid() and (assignee = auth.uid() or public.opd_has_perm('tasks_manage')));
drop policy if exists tasks_update on public.opd_tasks;
create policy tasks_update on public.opd_tasks for update to authenticated
  using (public.opd_is_approved() and (assignee = auth.uid() or created_by = auth.uid() or public.opd_has_perm('tasks_manage')))
  with check (public.opd_is_approved() and (assignee = auth.uid() or created_by = auth.uid() or public.opd_has_perm('tasks_manage')));
drop policy if exists tasks_delete on public.opd_tasks;
create policy tasks_delete on public.opd_tasks for delete to authenticated
  using (created_by = auth.uid() or public.opd_has_perm('tasks_manage'));

-- المنفّذ لا يغيّر المكلَّف ولا المنشئ إلا إذا كان مشرفاً؛ ووقت الإنجاز يُسجَّل تلقائياً؛ والمتكررة تُنشئ التالية
create or replace function public.opd_tasks_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' then
    if new.created_by is distinct from old.created_by then raise exception 'لا يمكن تغيير منشئ المهمة'; end if;
    if new.assignee is distinct from old.assignee and not public.opd_has_perm('tasks_manage') and old.created_by <> auth.uid() then
      raise exception 'إعادة التكليف للمشرف أو منشئ المهمة';
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'done' and (tg_op = 'INSERT' or old.status is distinct from 'done') then new.done_at := now(); end if;
  if new.status <> 'done' then new.done_at := null; end if;
  return new;
end $$;
drop trigger if exists opd_tasks_guard on public.opd_tasks;
create trigger opd_tasks_guard before insert or update on public.opd_tasks for each row execute function public.opd_tasks_guard();

create or replace function public.opd_tasks_repeat() returns trigger
language plpgsql security definer set search_path = public as $$
declare base date;
begin
  if new.recurrence is not null and new.status = 'done' and old.status is distinct from 'done' then
    base := coalesce(new.due, (now() at time zone 'Asia/Riyadh')::date);
    insert into public.opd_tasks (title, details, priority, assignee, created_by, due, source, source_ref, recurrence)
    values (new.title, new.details, new.priority, new.assignee, new.created_by,
            case new.recurrence when 'daily' then base + 1 when 'weekly' then base + 7 else (base + interval '1 month')::date end,
            new.source, new.source_ref, new.recurrence);
  end if;
  return null;
end $$;
drop trigger if exists opd_tasks_repeat on public.opd_tasks;
create trigger opd_tasks_repeat after update on public.opd_tasks for each row execute function public.opd_tasks_repeat();

create table if not exists public.opd_task_comments (
  id bigserial primary key,
  task_id uuid not null references public.opd_tasks(id) on delete cascade,
  author uuid not null default auth.uid() references auth.users(id),
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
alter table public.opd_task_comments enable row level security;
revoke all on public.opd_task_comments from anon;
grant select, insert on public.opd_task_comments to authenticated;
grant usage on sequence public.opd_task_comments_id_seq to authenticated;
drop policy if exists task_comments_read on public.opd_task_comments;
create policy task_comments_read on public.opd_task_comments for select to authenticated
  using (exists (select 1 from public.opd_tasks t where t.id = task_id));
drop policy if exists task_comments_insert on public.opd_task_comments;
create policy task_comments_insert on public.opd_task_comments for insert to authenticated
  with check (author = auth.uid() and exists (select 1 from public.opd_tasks t where t.id = task_id));

-- ===== قوائم التحقق اليومية =====
create table if not exists public.opd_checklist_templates (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 3 and 120),
  job_title text,               -- null = لكل الوظائف
  items jsonb not null default '[]'::jsonb check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) between 1 and 40),
  active boolean not null default true,
  sort int not null default 0,
  created_by uuid default auth.uid(),
  updated_at timestamptz not null default now()
);
alter table public.opd_checklist_templates enable row level security;
revoke all on public.opd_checklist_templates from anon;
grant select, insert, update, delete on public.opd_checklist_templates to authenticated;
drop policy if exists cl_tpl_read on public.opd_checklist_templates;
create policy cl_tpl_read on public.opd_checklist_templates for select to authenticated using (public.opd_is_approved());
drop policy if exists cl_tpl_manage on public.opd_checklist_templates;
create policy cl_tpl_manage on public.opd_checklist_templates for all to authenticated
  using (public.opd_has_perm('tasks_manage')) with check (public.opd_has_perm('tasks_manage'));

create table if not exists public.opd_checklist_runs (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references public.opd_checklist_templates(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id),
  run_date date not null default ((now() at time zone 'Asia/Riyadh')::date),
  checked jsonb not null default '[]'::jsonb,
  total int not null default 0,
  note text check (note is null or char_length(note) <= 500),
  completed_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (template_id, user_id, run_date)
);
alter table public.opd_checklist_runs enable row level security;
revoke all on public.opd_checklist_runs from anon;
grant select, insert, update on public.opd_checklist_runs to authenticated;
drop policy if exists cl_run_read on public.opd_checklist_runs;
create policy cl_run_read on public.opd_checklist_runs for select to authenticated
  using (user_id = auth.uid() or public.opd_has_perm('tasks_manage'));
drop policy if exists cl_run_write on public.opd_checklist_runs;
create policy cl_run_write on public.opd_checklist_runs for insert to authenticated
  with check (user_id = auth.uid() and public.opd_is_approved() and run_date = ((now() at time zone 'Asia/Riyadh')::date));
drop policy if exists cl_run_update on public.opd_checklist_runs;
create policy cl_run_update on public.opd_checklist_runs for update to authenticated
  using (user_id = auth.uid() and run_date = ((now() at time zone 'Asia/Riyadh')::date))
  with check (user_id = auth.uid() and run_date = ((now() at time zone 'Asia/Riyadh')::date));

-- متابعة المشرف: نسبة إنجاز كل قائمة لكل موظف في فترة
create or replace function public.opd_checklist_report(p_from date, p_to date) returns table (
  run_date date, template text, staff text, done int, total int, completed boolean, note text)
language sql stable security definer set search_path = public as $$
  select r.run_date, t.name, coalesce(nullif(btrim(m.full_name), ''), 'بدون اسم'),
         jsonb_array_length(r.checked), r.total, r.completed_at is not null, r.note
  from public.opd_checklist_runs r
  join public.opd_checklist_templates t on t.id = r.template_id
  left join public.opd_appt_members m on m.user_id = r.user_id
  where public.opd_has_perm('tasks_manage') and r.run_date between p_from and p_to
  order by r.run_date desc, t.name, 3;
$$;
revoke all on function public.opd_checklist_report(date, date) from public, anon;
grant execute on function public.opd_checklist_report(date, date) to authenticated;

-- ===== أحداث التقويم (اجتماعات، لجان، إغلاق عيادة، أخرى) =====
create table if not exists public.opd_events (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) between 3 and 160),
  kind text not null default 'other' check (kind in ('meeting', 'committee', 'closure', 'training', 'other')),
  start_date date not null,
  end_date date not null,
  start_time time,
  note text check (note is null or char_length(note) <= 500),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  check (end_date >= start_date)
);
alter table public.opd_events enable row level security;
revoke all on public.opd_events from anon;
grant select, insert, update, delete on public.opd_events to authenticated;
drop policy if exists events_read on public.opd_events;
create policy events_read on public.opd_events for select to authenticated using (public.opd_is_approved());
drop policy if exists events_manage on public.opd_events;
create policy events_manage on public.opd_events for all to authenticated
  using (public.opd_has_perm('tasks_manage')) with check (public.opd_has_perm('tasks_manage'));

-- الإجازات المعتمدة في فترة (للتقويم): الاسم والتاريخ فقط، بدون نوع الإجازة
create or replace function public.opd_calendar_leaves(p_from date, p_to date) returns table (name text, start_date date, end_date date)
language sql stable security definer set search_path = public as $$
  select t.name, l.start_date, l.end_date
  from public.opd_team_leaves l join public.opd_team t on t.id = l.staff_id
  where public.opd_is_approved() and l.status = 'approved' and l.start_date <= p_to and l.end_date >= p_from
  order by l.start_date;
$$;
revoke all on function public.opd_calendar_leaves(date, date) from public, anon;
grant execute on function public.opd_calendar_leaves(date, date) to authenticated;

-- ===== صفحتي: أعداد المعلق لكل موظف حسب صلاحياته (من قاعدة البيانات) =====
create or replace function public.opd_my_summary() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); today date := (now() at time zone 'Asia/Riyadh')::date; r jsonb := '{}'::jsonb; m record;
begin
  select * into m from public.opd_appt_members where user_id = uid;
  if m is null or m.status <> 'approved' then return jsonb_build_object('approved', false); end if;
  r := jsonb_build_object('approved', true, 'name', m.full_name, 'job', m.job_title, 'admin', public.opd_kpi_is_admin(),
    'tasks_open', (select count(*) from public.opd_tasks where assignee = uid and status <> 'done'),
    'tasks_overdue', (select count(*) from public.opd_tasks where assignee = uid and status <> 'done' and due < today),
    'tasks_due_today', (select count(*) from public.opd_tasks where assignee = uid and status <> 'done' and due = today),
    'checklists', (select count(*) from public.opd_checklist_templates t where t.active and (t.job_title is null or t.job_title = m.job_title)),
    'checklists_done', (select count(*) from public.opd_checklist_runs x join public.opd_checklist_templates t on t.id = x.template_id
                         where x.user_id = uid and x.run_date = today and x.completed_at is not null and t.active),
    'events_today', (select count(*) from public.opd_events where today between start_date and end_date),
    'manage', public.opd_has_perm('tasks_manage'),
    'perms', (select coalesce(jsonb_agg(perm), '[]'::jsonb) from public.opd_user_perms where user_id = uid));
  if public.opd_kpi_is_admin() then
    r := r || jsonb_build_object(
      'perm_requests', (select count(*) from public.opd_perm_requests where status = 'pending'),
      'members_pending', (select count(*) from public.opd_appt_members where status = 'pending'),
      'leaves_pending', (select count(*) from public.opd_team_leaves where status = 'pending'));
  end if;
  return r;
end $$;
revoke all on function public.opd_my_summary() from public, anon;
grant execute on function public.opd_my_summary() to authenticated;

-- قوالب أولية مقترحة (يعدّلها المشرف)
insert into public.opd_checklist_templates (name, job_title, items, sort)
select * from (values
  ('افتتاح العيادات — الاستقبال', 'reception', '["تشغيل أجهزة الاستقبال والطابعات وتسجيل الدخول على موعد وفيدا", "مراجعة قائمة العيادات العاملة اليوم وإغلاقات الأطباء", "التأكد من نظافة وترتيب منطقة الانتظار", "تجهيز أرقام الانتظار ولوحة الإرشاد", "مراجعة الطلبات المعلقة في المنصة (الخدمات الإلكترونية وطلبات الحجز)"]'::jsonb, 1),
  ('إغلاق نهاية الشفت — الاستقبال', 'reception', '["إقفال الطلبات المنتهية في المنصة أو تسليمها للشفت التالي", "التأكد من عدم وجود مراجعين بدون تسجيل وصول", "تسليم الملاحظات للمشرف", "تسجيل الخروج من الأجهزة المشتركة"]'::jsonb, 2),
  ('جولة المشرف اليومية', 'supervisor', '["حضور الموظفين حسب الجدول وتغطية الغياب", "بدء العيادات في الوقت وتسجيل التأخير", "جاهزية الغرف والأجهزة", "مراجعة التنبيهات المتأخرة في المنصة", "مراجعة بلاغات تجربة المريض المفتوحة"]'::jsonb, 3),
  ('تنسيق العمليات — بداية اليوم', 'ops', '["مراجعة طلبات تأجيل وإلغاء العمليات المعلقة", "مراجعة طلبات حجز البرامج الجديدة", "إرسال رسائل سجل رسائل العمليات المعلقة", "تأكيد قائمة عمليات الغد مع الأقسام"]'::jsonb, 4)
) v(name, job_title, items, sort)
where not exists (select 1 from public.opd_checklist_templates);
