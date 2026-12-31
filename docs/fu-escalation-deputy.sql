-- [2026-12-31] قرار خالد: تصعيد «مواعيد لم تُحجز»: طيف (cl_supervisor) ← عايد (deputy) ← محمد الوقيت (manager) ← تنبيه المدير
alter table public.opd_fu_contacts drop constraint opd_fu_contacts_role_check;
alter table public.opd_fu_contacts add constraint opd_fu_contacts_role_check check (role = any (array['decider','cl_supervisor','deputy','manager']));
insert into public.opd_fu_contacts (role, name, phone) values ('deputy', 'عايد سعدي صيفي الحربي', '') on conflict (role) do nothing;
insert into public.opd_fu_posts (role, user_id, active) values ('deputy', 'eb938e5d-544e-4ec9-b302-360a6414d1fa', true) on conflict (role, user_id) do update set active = true;

CREATE OR REPLACE FUNCTION public.opd_fu_ok(p text)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  select public.opd_kpi_is_admin() or ((select live from public.opd_fu_settings where id = 1) and case p
    when 'fu_decide' then public.opd_fu_is('cl_supervisor') or public.opd_fu_is('deputy') or public.opd_fu_is('manager')
    when 'fu_triage' then public.opd_fu_is('cl_supervisor') or public.opd_fu_is('deputy') or public.opd_fu_is('manager')
    when 'fu_follow' then public.opd_fu_is('cl_supervisor') or public.opd_fu_is('deputy') or public.opd_fu_is('manager')
    else public.opd_has_perm('eservices') or public.opd_fu_is('cl_supervisor') end)
$function$;

CREATE OR REPLACE FUNCTION public.opd_fu_escalate()
 RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date; r record; dep uuid; dname text; mgr uuid; mname text; k int := 0;
begin
  select * into s from public.opd_fu_settings where id = 1;
  if not s.live or coalesce(s.step_hours,0) <= 0 then return 0; end if;
  select p.user_id, m.full_name into dep, dname from public.opd_fu_posts p join public.opd_appt_members m on m.user_id = p.user_id and m.status = 'approved' where p.role = 'deputy' and p.active limit 1;
  select p.user_id, m.full_name into mgr, mname from public.opd_fu_posts p join public.opd_appt_members m on m.user_id = p.user_id and m.status = 'approved' where p.role = 'manager' and p.active limit 1;
  for r in select c.id, c.assignee, c.esc_level,
                  floor(public.opd_fu_hours(greatest(c.stage_at, c.show_on::timestamp at time zone 'Asia/Riyadh'), now()) / s.step_hours)::int lv
           from public.opd_fu_cases c where c.state in ('triage','decide') and not c.sample and c.show_on <= t loop
    if r.lv >= 1 and r.esc_level < 1 then
      if dep is not null and (r.assignee is null or r.assignee in (select user_id from public.opd_fu_posts where role = 'cl_supervisor')) then
        update public.opd_fu_cases set assignee = dep, esc_level = 1 where id = r.id;
        insert into public.opd_fu_events (case_id, action, note) values (r.id, 'تصعيد: مضى ' || s.step_hours || ' ساعة بدون اعتماد', 'تحولت إلى ' || dname);
      else
        update public.opd_fu_cases set esc_level = 1 where id = r.id;
      end if;
      k := k + 1;
    end if;
    if r.lv >= 2 and greatest(r.esc_level, 1) < 2 then
      if mgr is not null and (r.assignee is null or r.assignee in (select user_id from public.opd_fu_posts where role in ('cl_supervisor','deputy'))) then
        update public.opd_fu_cases set assignee = mgr, esc_level = 2 where id = r.id;
        insert into public.opd_fu_events (case_id, action, note) values (r.id, 'تصعيد: مضى ' || (2 * s.step_hours) || ' ساعة بدون اعتماد', 'تحولت إلى ' || mname);
      else
        update public.opd_fu_cases set esc_level = 2 where id = r.id;
      end if;
      k := k + 1;
    end if;
    if r.lv >= 3 and greatest(r.esc_level, 2) < 3 then
      update public.opd_fu_cases set esc_level = 3 where id = r.id;
      insert into public.opd_fu_events (case_id, action) values (r.id, 'تصعيد للمدير: مضى ' || (3 * s.step_hours) || ' ساعة بدون اعتماد');
      k := k + 1;
    end if;
  end loop;
  return k;
