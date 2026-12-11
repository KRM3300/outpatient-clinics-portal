-- المهام الإصدار 2 (12 ديسمبر 2026) — المرحلة 2. إضافة فقط وقابل لإعادة التشغيل.
-- 1) وقت استحقاق اختياري (فاضي = نهاية اليوم 11:59 م).
-- 2) علامة «تُحتسب في التقييم» (المدير فقط يغيّرها).
-- 3) «أنجزها» + سجل حركات لكل تغيير حالة أو مكلَّف أو موعد (من، متى، من أي قيمة لأي قيمة).
-- 4) المهام الدورية (opd_task_series): تنشأ حسب جدولها حتى لو ما انقفلت السابقة، من داخل opd-shift-watch (بدون cron جديد).
-- 5) لا تنشأ مهمة دورية لموظف في إجازة معتمدة في دليل الموظف، ويُسجَّل التخطي.
-- ما يتغيّر في الموجود: opd_tasks_guard (إضافات)، opd_tasks_repeat (يتجاهل مهام الجداول الدورية)، أمر opd-shift-watch (سطر قبل الطلب).
-- ما يتأثر: لا شيء في مهام «مواعيد تحتاج حجز» (counts_in_eval = false و series_id فاضي).

alter table public.opd_tasks add column if not exists due_time time;
alter table public.opd_tasks add column if not exists counts_in_eval boolean not null default false;
alter table public.opd_tasks add column if not exists completed_by uuid;
alter table public.opd_tasks add column if not exists series_id uuid;

-- ===== سجل الحركات (للقراءة فقط، يكتبه التريغر) =====
create table if not exists public.opd_task_events (
  id bigserial primary key,
  task_id uuid not null,                         -- بدون ربط حذف: يبقى السجل حتى لو حُذفت المهمة
  event text not null check (event in ('created', 'status', 'assignee', 'due', 'eval')),
  from_value text,
  to_value text,
  by_user uuid,                                  -- فاضي = النظام (مزامنة أو مهمة دورية)
  at timestamptz not null default now()
);
create index if not exists opd_task_events_task on public.opd_task_events(task_id, at);
alter table public.opd_task_events enable row level security;
revoke all on public.opd_task_events from public, anon, authenticated;
grant select on public.opd_task_events to authenticated;
drop policy if exists task_events_read on public.opd_task_events;
create policy task_events_read on public.opd_task_events for select to authenticated using (
  public.opd_kpi_is_admin()
  or exists (select 1 from public.opd_tasks t where t.id = task_id
             and (t.assignee = auth.uid() or t.created_by = auth.uid() or public.opd_has_perm('tasks_manage'))));

-- ===== الجداول الدورية =====
-- weekdays: أيام البداية (0 الأحد … 6 السبت)، الافتراضي الأحد إلى الخميس.
-- due_day_offset: الاستحقاق بعد كم يوم من يوم البداية (وردية ليلية 7:30 م – 7:30 ص = 1، وردية الجمعة والسبت 48 ساعة = 2).
create table if not exists public.opd_task_series (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) between 3 and 200),
  details text check (details is null or char_length(details) <= 2000),
  priority text not null default 'normal' check (priority in ('low', 'normal', 'high')),
  assignee uuid not null,
  created_by uuid not null,
  recurrence text not null check (recurrence in ('daily', 'weekly', 'monthly')),
  weekdays smallint[] not null default '{0,1,2,3,4}' check (weekdays <@ '{0,1,2,3,4,5,6}'::smallint[] and cardinality(weekdays) >= 1),
  month_day smallint check (month_day is null or month_day between 1 and 28),
  due_time time,
  due_day_offset smallint not null default 0 check (due_day_offset between 0 and 3),
  counts_in_eval boolean not null default false,
  starts_on date not null default (now() at time zone 'Asia/Riyadh')::date,
  ends_on date,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (recurrence <> 'monthly' or month_day is not null)
);
create unique index if not exists opd_tasks_series_day on public.opd_tasks(series_id, due) where series_id is not null;

create table if not exists public.opd_task_series_skips (
  series_id uuid not null references public.opd_task_series(id) on delete cascade,
  day date not null,
  reason text not null,
  at timestamptz not null default now(),
  primary key (series_id, day)
);

create table if not exists public.opd_task_series_runs (
  id integer primary key check (id = 1),
  last_run timestamptz,
  last_created integer,
  last_skipped integer,
  last_error text
);
insert into public.opd_task_series_runs (id) values (1) on conflict do nothing;

