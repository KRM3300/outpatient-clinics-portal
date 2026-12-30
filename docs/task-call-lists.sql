-- قائمة الاتصال داخل المهام (30-12-2026)
-- migrations: task_call_lists, task_call_lists_stamp_server, task_call_lists_grant
alter table public.opd_task_steps
  add column if not exists kind text not null default 'step',
  add column if not exists call_state text,
  add column if not exists phone text;
alter table public.opd_task_steps add constraint opd_task_steps_kind_chk check (kind in ('step','call'));
alter table public.opd_task_steps add constraint opd_task_steps_call_state_chk
  check (call_state is null or (kind = 'call' and call_state in ('called','noanswer')));
grant update (call_state) on public.opd_task_steps to authenticated;  -- مع done الموجود

create or replace function public.opd_task_steps_stamp()
 returns trigger language plpgsql set search_path to '' as $function$
begin
  if auth.uid() is not null and not public.opd_task_can_plan_(old.task_id) then
    new.task_id := old.task_id; new.body := old.body; new.kind := old.kind; new.phone := old.phone; new.sort := old.sort;
  end if;
  if new.kind = 'call' then new.done := new.call_state is not null; end if;
  if new.done and not old.done then new.done_by := auth.uid(); new.done_at := now(); end if;
  if new.done and old.done and new.call_state is distinct from old.call_state then new.done_by := auth.uid(); new.done_at := now(); end if;
  if not new.done then new.done_by := null; new.done_at := null; end if;
  return new;
end $function$;

create or replace function public.opd_tasks_calls_done_guard()
 returns trigger language plpgsql set search_path to '' as $function$
declare n int;
begin
  if new.status = 'done' and old.status is distinct from 'done' then
    select count(*) into n from public.opd_task_steps s where s.task_id = new.id and s.kind = 'call' and s.call_state is null;
    if n > 0 then raise exception 'باقي % في قائمة الاتصال بدون «تم الاتصال» أو «لم يرد». أكمل القائمة ثم أغلق المهمة.', n; end if;
  end if;
  return new;
end $function$;
create trigger opd_tasks_calls_done_guard before update of status on public.opd_tasks
  for each row execute function public.opd_tasks_calls_done_guard();

-- إضافة مهمة اتصال: صف لكل مريض
-- insert into opd_task_steps(task_id, kind, body, phone, sort) values (<task>, 'call', '<الاسم · ملف · السابق إلى الجديد>', '<جوال>', 10);
