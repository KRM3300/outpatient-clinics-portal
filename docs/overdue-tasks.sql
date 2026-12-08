-- «مواعيد تحتاج حجز» كمهام — 8 ديسمبر 2026
-- كل موعد مفتوح يصير مهمة مسندة للمكلَّف (محمد ناصر الوقيت) باسم المدير، فتظهر للمدير في «كلّفت بها غيري».
-- بدون بيانات مريض في المهمة (العيادة، آخر 4 من رقم الموعد، التواريخ فقط)؛ التفاصيل في الشيت عبر قسم «مواعيد تحتاج حجز».
-- المهمة تنقفل تلقائياً لما ينقفل الموعد (تم التقديم، تعذر، انحلت، انتهت المهلة) مع تعليق بالسبب.
-- المزامنة تستدعيها الدالة الوسيطة overdue بعد الاستيراد المسائي وبعد «تم تقديم الموعد» و«تعذر».

alter table public.opd_tasks drop constraint if exists opd_tasks_source_check;
alter table public.opd_tasks add constraint opd_tasks_source_check
  check (source in ('other', 'nc', 'pe', 'audit', 'meeting', 'capa', 'overdue'));

create table if not exists public.opd_ovd_task_settings (
  id int primary key default 1 check (id = 1),
  assignee uuid not null references auth.users(id),
  creator uuid not null references auth.users(id)
);
alter table public.opd_ovd_task_settings enable row level security;
revoke all on public.opd_ovd_task_settings from anon, authenticated;
insert into public.opd_ovd_task_settings (id, assignee, creator)
values (1, '6d1fb31b-d67e-47df-8679-a34c67d67f55',   -- محمد ناصر الوقيت
           '32b73b9b-ec97-42d2-be51-7d37c865dccc')   -- حساب مدير العيادات الخارجية
on conflict (id) do nothing;

-- p_open: المواعيد اللي حالتها «مفتوح» فقط [{mid, clinic, appt, due, priority}]
-- p_closed: أسباب الإقفال المعروفة {mid: "نص"} (من «تم التقديم» أو «تعذر»)
create or replace function public.opd_ovd_task_sync(p_open jsonb, p_closed jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s public.opd_ovd_task_settings; n_new int; n_pri int; n_done int;
begin
  select * into s from public.opd_ovd_task_settings where id = 1;
  if not found then return jsonb_build_object('skipped', true); end if;

  insert into public.opd_tasks (title, details, priority, status, assignee, created_by, due, source, source_ref)
  select left('حجز موعد أبكر – ' || coalesce(nullif(e->>'clinic', ''), 'عيادة') || ' – موعد …' || right(e->>'mid', 4), 200),
         'الموعد الحالي ' || coalesce(e->>'appt', '—') || '، وآخر تاريخ مسموح ' || coalesce(e->>'due', '—')
           || '. بيانات المريض والإجراء من قسم «مواعيد تحتاج حجز» أسفل صفحة المهام. المهمة تنقفل تلقائياً لما ينقفل الموعد.',
         case e->>'priority' when 'عاجل' then 'high' when 'قريب' then 'normal' else 'low' end,
         'new', s.assignee, s.creator,
         case when coalesce(e->>'due', '') ~ '^\d{4}-\d{2}-\d{2}' then left(e->>'due', 10)::date end,
         'overdue', e->>'mid'
  from jsonb_array_elements(coalesce(p_open, '[]'::jsonb)) e
  where coalesce(e->>'mid', '') <> ''
    and not exists (select 1 from public.opd_tasks t where t.source = 'overdue' and t.source_ref = e->>'mid');
  get diagnostics n_new = row_count;

  -- الأولوية تتحدث مع اقتراب آخر تاريخ
  update public.opd_tasks t set priority = case e->>'priority' when 'عاجل' then 'high' when 'قريب' then 'normal' else 'low' end
  from jsonb_array_elements(coalesce(p_open, '[]'::jsonb)) e
  where t.source = 'overdue' and t.source_ref = e->>'mid' and t.status <> 'done'
    and t.priority is distinct from (case e->>'priority' when 'عاجل' then 'high' when 'قريب' then 'normal' else 'low' end);
  get diagnostics n_pri = row_count;

  with c as (
    update public.opd_tasks t set status = 'done'
    where t.source = 'overdue' and t.status <> 'done'
      and not exists (select 1 from jsonb_array_elements(coalesce(p_open, '[]'::jsonb)) e where e->>'mid' = t.source_ref)
    returning t.id, t.source_ref)
  insert into public.opd_task_comments (task_id, author, body)
  select c.id, s.creator, left(coalesce(p_closed->>c.source_ref, 'انقفل الموعد مع تحديث تقرير موعد (انحل أو انتهت المهلة).'), 1000) from c;
  get diagnostics n_done = row_count;

  return jsonb_build_object('created', n_new, 'priority', n_pri, 'closed', n_done);
end $$;
revoke all on function public.opd_ovd_task_sync(jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.opd_ovd_task_sync(jsonb, jsonb) to service_role;

-- مهام المواعيد تنحسب في «مهامي المفتوحة» من أول يوم (مو بس لما يجي تاريخها)، عشان يوصل التنبيه للمكلَّف ويقدّم الموعد قبل آخر تاريخ.
do $$ declare d text; o text := 'and status <> ''done'' and (due is null or due <= today))'; n text := 'and status <> ''done'' and (due is null or due <= today or source = ''overdue''))';
begin
  select pg_get_functiondef('public.opd_my_summary'::regproc) into d;
  if position(n in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pattern count'; end if;
  execute replace(d, o, n);
end $$;