alter table public.opd_task_series enable row level security;
alter table public.opd_task_series_skips enable row level security;
alter table public.opd_task_series_runs enable row level security;
revoke all on public.opd_task_series, public.opd_task_series_skips, public.opd_task_series_runs from public, anon, authenticated;
grant select, insert, update, delete on public.opd_task_series to authenticated;
grant select on public.opd_task_series_skips, public.opd_task_series_runs to authenticated;
drop policy if exists series_admin on public.opd_task_series;
create policy series_admin on public.opd_task_series for all to authenticated
  using (public.opd_kpi_is_admin()) with check (public.opd_kpi_is_admin() and created_by = auth.uid());
drop policy if exists series_skips_admin on public.opd_task_series_skips;
create policy series_skips_admin on public.opd_task_series_skips for select to authenticated using (public.opd_kpi_is_admin());
drop policy if exists series_runs_admin on public.opd_task_series_runs;
create policy series_runs_admin on public.opd_task_series_runs for select to authenticated using (public.opd_kpi_is_admin());

-- ===== التريغرات =====
create or replace function public.opd_tasks_guard() returns trigger
language plpgsql security definer set search_path = public as $fn$
declare v_admin boolean := public.opd_kpi_is_admin();
begin
  if tg_op = 'UPDATE' then
    if new.created_by is distinct from old.created_by then raise exception 'لا يمكن تغيير منشئ المهمة'; end if;
    if new.assignee is distinct from old.assignee and not public.opd_has_perm('tasks_manage') and old.created_by <> auth.uid() then
      raise exception 'إعادة التكليف للمشرف أو منشئ المهمة';
    end if;
    if new.series_id is distinct from old.series_id and auth.uid() is not null and not v_admin then
      raise exception 'لا يمكن تغيير ربط المهمة بجدولها الدوري';
    end if;
  end if;
  -- «تُحتسب في التقييم»: المدير فقط (والنظام)
  if auth.uid() is not null and not v_admin
     and ((tg_op = 'INSERT' and new.counts_in_eval) or (tg_op = 'UPDATE' and new.counts_in_eval is distinct from old.counts_in_eval)) then
    raise exception 'علامة «تُحتسب في التقييم» للمدير فقط';
  end if;
  if tg_op = 'INSERT' and new.series_id is not null and auth.uid() is not null and not v_admin then
    raise exception 'مهام الجداول الدورية ينشئها النظام';
  end if;
  new.updated_at := now();
  if new.status = 'done' and (tg_op = 'INSERT' or old.status is distinct from 'done') then
    new.done_at := now();
    new.completed_by := auth.uid();              -- فاضي = أقفلها النظام
  end if;
  if new.status <> 'done' then new.done_at := null; new.completed_by := null; end if;
  if tg_op = 'UPDATE' and new.status = 'done' and old.status = 'done' then new.completed_by := old.completed_by; end if;
  return new;
end $fn$;

-- التكرار القديم (عند الإقفال) يبقى للمهام القديمة فقط؛ مهام الجداول الدورية تنشأ حسب جدولها
create or replace function public.opd_tasks_repeat() returns trigger
language plpgsql security definer set search_path = public as $fn$
declare base date;
begin
  if new.series_id is null and new.recurrence is not null and new.status = 'done' and old.status is distinct from 'done' then
    base := coalesce(new.due, (now() at time zone 'Asia/Riyadh')::date);
    insert into public.opd_tasks (title, details, priority, assignee, created_by, due, source, source_ref, recurrence)
    values (new.title, new.details, new.priority, new.assignee, new.created_by,
            case new.recurrence when 'daily' then base + 1 when 'weekly' then base + 7 else (base + interval '1 month')::date end,
            new.source, new.source_ref, new.recurrence);
  end if;
  return null;
end $fn$;

create or replace function public.opd_tasks_log() returns trigger
language plpgsql security definer set search_path = public as $fn$
declare u uuid := auth.uid();
begin
  if tg_op = 'INSERT' then
    insert into public.opd_task_events(task_id, event, to_value, by_user) values (new.id, 'created', new.status, u);
    return null;
  end if;
  if new.status is distinct from old.status then
    insert into public.opd_task_events(task_id, event, from_value, to_value, by_user) values (new.id, 'status', old.status, new.status, u);
  end if;
  if new.assignee is distinct from old.assignee then
    insert into public.opd_task_events(task_id, event, from_value, to_value, by_user) values (new.id, 'assignee', old.assignee::text, new.assignee::text, u);
  end if;
  if new.due is distinct from old.due or new.due_time is distinct from old.due_time then
    insert into public.opd_task_events(task_id, event, from_value, to_value, by_user)
    values (new.id, 'due', concat_ws(' ', old.due::text, to_char(old.due_time, 'HH24:MI')), concat_ws(' ', new.due::text, to_char(new.due_time, 'HH24:MI')), u);
  end if;
  if new.counts_in_eval is distinct from old.counts_in_eval then
    insert into public.opd_task_events(task_id, event, from_value, to_value, by_user) values (new.id, 'eval', old.counts_in_eval::text, new.counts_in_eval::text, u);
  end if;
  return null;