exception when others then
  insert into public.opd_audit_log (action, detail) values ('fu_escalate_error', jsonb_build_object('err', sqlerrm));
  return -1;
end $function$;

CREATE OR REPLACE FUNCTION public.opd_fu_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date;
begin
  if not public.opd_fu_any() then raise exception 'Not authorized'; end if;
  select * into s from public.opd_fu_settings where id = 1;
  return jsonb_build_object(
    'me', jsonb_build_object('admin', public.opd_kpi_is_admin(), 'triage', public.opd_fu_ok('fu_triage'), 'decide', public.opd_fu_ok('fu_triage'), 'book', public.opd_fu_ok('fu_book'),
      'post', case when public.opd_fu_is('cl_supervisor') then 'cl_supervisor' when public.opd_fu_is('deputy') then 'deputy' when public.opd_fu_is('manager') then 'manager' end),
    'settings', to_jsonb(s), 'decider_on_leave', false,
    'contacts', (select jsonb_agg(jsonb_build_object('role', c.role, 'users', public.opd_fu_names(c.role), 'leave_from', c.leave_from, 'leave_to', c.leave_to)) from public.opd_fu_contacts c),
    'cases', (select coalesce(jsonb_agg(to_jsonb(c) - 'claimed_by' - 'created_by' - 'assignee' || jsonb_build_object(
        'waiting', c.show_on > t, 'claimer', m.full_name, 'assignee_name', (select am.full_name from public.opd_appt_members am where am.user_id = c.assignee), 'assigned_me', coalesce(c.assignee = auth.uid(), false), 'mine', coalesce(c.claimed_by = auth.uid(), false),
        'hours', round(h.v), 'level', case when c.state in ('done','closed') or c.show_on > t then 0 else least(3, c.esc_level) end,
        'events', (select coalesce(jsonb_agg(jsonb_build_object('at', e.at, 'action', e.action, 'note', e.note, 'by', em.full_name) order by e.id), '[]'::jsonb)
                   from public.opd_fu_events e left join public.opd_appt_members em on em.user_id = e.actor where e.case_id = c.id)
      ) order by h.v desc, c.id), '[]'::jsonb)
      from public.opd_fu_cases c left join public.opd_appt_members m on m.user_id = c.claimed_by
      cross join lateral (select public.opd_fu_hours_of(c) v) h
      where (c.state not in ('done','closed') or c.closed_at > now() - interval '90 days') and (not c.sample or not s.live)));
end $function$;
CREATE OR REPLACE FUNCTION public.opd_fu_alerts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date; tr boolean; lv int; r jsonb;
begin
  -- بطاقة «مواعيد لم تُحجز» للمدير ومنصبي كير لينك فقط؛ الحجز صار من صفحة الخدمات الإلكترونية
  if not (public.opd_kpi_is_admin() or public.opd_fu_is('cl_supervisor') or public.opd_fu_is('deputy') or public.opd_fu_is('manager')) then return jsonb_build_object('access', false, 'n', 0); end if;
  select * into s from public.opd_fu_settings where id = 1;
  tr := (s.live or public.opd_kpi_is_admin()) and (public.opd_fu_is('cl_supervisor') or public.opd_fu_is('deputy') or public.opd_fu_is('manager'));
  lv := least(case when public.opd_fu_is('deputy') then 1 else 9 end, case when public.opd_fu_is('manager') then 2 else 9 end, case when public.opd_kpi_is_admin() then 3 else 9 end);
  select jsonb_build_object('access', true, 'n', count(*) filter (where a or e), 'triage', count(*) filter (where a), 'decide', 0, 'book', 0, 'late', count(*) filter (where e), 'last', max(x.id))
  into r from (select c.id, tr and c.state in ('triage','decide') and (c.assignee = auth.uid() or c.assignee is null or public.opd_kpi_is_admin()) a, c.state in ('triage','decide') and c.esc_level >= lv e
    from public.opd_fu_cases c where c.state not in ('done','closed') and c.show_on <= t and not c.sample) x;
  return r;
end $function$;

-- تنبيه المدير صار بعد المرحلة الثالثة
do $do$ declare d text; begin
  select pg_get_functiondef('public.opd_my_ping'::regproc) into d;
  if position('where esc_level >= 2 and state' in d) = 0 then raise exception 'opd_my_ping: النص المتوقع غير موجود'; end if;
  execute replace(d, 'where esc_level >= 2 and state', 'where esc_level >= 3 and state');
end $do$;
