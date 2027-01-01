-- [2027-01-01] الشريط المتحرك (الشكل 7): migrations ticker_trial + ticker_per_group + ticker_cor_fix
alter table public.opd_ping_settings add column if not exists ticker_all boolean not null default false;

CREATE OR REPLACE FUNCTION public.opd_my_ticker()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  uid uuid := auth.uid();
  adm boolean := public.opd_kpi_is_admin();
  mem record;
  roles text[];
  w jsonb := '[]'::jsonb;
  n bigint;
  cs record;
begin
  select * into mem from public.opd_appt_members where user_id = uid and status = 'approved';
  if uid is null or mem.user_id is null then return null; end if;
  if not adm and not coalesce((select ticker_all from public.opd_ping_settings where id = 1), false) then return null; end if;

  roles := case mem.job_title
    when 'reception' then array['reception'] when 'scheduler' then array['scheduler','reception']
    when 'supervisor' then array['supervisor','reception','scheduler'] when 'trainee' then array['reception']
    when 'carelink' then array['carelink'] when 'pe_agent' then array['pe_agent'] when 'ops' then array['ops']
    when 'nurse' then array['nurse'] when 'doctor' then array['doctor']
    else array['support'] end;

  -- شغل الموظف نفسه
  select count(*) into n from public.opd_dist_assign where assignee = uid and closed_at is null;
  if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' طلبات خدمات إلكترونية عليك','h','eservices/'); end if;
  select count(*) into n from public.opd_fu_cases where assignee = uid and state in ('triage','decide') and not sample;
  if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' حالات متابعة عليك','h','follow-up/'); end if;
  if public.opd_has_perm('appt_booking_handle') then
    select count(*) into n from public.opd_appt_requests where status = 'pending' and kind <> 'rejected_referral';
    if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' طلبات حجز معلّقة','h','appointment-requests-v2/'); end if;
  end if;
  if public.opd_has_perm('rr_book') or public.opd_has_perm('clinic_book') then
    select count(*) into n from public.opd_appt_requests where kind = 'rejected_referral' and status in ('pending','processing');
    if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' تحويلات مرفوضة تنتظر حجز موعد إضافي','h',case when public.opd_has_perm('eservices') then 'eservices/' else 'extra-booking/' end); end if;
  end if;
  if public.opd_has_perm('eservices') then
    select count(*) into n from public.opd_fu_cases where state = 'book' and not sample;
    if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' مواعيد متابعة للحجز','h','eservices/'); end if;
  end if;
  if public.opd_has_perm('extref_coord') then
    select count(*) into n from public.opd_ext_referrals where status = 'new';
    if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' إحالات خارجية جديدة','h','ext-referrals/'); end if;
  end if;
  select count(*) into n from public.opd_cl_reverse where assignee = mem.full_name and followed_at is null;
  if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' حالات إحالة عكسية مسندة لك','h','carelink/'); end if;
  if public.opd_has_perm('cl_supervisor') then
    select count(*) into n from public.opd_cl_reverse where followed_at is null;
    if n > 0 then w := w || jsonb_build_object('k','team','n',0,'t',n||' حالات إحالة عكسية لم تُتابع في الفريق','h','carelink/'); end if;
  end if;
  if public.opd_has_perm('cor_view') then
    select greatest(s.leaves - coalesce(v.leaves, s.leaves), 0) into n from public.opd_cor_stats s left join public.opd_cor_seen v on v.user_id = uid where s.id = 1;
    if coalesce(n,0) > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' إجازات أطباء جديدة منذ آخر زيارة','h','doctor-leaves/'); end if;
    select count(*) into n from public.opd_sc_requests where auto_of is null and state not in ('done','rejected','withdrawn');
    if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' طلبات جداول قيد المعالجة','h','schedule-requests/'); end if;
  end if;
  if public.opd_pt_role() in ('head','staff') then
    select count(*) into n from public.opd_pt_requests where coalesce(status,'') = '';
    if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' طلبات معلّقة عند القسم','h','physio/'); end if;
  end if;
  select count(*) into n from public.opd_pe_cases where assigned_to = uid and status <> 'closed';
  if n > 0 then w := w || jsonb_build_object('k','work','n',n,'t',n||' بلاغات مفتوحة عليك','h','patient-experience/'); end if;
  -- المشرف ومن يسند مهاماً
  select count(*) into n from public.opd_tasks where (created_by = uid or handed_by = uid or owner = uid) and assignee is distinct from uid
    and coalesce(source_ref,'') not like 'ach-%' and ((status = 'new' and sla_start_due < now()) or (status = 'waiting' and wait_reason = 'busy'));
  if n > 0 then w := w || jsonb_build_object('k','team','n',n,'t',n||' مهام أسندتها وما بدأت','h','tasks/'); end if;
  -- أعداد المدير الخاصة: لا تُحسب لغيره
  if adm then
    select count(*) into n from public.opd_tasks t where coalesce(t.source_ref,'') not like 'ach-%' and public.opd_task_is_late_(t);
    if n > 0 then w := w || jsonb_build_object('k','admin','n',0,'t',n||' مهام متأخرة في المنصة','h','tasks/'); end if;
    select count(*) into n from public.opd_dist_assign where how = 'none' and closed_at is null and not seen;
    if n > 0 then w := w || jsonb_build_object('k','admin','n',n,'t',n||' طلبات بلا مسؤول','h','eservices/'); end if;
    select count(*) into n from public.opd_fu_cases where esc_level >= 3 and state in ('triage','decide') and not sample;
    if n > 0 then w := w || jsonb_build_object('k','admin','n',n,'t',n||' حالات متابعة متأخرة وصلت للتصعيد','h','follow-up/'); end if;
  end if;

  return jsonb_build_object(
    'admin', adm,
    'roles', to_jsonb(roles),
    'work', w,
    'new_tasks', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title) order by x.created_at desc), '[]'::jsonb)
      from (select t.id, t.title, t.created_at from public.opd_tasks t
            where t.assignee = uid and t.status = 'new' and coalesce(t.source_ref, '') not like 'ach-%'
            order by t.created_at desc limit 5) x),
    'late_n', (select count(*) from public.opd_tasks t
      where t.assignee = uid and coalesce(t.source_ref, '') not like 'ach-%' and public.opd_task_is_late_(t)),
    'late_top', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title)), '[]'::jsonb)
      from (select t.id, t.title from public.opd_tasks t
            where t.assignee = uid and coalesce(t.source_ref, '') not like 'ach-%' and public.opd_task_is_late_(t)
            order by t.due nulls last limit 3) x),
    'circulars', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title, 'at', x.created_at, 'unread', x.unread) order by x.unread desc, x.created_at desc), '[]'::jsonb)
      from (select c.id, c.title, c.created_at,
                   (c.created_by is distinct from uid and not exists (select 1 from public.opd_circular_reads r where r.circular_id = c.id and r.user_id = uid)) as unread
            from public.opd_circulars c
            where c.active and (c.expires_on is null or c.expires_on >= (now() at time zone 'Asia/Riyadh')::date)
              and public.opd_circ_for_me(c)
              and (c.created_at >= now() - interval '7 days'
                   or (c.created_by is distinct from uid and not exists (select 1 from public.opd_circular_reads r where r.circular_id = c.id and r.user_id = uid)))
            order by c.created_at desc limit 6) x)
  );
end $function$
;
revoke all on function public.opd_my_ticker() from public, anon;
grant execute on function public.opd_my_ticker() to authenticated;