end $fn$;
drop trigger if exists opd_tasks_log on public.opd_tasks;
create trigger opd_tasks_log after insert or update on public.opd_tasks for each row execute function public.opd_tasks_log();

-- وقت الاستحقاق الفعلي (فاضي = 11:59 م بتوقيت الرياض)
create or replace function public.opd_task_due_at(p_due date, p_time time) returns timestamptz
language sql immutable set search_path = '' as $fn$
  select case when p_due is null then null
              else ((p_due + coalesce(p_time, time '23:59:59'))::timestamp at time zone 'Asia/Riyadh') end;
$fn$;

-- ===== توليد المهام الدورية: يُستدعى من opd-shift-watch كل 15 دقيقة، ومرة واحدة لكل يوم لكل جدول =====
create or replace function public.opd_task_series_run() returns jsonb
language plpgsql security definer set search_path = public as $fn$
declare
  v_today date := (now() at time zone 'Asia/Riyadh')::date;
  v_dow smallint := extract(dow from v_today)::smallint;
  s public.opd_task_series;
  n_new int := 0; n_skip int := 0; v_on_leave boolean; v_rows int;
begin
  begin
    for s in select * from public.opd_task_series
             where active and starts_on <= v_today and (ends_on is null or ends_on >= v_today) loop
      if s.recurrence = 'monthly' then
        if extract(day from v_today)::int <> s.month_day then continue; end if;
      elsif not (v_dow = any(s.weekdays)) then
        continue;
      end if;
      if exists (select 1 from public.opd_tasks where series_id = s.id and due = v_today + s.due_day_offset)
         or exists (select 1 from public.opd_task_series_skips where series_id = s.id and day = v_today) then
        continue;
      end if;
      -- إجازة معتمدة في دليل الموظف (عبر ربط الحساب بسجل الموظف)
      select exists (select 1 from public.opd_team t join public.opd_team_leaves l on l.staff_id = t.id
                     where t.user_id = s.assignee and l.status = 'approved'
                       and l.start_date <= v_today and l.end_date >= v_today) into v_on_leave;
      if v_on_leave then
        insert into public.opd_task_series_skips(series_id, day, reason) values (s.id, v_today, 'إجازة معتمدة')
        on conflict do nothing;
        n_skip := n_skip + 1;
        continue;
      end if;
      insert into public.opd_tasks (title, details, priority, assignee, created_by, due, due_time, source, recurrence, counts_in_eval, series_id)
      values (s.title, s.details, s.priority, s.assignee, s.created_by, v_today + s.due_day_offset, s.due_time, 'other', s.recurrence, s.counts_in_eval, s.id)
      on conflict do nothing;
      get diagnostics v_rows = row_count;
      n_new := n_new + v_rows;
    end loop;
    update public.opd_task_series_runs set last_run = now(), last_created = n_new, last_skipped = n_skip, last_error = null where id = 1;
  exception when others then
    -- لا يوقف فحص الفترات أبداً: يسجّل الخطأ ويكمل
    update public.opd_task_series_runs set last_run = now(), last_error = left(sqlerrm, 500) where id = 1;
  end;
  return jsonb_build_object('created', n_new, 'skipped', n_skip);
end $fn$;
revoke all on function public.opd_task_series_run() from public, anon, authenticated;

-- تشغيل يدوي من شاشة المدير (نفس الدالة)
create or replace function public.opd_task_series_run_now() returns jsonb
language plpgsql security definer set search_path = public as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return public.opd_task_series_run();
end $fn$;
revoke all on function public.opd_task_series_run_now() from public, anon;
grant execute on function public.opd_task_series_run_now() to authenticated;

-- ===== ربطها بـ opd-shift-watch الموجودة (بدون مهمة مجدولة جديدة) =====
do $$
declare j record;
begin
  select jobid, command into j from cron.job where jobname = 'opd-shift-watch';
  if j.jobid is not null and position('opd_task_series_run' in j.command) = 0 then
    perform cron.alter_job(j.jobid, command := 'select public.opd_task_series_run();' || j.command);
  end if;
end $$;
