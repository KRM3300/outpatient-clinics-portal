-- [2026-12-26] قاعدة توزيع مهمة الاتصال بعد تقديم المواعيد (قرار المدير): أول شخص متاح في يوم العمل
--   1) المشرف الصباحي  2) بديله  (الاثنان من opd_shift_rules فترة A، ولازم يكونون في جدول الدوام وبدون إجازة)
--   3) then_user (كير لينك)  4) last_user. الاثنان من جدول الإعدادات تحت.
-- إذا اعتُمدت إجازة للشخص والمهمة مفتوحة تنتقل للي بعده (كل 15 دقيقة مع shiftwatch).
create table if not exists public.opd_call_rule (id int primary key default 1 check (id = 1), then_user uuid not null, last_user uuid not null);
alter table public.opd_call_rule enable row level security;
revoke all on public.opd_call_rule from anon, authenticated;
insert into public.opd_call_rule (id, then_user, last_user)
select 1, (select user_id from public.opd_appt_members where status = 'approved' and full_name = 'طيف سعود الحربي'),
          (select assignee from public.opd_ovd_task_settings where id = 1)
on conflict (id) do nothing;

-- أقرب يوم عمل: اليوم نفسه إذا كان الأحد إلى الخميس قبل 3:30 م، وإلا يوم العمل التالي
create or replace function public.opd_next_workday(p timestamptz default now()) returns date
language sql stable set search_path to '' as $$
  select d::date from generate_series(((p at time zone 'Asia/Riyadh') + interval '8 hours 30 minutes')::date, ((p at time zone 'Asia/Riyadh')::date + 7), interval '1 day') d
  where extract(dow from d) <= 4 order by d limit 1 $$;

create or replace function public.opd_call_pick(p_day date) returns uuid
language sql stable security definer set search_path to '' as $$
  with r as (select supervisor, backup from public.opd_shift_rules where shift = 'A'),
  here as (select user_id from public.opd_dist_present(p_day, 'P1') union select user_id from public.opd_dist_present(p_day, 'P2')),
  c as (
    select 1 o, supervisor u from r where supervisor in (select user_id from here)
    union all select 2, backup from r where backup in (select user_id from here)
    union all select 3, then_user from public.opd_call_rule where id = 1 and not public.opd_shift_on_leave(then_user, p_day)
    union all select 4, last_user from public.opd_call_rule where id = 1)
  select u from c where u is not null order by o limit 1 $$;

-- إنشاء مهمة الاتصال لدفعة (المرجع يبدأ بـ advance-)، بدون بيانات مرضى
create or replace function public.opd_call_task(p_title text, p_details text, p_ref text) returns uuid
language plpgsql security definer set search_path to '' as $$
declare d date := public.opd_next_workday(); t uuid;
begin
  if p_ref not like 'advance-%' then raise exception 'ref'; end if;
  select id into t from public.opd_tasks where source_ref = p_ref; if t is not null then return t; end if;
  insert into public.opd_tasks (title, details, priority, status, assignee, created_by, due, source, source_ref)
  values (p_title, p_details, 'high', 'new', public.opd_call_pick(d), (select creator from public.opd_ovd_task_settings where id = 1), d, 'other', p_ref)
  returning id into t;
  return t;
end $$;

create or replace function public.opd_call_reassign() returns int
language plpgsql security definer set search_path to '' as $$
declare r record; d date; u uuid; n int := 0; today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  for r in select id, assignee, due from public.opd_tasks where source_ref like 'advance-%' and status <> 'done' loop
    d := greatest(r.due, today);
    if extract(dow from d) > 4 or not public.opd_shift_on_leave(r.assignee, d) then continue; end if;
    u := public.opd_call_pick(d);
    if u is null or u = r.assignee then continue; end if;
    update public.opd_tasks set assignee = u where id = r.id;
    insert into public.opd_task_comments (task_id, author, body)
    values (r.id, (select creator from public.opd_ovd_task_settings where id = 1), 'انتقلت المهمة لأن المكلّف في إجازة.');
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.opd_next_workday(timestamptz), public.opd_call_pick(date), public.opd_call_task(text, text, text), public.opd_call_reassign() from public, anon, authenticated;
grant execute on function public.opd_call_reassign() to service_role;

-- opd_adv_sync (docs/advanced-requests.sql) تستدعي opd_call_reassign في أولها
do $$
declare d text := pg_get_functiondef('public.opd_adv_sync(jsonb,jsonb)'::regprocedure);
begin
  if position('opd_call_reassign' in d) = 0 then
    execute replace(d, 'select creator into mgr', 'perform public.opd_call_reassign();
  select creator into mgr');
  end if;
end $$;
