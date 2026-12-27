-- [2026-12-27] التنبيه وقت الدوام فقط: ما يطلع للموظف في إجازته المعتمدة، ولا برا فترته في التوزيع.
-- الفترات (قرار المدير): الأولى 7:30–11:00، الثانية 11:30–15:00، الثالثة 15:30–19:00.
-- مناوب الليل: من 19:00 إلى 7:30، والجمعة والسبت كاملة. المدير والمشرف والمستثنون من الدور وغير موظفي العيادات (كير لينك وغيرهم): الإجازة فقط.
-- إذا كان «ساكت» ترجع opd_my_ping فاضي، والمتصفح يقارن بآخر أعداد قبل السكوت، فيطلع التنبيه أول ما يدخل فترته.
create or replace function public.opd_ping_quiet_(p_uid uuid)
returns boolean language plpgsql stable security definer set search_path to '' as $$
declare m public.opd_appt_members; s public.opd_dist_settings; now_l timestamp := now() at time zone 'Asia/Riyadh';
  d date := (now() at time zone 'Asia/Riyadh')::date; t time := (now() at time zone 'Asia/Riyadh')::time;
  dow int := extract(isodow from (now() at time zone 'Asia/Riyadh')); p text;
begin
  select * into m from public.opd_appt_members where user_id = p_uid;
  if m.user_id is null or m.role = 'admin' then return false; end if;
  -- إجازة معتمدة اليوم
  if exists (select 1 from public.opd_team tm join public.opd_team_leaves l on l.staff_id = tm.id
             where tm.active and tm.employee_no is not null and m.employee_no is not null
               and public.opd_team_norm(tm.employee_no) = public.opd_team_norm(m.employee_no)
               and l.status = 'approved' and d between l.start_date and l.end_date) then return true; end if;
  if public.opd_circ_group(m.job_title) <> 'opd' or m.job_title in ('supervisor', 'opd_director') then return false; end if;
  select * into s from public.opd_dist_settings where id = 1;
  if s.night_user = p_uid then
    return not (dow in (5, 6) or t >= time '19:00' or t < time '07:30');
  end if;
  if p_uid = any (coalesce(s.excluded, '{}')) then return false; end if;
  if dow in (5, 6) then return true; end if;
  p := case when t >= time '07:30' and t < time '11:00' then 'P1'
            when t >= time '11:30' and t < time '15:00' then 'P2'
            when t >= time '15:30' and t < time '19:00' then 'P3' end;
  if p is null then return true; end if;
  return not exists (select 1 from public.opd_dist_plan(d, p) x where x.user_id = p_uid);
end $$;
revoke all on function public.opd_ping_quiet_(uuid) from public, anon, authenticated;

-- opd_my_ping بعد التعديل
CREATE OR REPLACE FUNCTION public.opd_my_ping()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid := auth.uid(); r jsonb := '{}'::jsonb;
begin
  if uid is null or not exists (select 1 from public.opd_appt_members where user_id = uid and status = 'approved') then return null; end if;
  if public.opd_ping_quiet_(uid) then return null; end if; -- [2026-12-27] إجازة أو برا الفترة
  if not public.opd_kpi_is_admin() and not (select all_users from public.opd_ping_settings where id = 1) then
    if public.opd_has_perm('cor_alert') and public.opd_has_perm('cor_view') then return public.opd_cor_ping_(); end if;
    return null;
  end if;
  r := r || jsonb_build_object('tasks', (select count(*) from public.opd_tasks where assignee = uid and status <> 'done'));
  -- [2026-12-26] للمشرف: مهام أسندها أو حوّلها وما بدأت، أو الموظف «مشغول»
  r := r || jsonb_build_object('tstuck', (select count(*) from public.opd_tasks where (created_by = uid or handed_by = uid or owner = uid) and assignee is distinct from uid
                                            and ((status = 'new' and sla_start_due < now()) or (status = 'waiting' and wait_reason = 'busy'))));
  r := r || jsonb_build_object('tcancel', (select count(*) from public.opd_tasks where created_by = uid and cancelled_by is distinct from uid and cancelled_at > now() - interval '1 day')); -- [2026-12-27]
  r := r || jsonb_build_object('fu', (select count(*) from public.opd_fu_cases where assignee = uid and state in ('triage','decide') and not sample));
  r := r || jsonb_build_object('dist', (select count(*) from public.opd_dist_assign where assignee = uid and assigned_at >= ((now() at time zone 'Asia/Riyadh')::date::timestamp at time zone 'Asia/Riyadh'))); -- [2026-12-27] طلبات انحطت عليه اليوم
  if public.opd_has_perm('eservices') then
    r := r || jsonb_build_object('fubook', (select count(*) from public.opd_fu_cases where state = 'book' and not sample));
  end if;
  if public.opd_kpi_is_admin() then
    r := r || jsonb_build_object('fulate', (select count(*) from public.opd_fu_cases where esc_level >= 2 and state in ('triage','decide') and not sample));
    r := r || jsonb_build_object('distnone', (select count(*) from public.opd_dist_assign where how = 'none' and closed_at is null and not seen));
    r := r || jsonb_build_object('tlate', (select count(*) from public.opd_tasks t where public.opd_task_is_late_(t)));
  end if;
  if public.opd_has_perm('appt_booking_handle') then
    r := r || jsonb_build_object('booking', (select count(*) from public.opd_appt_requests where status = 'pending' and kind <> 'rejected_referral'));
  end if;
  if public.opd_has_perm('rr_book') then
    r := r || jsonb_build_object('rr', (select count(*) from public.opd_appt_requests where kind = 'rejected_referral' and status in ('pending','processing')));
  end if;
  if public.opd_has_perm('extref_coord') then
    r := r || jsonb_build_object('extref', (select count(*) from public.opd_ext_referrals where status = 'new'));
  end if;
  if public.opd_has_perm('cor_alert') and public.opd_has_perm('cor_view') then r := r || public.opd_cor_ping_(); end if;
  return r;
end $function$;
