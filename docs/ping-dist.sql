-- [2026-12-27] تنبيه «طلب جديد عليك»: مفتاح dist في opd_my_ping
CREATE OR REPLACE FUNCTION public.opd_my_ping()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid := auth.uid(); r jsonb := '{}'::jsonb;
begin
  if uid is null or not exists (select 1 from public.opd_appt_members where user_id = uid and status = 'approved') then return null; end if;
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
  r := r || jsonb_build_object('dist', (select count(*) from public.opd_dist_assign where assignee = uid and assigned_at >= ((now() at time zone 'Asia/Riyadh')::date::timestamp at time zone 'Asia/Riyadh'))); -- [2026-12-27] طلبات انحطت عليه اليوم (العدد يزيد مع كل طلب جديد حتى لو انقفل غيره)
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
