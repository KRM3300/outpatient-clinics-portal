-- [2026-12-28] قرار المدير: التوزيع ما يعطي أحد برا فترته، والعيون والبصريات لموظفي العيون في الجدول.
-- 1) العيون والبصريات: لموظف دوره «eye» في جدول الموظفين وموجود في الفترة (اليوم: العليان صباحاً ومشعل مساءً، ومن يُضاف للتغطية).
-- 2) باقي العيادات: لموظف في خطة الفترة عنده صلاحية العيادة (كما كان)، وانشال البحث عن أي موجود برا الخطة.
-- 3) إذا ما فيه أحد: قبل الساعة 3 العصر لمشرف الفترة من الجدول (الصباحية: مشرف A، والثانية: مشرف B ثم A)، وبعد 3 لمناوب المساء (night_user).
create or replace function public.opd_dist_eye_(p_clinic text) returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_clinic, '') ~ '(عيون|بصريات)'
$$;

create or replace function public.opd_dist_roster_role_(p_day date, p_period text, p_role text, p_shifts text[] default null)
 returns table(user_id uuid, name text, shift text)
 language sql stable security definer set search_path to ''
as $function$
  select distinct on (m.user_id) m.user_id, t.name, r.shift
  from public.opd_team_roster r
  join public.opd_team t on t.id = r.staff_id
  join public.opd_appt_members m on m.employee_no = t.employee_no and m.status = 'approved'
  where t.employee_no is not null and r.role = p_role
    and r.shift = any (coalesce(p_shifts, case p_period when 'P1' then array['A'] when 'P2' then array['A','B'] when 'P3' then array['B','C'] else array[]::text[] end))
    and p_day >= r.valid_from and (r.valid_to is null or p_day <= r.valid_to)
    and case when r.one_day then p_day = r.valid_from
             else (r.weekday is null and extract(dow from p_day) <= 4) or extract(dow from p_day) = r.weekday end
    and not exists (select 1 from public.opd_team_leaves l where l.staff_id = t.id and l.status = 'approved' and p_day between l.start_date and l.end_date)
  order by m.user_id
$function$;

create or replace function public.opd_dist_pick(p_grp text, p_clinic text, p_day date, p_period text, OUT assignee uuid, OUT how text)
 returns record language plpgsql stable security definer set search_path to ''
as $function$
declare s public.opd_dist_settings; v_hour int := extract(hour from (now() at time zone 'Asia/Riyadh'));
begin
  select * into s from public.opd_dist_settings where id = 1;
  if p_period = 'N' then assignee := s.night_user; how := 'night'; return; end if;
  if public.opd_dist_eye_(p_clinic) then
    -- العيون والبصريات: موظفو العيون في الجدول فقط
    select e.user_id into assignee from public.opd_dist_roster_role_(p_day, p_period, 'eye') e
    order by (select count(*) from public.opd_dist_assign a where a.assignee = e.user_id and a.closed_at is null), e.name limit 1;
    if assignee is not null then how := 'holder'; return; end if;
  else
    select p.user_id into assignee from public.opd_dist_plan(p_day, p_period) p
    where p.grp = p_grp and public.opd_dist_can(p.user_id, p_clinic)
    order by (select count(*) from public.opd_dist_assign a where a.assignee = p.user_id and a.day = p_day and a.period = p_period), p.name
    limit 1;
    if assignee is not null then how := 'holder'; return; end if;
    select p.user_id into assignee from public.opd_dist_plan(p_day, p_period) p
    where public.opd_dist_can(p.user_id, p_clinic)
    order by (select count(*) from public.opd_dist_assign a where a.assignee = p.user_id and a.day = p_day and a.period = p_period), p.name
    limit 1;
    if assignee is not null then how := 'perm'; return; end if;
  end if;
  -- ما فيه أحد في الفترة: قبل 3 العصر مشرف الفترة، وبعدها مناوب المساء
  if v_hour < 15 then
    select x.user_id into assignee from public.opd_dist_roster_role_(p_day, p_period, 'supervisor',
      case p_period when 'P1' then array['A'] else array['B'] end) x order by x.name limit 1;
    if assignee is null then
      select x.user_id into assignee from public.opd_dist_roster_role_(p_day, p_period, 'supervisor') x order by x.shift, x.name limit 1;
    end if;
    if assignee is not null then how := 'sup'; return; end if;
  elsif s.night_user is not null then
    assignee := s.night_user; how := 'night'; return;
  end if;
  assignee := s.fallback_user; how := 'none';
end $function$;

-- 4) الترحيل: العيون والبصريات تمر على نفس قاعدة الاختيار (موظفو العيون ثم المشرف/المناوب)
do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.opd_dist_roll_run(timestamptz)'::regprocedure);
  n := replace(d, $q$    v_how := 'roll';$q$, $q$    if public.opd_dist_eye_(r.clinic) then v_to := null; end if;
    v_how := 'roll';$q$);
  if n = d then raise exception 'roll_run: النص المتوقع غير موجود'; end if;
  execute n;
end $$;
