-- [2026-12-27] قرار خالد: فاتت مهلة الموظف (المهمة المحوّلة من مشرف الفترة) ← ترجع تلقائياً للمشرف.
-- فاتت مهلة المشرف الأصلية (owner_due) ← تتصعّد لمسؤول التصعيد (opd_shift_settings.escalate_user = نائب المدير).
-- السابق يبقى متابعاً (watcher) ويُكتب تعليق بالسبب. الانتظار الموقِف للوقت (قسم/مريض/طبيب) ما ينحسب.
-- يشتغل مع الفحص الدوري opd_shift_run كل 15 دقيقة، بدون جدولة جديدة.
alter table public.opd_tasks add column if not exists auto_returned_at timestamptz, add column if not exists escalated_at timestamptz;

create or replace function public.opd_task_deadline_run() returns jsonb language plpgsql security definer set search_path to '' as $$
declare r record; n_ret int := 0; n_esc int := 0; v_esc uuid; v_a text; v_b text;
begin
  select escalate_user into v_esc from public.opd_shift_settings where id = 1;
  perform set_config('opd.task_handoff', '1', true); perform set_config('opd.series_sys', '1', true);
  -- 1) مهلة الموظف فاتت ← ترجع للمشرف اللي حوّلها
  for r in select * from public.opd_tasks t
           where t.status <> 'done' and t.handed_by is not null and t.sla_done_due is not null and t.sla_done_due < now()
             and not (t.status = 'waiting' and t.wait_reason in ('dept', 'patient', 'doctor'))
           for update skip locked loop
    select full_name into v_a from public.opd_appt_members where user_id = r.assignee;
    select full_name into v_b from public.opd_appt_members where user_id = r.handed_by;
    update public.opd_tasks set assignee = r.handed_by, handed_by = null, status = 'new',
      wait_reason = null, wait_note = null, wait_since = null, auto_returned_at = now() where id = r.id;
    update public.opd_tasks set sla_done_due = coalesce(r.owner_due, sla_done_due) where id = r.id;
    insert into public.opd_task_watchers (task_id, user_id, added_by) values (r.id, r.assignee, r.handed_by) on conflict do nothing;
    delete from public.opd_task_watchers where task_id = r.id and user_id = r.handed_by;
    insert into public.opd_task_comments (task_id, author, body) values (r.id, coalesce(r.created_by, r.handed_by),
      'رجعت تلقائياً من ' || coalesce(v_a, '—') || ' إلى ' || coalesce(v_b, 'مشرف الفترة') || ': فاتت مهلة الموظف ('
      || to_char(r.sla_done_due at time zone 'Asia/Riyadh', 'YYYY-MM-DD HH24:MI') || ') بدون إنجاز.');
    n_ret := n_ret + 1;
  end loop;
  -- 2) مهلة المشرف الأصلية فاتت ← تتصعّد لمسؤول التصعيد
  if v_esc is not null then
    for r in select * from public.opd_tasks t
             where t.status <> 'done' and t.owner is not null and t.owner_due is not null and t.owner_due < now()
               and t.assignee is distinct from v_esc
               and not (t.status = 'waiting' and t.wait_reason in ('dept', 'patient', 'doctor'))
             for update skip locked loop
      select full_name into v_a from public.opd_appt_members where user_id = r.assignee;
      select full_name into v_b from public.opd_appt_members where user_id = r.owner;
      update public.opd_tasks set assignee = v_esc, handed_by = null, owner = null, owner_due = null, status = 'new',
        wait_reason = null, wait_note = null, wait_since = null, escalated_at = now() where id = r.id;
      insert into public.opd_task_watchers (task_id, user_id, added_by) values (r.id, r.owner, v_esc) on conflict do nothing;
      if r.assignee is not null and r.assignee <> r.owner then
        insert into public.opd_task_watchers (task_id, user_id, added_by) values (r.id, r.assignee, v_esc) on conflict do nothing;
      end if;
      delete from public.opd_task_watchers where task_id = r.id and user_id = v_esc;
      insert into public.opd_task_comments (task_id, author, body) values (r.id, coalesce(r.created_by, v_esc),
        'تصعّدت تلقائياً من ' || coalesce(v_a, '—') || case when r.assignee <> r.owner then ' (مشرفها ' || coalesce(v_b, '—') || ')' else '' end
        || ': فاتت المهلة الأصلية (' || to_char(r.owner_due at time zone 'Asia/Riyadh', 'YYYY-MM-DD HH24:MI') || ') بدون إنجاز.');
      n_esc := n_esc + 1;
    end loop;
  end if;
  perform set_config('opd.task_handoff', '', true); perform set_config('opd.series_sys', '', true);
  return jsonb_build_object('returned', n_ret, 'escalated', n_esc);
end $$;
revoke all on function public.opd_task_deadline_run() from public, anon, authenticated;
