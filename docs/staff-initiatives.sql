-- [2026-12-29] «مبادرات تحسين العيادات» للموظفين (قرار خالد):
-- كل موظف معتمد (ومعهم كير لينك) يرفع مبادرة، ويرى تفاصيل مبادراته فقط، ويرى الأعداد العامة، ولكل زميل كم رفع وكم قُبل
-- (استثناء بقرار خالد من قانون تقارير الموظفين، مثل «الإنتاجية»). سجل مبادرات المدير (opd_improvements) للمدير فقط.
-- الاعتماد للمدير، والمقبولة تُنشئ مساهمة «مبادرة تحسين» معتمدة في opd_perf_contrib لمن في فريق العيادات (+0.25 للتطوير، نفس القاعدة).
create table if not exists public.opd_imp_requests (
  id bigserial primary key,
  title text not null check (char_length(title) between 3 and 300),
  problem text check (char_length(problem) <= 2000),
  solution text check (char_length(solution) <= 2000),
  event_date date not null default ((now() at time zone 'Asia/Riyadh')::date),
  participants uuid[] not null default '{}' check (cardinality(participants) <= 3),
  submitted_by uuid not null default auth.uid(),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  decided_at timestamptz, decided_by uuid, decision_note text check (char_length(decision_note) <= 500),
  contrib_id uuid,
  created_at timestamptz not null default now()
);
alter table public.opd_imp_requests enable row level security;
create index if not exists opd_imp_requests_by on public.opd_imp_requests (submitted_by);
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'opd_audit_row' and tgrelid = 'public.opd_imp_requests'::regclass) then
    create trigger opd_audit_row after insert or update or delete on public.opd_imp_requests for each row execute function public.opd_audit_row_trg('full');
  end if;
end $$;

create or replace function public.opd_imp_name_(p uuid) returns text language sql stable security definer set search_path to ''
as $$ select coalesce(nullif(btrim(full_name), ''), 'موظف') from public.opd_appt_members where user_id = p $$;
revoke all on function public.opd_imp_name_(uuid) from public, anon, authenticated;

-- قائمة الموظفين لاختيار المشاركين (الأسماء فقط)
create or replace function public.opd_imp_people() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when public.opd_is_approved() then coalesce(jsonb_agg(jsonb_build_object('id', user_id, 'name', btrim(full_name)) order by btrim(full_name)), '[]'::jsonb) end
  from public.opd_appt_members where status = 'approved' and role <> 'admin' and coalesce(btrim(full_name), '') <> '';
$$;

create or replace function public.opd_imp_submit(p jsonb) returns bigint language plpgsql security definer set search_path to ''
as $$
declare v_id bigint; parts uuid[]; t text := btrim(coalesce(p->>'title', ''));
begin
  if not public.opd_is_approved() then raise exception 'غير مصرح'; end if;
  if char_length(t) < 3 then raise exception 'اكتب عنوان المبادرة'; end if;
  if char_length(btrim(coalesce(p->>'problem', ''))) < 3 or char_length(btrim(coalesce(p->>'solution', ''))) < 3 then raise exception 'اكتب المشكلة والحل'; end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into parts from jsonb_array_elements_text(coalesce(p->'participants', '[]'::jsonb)) x where x::uuid <> auth.uid();
  if cardinality(parts) > 3 then raise exception 'اختر 3 مشاركين على الأكثر'; end if;
  if exists (select 1 from unnest(parts) u where not exists (select 1 from public.opd_appt_members m where m.user_id = u and m.status = 'approved')) then raise exception 'مشارك غير موجود'; end if;
  insert into public.opd_imp_requests (title, problem, solution, event_date, participants, submitted_by)
  values (left(t, 300), left(btrim(p->>'problem'), 2000), left(btrim(p->>'solution'), 2000),
          coalesce(nullif(p->>'event_date', '')::date, (now() at time zone 'Asia/Riyadh')::date), parts, auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- مبادراتي (التي رفعتها أو أنا مشارك فيها)
create or replace function public.opd_imp_mine() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when public.opd_is_approved() then coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title, 'problem', r.problem, 'solution', r.solution,
    'date', r.event_date, 'status', r.status, 'note', r.decision_note, 'mine', r.submitted_by = auth.uid(), 'by', public.opd_imp_name_(r.submitted_by),
    'participants', (select coalesce(jsonb_agg(public.opd_imp_name_(u)), '[]'::jsonb) from unnest(r.participants) u)) order by r.created_at desc), '[]'::jsonb) end
  from public.opd_imp_requests r where r.submitted_by = auth.uid() or auth.uid() = any (r.participants);
$$;

