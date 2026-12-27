-- [2026-12-27] قرار خالد: المشرف المفوَّض (opd_task_delegates، مثل مشاري لفريق تنسيق العمليات) يشوف مهام فريقه،
-- ويحوّلها بينهم بقواعد مشرف الفترة، ويلغي أي مهمة على فريقه حتى لو أنشأها المدير. الإلغاء يُسجَّل باسمه وسببه ويوصل تنبيه لمنشئ المهمة.
alter table public.opd_tasks add column if not exists cancelled_at timestamptz, add column if not exists cancelled_by uuid, add column if not exists cancel_reason text;

create or replace function public.opd_task_lead_of_(p_member uuid) returns boolean language sql stable security definer set search_path to '' as $$
  select p_member is not null and exists (select 1 from public.opd_task_delegates d where d.lead_user = auth.uid() and d.member_user = p_member);
$$;

create policy tasks_read_lead on public.opd_tasks for select to authenticated
  using (public.opd_is_approved() and coalesce(source_ref, '') not like 'ach-%' and public.opd_task_lead_of_(assignee));

-- فريق التحويل: موظفو الشفت لمشرف الفترة + كير لينك لمشرفتها + فريق المشرف المفوَّض
create or replace function public.opd_task_shift_team()
 returns table(user_id uuid, full_name text) language sql stable security definer set search_path to '' as $function$
  with d as (select (now() at time zone 'Asia/Riyadh')::date as day),
  my as (select public.opd_roster_shifts_(auth.uid(), d.day, 'supervisor') as s from d),
  shift as (
    select m.user_id, m.full_name from public.opd_appt_members m, d, my
    where cardinality(my.s) > 0 and m.status = 'approved' and m.user_id <> auth.uid()
      and public.opd_roster_shifts_(m.user_id, d.day) && my.s),
  cl as (
    select m.user_id, m.full_name from public.opd_appt_members m
    where m.status = 'approved' and m.job_title = 'carelink' and m.user_id <> auth.uid()
      and exists (select 1 from public.opd_user_perms p where p.user_id = auth.uid() and p.perm = 'cl_supervisor')),
  dl as (
    select m.user_id, m.full_name from public.opd_task_delegates x join public.opd_appt_members m on m.user_id = x.member_user
    where x.lead_user = auth.uid() and m.status = 'approved' and m.user_id <> auth.uid())
  select y.user_id, y.full_name from (select * from shift union select * from cl union select * from dl) y order by y.full_name;
$function$;

create or replace function public.opd_task_cancel(p_task uuid, p_reason text) returns void language plpgsql security definer set search_path to '' as $$
declare t public.opd_tasks; v_me text;
begin
  if not public.opd_is_approved() then raise exception 'Not authorized'; end if;
  select * into t from public.opd_tasks where id = p_task for update;
  if not found then raise exception 'المهمة غير موجودة'; end if;
  if t.status = 'done' then raise exception 'المهمة منجزة أو ملغاة'; end if;
  if t.source = 'followup' then raise exception 'مهام «مواعيد لم تُحجز» تنقفل من صفحتها'; end if;
  if t.series_id is not null then raise exception 'مهام الجدول الدوري تُوقف من جدولها'; end if;
  if not (t.created_by = auth.uid() or public.opd_has_perm('tasks_manage') or public.opd_kpi_is_admin()
          or public.opd_task_lead_of_(t.assignee) or public.opd_task_lead_of_(t.handed_by)) then
    raise exception 'الإلغاء لمنشئ المهمة أو مشرف الموظف';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
  select full_name into v_me from public.opd_appt_members where user_id = auth.uid();
  perform set_config('opd.task_handoff', '1', true); perform set_config('opd.series_sys', '1', true);
  update public.opd_tasks set status = 'done', cancelled_at = now(), cancelled_by = auth.uid(), cancel_reason = left(btrim(p_reason), 500),
    counts_in_eval = false, wait_reason = null, wait_note = null, wait_since = null, completed_by = auth.uid() where id = p_task;
  perform set_config('opd.task_handoff', '', true); perform set_config('opd.series_sys', '', true);
  insert into public.opd_task_comments (task_id, author, body) values (p_task, auth.uid(), 'ألغاها ' || coalesce(v_me, '—') || ': ' || left(btrim(p_reason), 500));
  insert into public.opd_audit_log (action, detail) values ('task_cancel', jsonb_build_object('task', p_task));
end $$;
revoke all on function public.opd_task_cancel(uuid, text) from public, anon;
grant execute on function public.opd_task_cancel(uuid, text) to authenticated;

-- تنبيه منشئ المهمة إذا ألغاها غيره (آخر 24 ساعة)
do $$ declare d text;
begin
  d := pg_get_functiondef('public.opd_my_ping'::regproc);
  if position('tcancel' in d) = 0 then
    d := replace(d, '  r := r || jsonb_build_object(''fu'',',
      '  r := r || jsonb_build_object(''tcancel'', (select count(*) from public.opd_tasks where created_by = uid and cancelled_by is distinct from uid and cancelled_at > now() - interval ''1 day'')); -- [2026-12-27]' || chr(10) ||
      '  r := r || jsonb_build_object(''fu'',');
    if position('tcancel' in d) = 0 then raise exception 'anchor not found'; end if;
    execute d;
  end if;
end $$;