-- الأعداد العامة ولكل زميل: كم رفع وكم قُبل (بدون تفاصيل)
create or replace function public.opd_imp_board() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when public.opd_is_approved() then jsonb_build_object(
    'total', (select count(*) from public.opd_imp_requests),
    'approved', (select count(*) from public.opd_imp_requests where status = 'approved'),
    'pending', (select count(*) from public.opd_imp_requests where status = 'pending'),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('name', n, 'submitted', s, 'approved', a) order by a desc, s desc, n), '[]'::jsonb) from (
      select public.opd_imp_name_(submitted_by) n, count(*) s, count(*) filter (where status = 'approved') a from public.opd_imp_requests group by submitted_by) x)) end;
$$;

-- المدير: كل المبادرات بتفاصيلها
create or replace function public.opd_imp_admin_list() returns jsonb language plpgsql stable security definer set search_path to ''
as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title, 'problem', r.problem, 'solution', r.solution, 'date', r.event_date, 'status', r.status,
    'note', r.decision_note, 'by', public.opd_imp_name_(r.submitted_by), 'at', r.created_at,
    'participants', (select coalesce(jsonb_agg(public.opd_imp_name_(u)), '[]'::jsonb) from unnest(r.participants) u)) order by (r.status = 'pending') desc, r.created_at desc), '[]'::jsonb)
    from public.opd_imp_requests r);
end $$;

-- المدير: اعتماد أو رفض. المعتمدة تُحسب في التقييم لمن في فريق العيادات (opd_team) من الرافع والمشاركين
create or replace function public.opd_imp_decide(p_id bigint, p_status text, p_note text default null) returns jsonb language plpgsql security definer set search_path to ''
as $$
declare r public.opd_imp_requests; team uuid[]; cid uuid;
begin
  if not public.opd_kpi_is_admin() then raise exception 'غير مصرح'; end if;
  if p_status not in ('approved', 'rejected', 'pending') then raise exception 'حالة غير صحيحة'; end if;
  select * into r from public.opd_imp_requests where id = p_id for update;
  if not found then raise exception 'المبادرة غير موجودة'; end if;
  if p_status = 'approved' then
    select coalesce(array_agg(distinct t.id), '{}') into team from public.opd_team t join public.opd_appt_members m
      on (t.user_id = m.user_id or (t.employee_no is not null and m.employee_no is not null and public.opd_team_norm(t.employee_no) = public.opd_team_norm(m.employee_no)))
      where t.active and m.user_id = any (array_append(r.participants, r.submitted_by));
    if r.contrib_id is not null then
      update public.opd_perf_contrib set status = 'approved', decided_at = now() where id = r.contrib_id; cid := r.contrib_id;
    elsif cardinality(team) between 1 and 3 then
      insert into public.opd_perf_contrib (ctype, title, problem, solution, event_date, participants, submitted_by, submitter_name, status, decided_at, source)
      values ('initiative', r.title, r.problem, r.solution, r.event_date, team, r.submitted_by, public.opd_imp_name_(r.submitted_by), 'approved', now(), 'portal')
      returning id into cid;
    elsif cardinality(team) > 3 then
      insert into public.opd_perf_contrib (ctype, title, problem, solution, event_date, participants, submitted_by, submitter_name, status, decided_at, source)
      values ('initiative', r.title, r.problem, r.solution, r.event_date, team[1:3], r.submitted_by, public.opd_imp_name_(r.submitted_by), 'approved', now(), 'portal')
      returning id into cid;
    end if;
  elsif r.contrib_id is not null then
    update public.opd_perf_contrib set status = case when p_status = 'rejected' then 'rejected' else 'pending' end, decided_at = case when p_status = 'pending' then null else now() end where id = r.contrib_id;
    cid := r.contrib_id;
  end if;
  update public.opd_imp_requests set status = p_status, decided_at = case when p_status = 'pending' then null else now() end, decided_by = auth.uid(),
    decision_note = nullif(left(btrim(coalesce(p_note, '')), 500), ''), contrib_id = cid where id = p_id;
  return jsonb_build_object('status', p_status, 'counted', cid is not null);
end $$;

revoke all on function public.opd_imp_people(), public.opd_imp_submit(jsonb), public.opd_imp_mine(), public.opd_imp_board(), public.opd_imp_admin_list(), public.opd_imp_decide(bigint, text, text) from public, anon;
grant execute on function public.opd_imp_people(), public.opd_imp_submit(jsonb), public.opd_imp_mine(), public.opd_imp_board(), public.opd_imp_admin_list(), public.opd_imp_decide(bigint, text, text) to authenticated;

-- سجل مبادرات المدير: للمدير فقط (كان أيضاً لصلاحية imp_view)
alter policy imp_read on public.opd_improvements using (public.opd_kpi_is_admin());
