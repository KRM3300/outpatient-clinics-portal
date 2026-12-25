-- توزيع الطلبات بالدور وصلاحيات العيادات (25 ديسمبر 2026، التشغيل من 27 ديسمبر)
-- الفترات: 7:30–11:30 (P1، الشفت A)، 11:30–3:30 (P2، الشفتان A وB)، 3:30–7:30 (P3، الشفتان B وC).
-- الطلب اللي يوصل في آخر 30 دقيقة من فترة ينحسب على اللي بعدها. الليل (7:30 م – 7 ص) والجمعة والسبت: مناوب الليل.
-- المجموعات: G1 التجديد، G2 التعديل وحجز موعد جديد، G3 الاستعلام والإثبات والإلغاء وتحديث الجوال،
--            G4 بلاغات تجربة المريض وإعادة الجدولة، G5 الرسائل (آخر 30 دقيقة من الفترة).
-- صلاحيات العيادات: موظف بدون أي سطر = كل العيادات ما عدا المقيّدة (العيون). موظف له أسطر = هذي العيادات فقط.

create table if not exists public.opd_clinic_perms (
  user_id uuid not null,
  clinic text not null,
  updated_at timestamptz not null default now(),
  updated_by text,
  primary key (user_id, clinic)
);
create table if not exists public.opd_clinic_restricted (clinic text primary key, note text);
create table if not exists public.opd_dist_settings (
  id int primary key default 1 check (id = 1),
  active_from date not null default date '2026-12-27',
  excluded uuid[] not null default '{}',
  night_user uuid,
  fallback_user uuid,
  updated_at timestamptz not null default now()
);
create table if not exists public.opd_dist_assign (
  source text not null,          -- es | pe | fu
  ref text not null,
  grp text not null,             -- G1..G4
  service text,
  clinic text,
  arrived_at timestamptz,
  day date not null,
  period text not null,          -- P1 P2 P3 N
  assignee uuid,
  how text not null,             -- holder | perm | other | night | none
  assigned_at timestamptz not null default now(),
  closed_at timestamptz,
  seen boolean not null default false,
  primary key (source, ref)
);
create index if not exists opd_dist_assign_day on public.opd_dist_assign (day, period);
create index if not exists opd_dist_assign_user on public.opd_dist_assign (assignee) where closed_at is null;
create table if not exists public.opd_dist_msgs (
  key text primary key,
  service text,
  ready_at timestamptz,
  sent_at timestamptz,
  status text,
  sender text,
  day date,
  period text,
  holder uuid,
  due_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.opd_clinic_perms enable row level security;
alter table public.opd_clinic_restricted enable row level security;
alter table public.opd_dist_settings enable row level security;
alter table public.opd_dist_assign enable row level security;
alter table public.opd_dist_msgs enable row level security;
revoke all on public.opd_clinic_perms, public.opd_clinic_restricted, public.opd_dist_settings, public.opd_dist_assign, public.opd_dist_msgs from anon, authenticated;
grant select, insert, update, delete on public.opd_clinic_perms, public.opd_clinic_restricted, public.opd_dist_settings, public.opd_dist_assign, public.opd_dist_msgs to service_role;

insert into public.opd_clinic_restricted (clinic, note) values ('العيون', 'مركز العيون') on conflict do nothing;
insert into public.opd_dist_settings (id, active_from, excluded, night_user, fallback_user)
values (1, date '2026-12-27',
  array['eb938e5d-544e-4ec9-b302-360a6414d1fa','6d1fb31b-d67e-47df-8679-a34c67d67f55','e18e978e-eecb-498f-a2d5-efdaaa54806a','dc79b1c8-ef32-4d93-b733-1187e57d92e4']::uuid[],
  'dc79b1c8-ef32-4d93-b733-1187e57d92e4', '32b73b9b-ec97-42d2-be51-7d37c865dccc')
on conflict (id) do nothing;

-- تحويل نص لوقت بدون ما يوقف الفحص لو الصيغة غلط
create or replace function public.opd_try_ts(p text)
returns timestamptz language plpgsql immutable set search_path = '' as $$
declare v text := btrim(coalesce(p, '')); m text[]; h int;
begin
  if v = '' then return null; end if;
  if v ~ '^\d{4}-\d{2}-\d{2}T.*(Z|[+-]\d{2}:?\d{2})$' then return v::timestamptz; end if;
  -- «9:41:52 AM 2026/12/20» (نص بتوقيت الرياض)
  m := regexp_match(v, '^(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM|ص|م)\s+(\d{4})/(\d{1,2})/(\d{1,2})$', 'i');
  if m is not null then
    h := m[1]::int % 12 + case when upper(m[4]) in ('PM','م') then 12 else 0 end;
    return make_timestamp(m[5]::int, m[6]::int, m[7]::int, h, m[2]::int, coalesce(m[3], '0')::double precision) at time zone 'Asia/Riyadh';
  end if;
  -- «12/23/2026 22:37:37» (شهر/يوم/سنة)
  m := regexp_match(v, '^(\d{1,2})/(\d{1,2})/(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?$');
  if m is not null then
    return make_timestamp(m[3]::int, m[1]::int, m[2]::int, m[4]::int, m[5]::int, coalesce(m[6], '0')::double precision) at time zone 'Asia/Riyadh';
  end if;
  m := regexp_match(v, '^(\d{4})/(\d{1,2})/(\d{1,2})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?$');
  if m is not null then
    return make_timestamp(m[1]::int, m[2]::int, m[3]::int, m[4]::int, m[5]::int, coalesce(m[6], '0')::double precision) at time zone 'Asia/Riyadh';
  end if;
  return (v::timestamp) at time zone 'Asia/Riyadh';
exception when others then return null;
end $$;

-- يقدر الموظف يحجز لهالعيادة؟
create or replace function public.opd_dist_can(p_user uuid, p_clinic text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when coalesce(btrim(p_clinic), '') = '' then true
    when exists (select 1 from public.opd_clinic_perms where user_id = p_user) then
      exists (select 1 from public.opd_clinic_perms where user_id = p_user and clinic = btrim(p_clinic))
    else not exists (select 1 from public.opd_clinic_restricted where clinic = btrim(p_clinic)) end
$$;

-- اليوم والفترة لوقت وصول الطلب
create or replace function public.opd_dist_period(p timestamptz)
returns table (day date, period text) language sql stable set search_path = '' as $$
  select (t)::date,
    case when extract(dow from t) in (5, 6) then 'N'
         when t::time >= time '07:30' and t::time < time '11:30' then 'P1'
         when t::time >= time '11:30' and t::time < time '15:30' then 'P2'
         when t::time >= time '15:30' and t::time < time '19:30' then 'P3'
         else 'N' end
  from (select (p at time zone 'Asia/Riyadh') + interval '30 minutes' as t) x
$$;

-- الموجودين في الفترة حسب جدول الموظفين (بدون اللي في إجازة)
create or replace function public.opd_dist_present(p_day date, p_period text)
returns table (user_id uuid, name text, in_pool boolean) language sql stable security definer set search_path = '' as $$
  select distinct on (m.user_id) m.user_id, t.name,
         not (m.user_id = any (coalesce((select excluded from public.opd_dist_settings where id = 1), '{}')))
  from public.opd_team_roster r
  join public.opd_team t on t.id = r.staff_id
  join public.opd_appt_members m on m.employee_no = t.employee_no and m.status = 'approved'
  where t.employee_no is not null
    and r.shift = any (case p_period when 'P1' then array['A'] when 'P2' then array['A','B'] when 'P3' then array['B','C'] else array[]::text[] end)
    and p_day >= r.valid_from and (r.valid_to is null or p_day <= r.valid_to)
    and case when r.one_day then p_day = r.valid_from
             else (r.weekday is null and extract(dow from p_day) <= 4) or extract(dow from p_day) = r.weekday end
    and not exists (select 1 from public.opd_team_leaves l where l.staff_id = t.id and l.status = 'approved' and p_day between l.start_date and l.end_date)
  order by m.user_id
$$;

-- خطة اليوم: مين ماسك كل مجموعة في الفترة (الدور يلف يومياً)
create or replace function public.opd_dist_plan(p_day date, p_period text)
returns table (grp text, user_id uuid, name text) language plpgsql stable security definer set search_path = '' as $$
declare pool uuid[]; names text[]; n int; off int; i int; g text[] := array['G1','G2','G3','G4','G5'];
begin
  if p_period not in ('P1','P2','P3') then return; end if;
  select array_agg(p.user_id order by p.name), array_agg(p.name order by p.name) into pool, names
  from public.opd_dist_present(p_day, p_period) p where p.in_pool;
  n := coalesce(array_length(pool, 1), 0);
  if n = 0 then return; end if;
  off := ((p_day - date '2026-01-04') + case p_period when 'P2' then 2 when 'P3' then 4 else 0 end);
  for i in 0 .. greatest(n, 5) - 1 loop
    grp := g[(i % 5) + 1];
    user_id := pool[((i + off) % n) + 1];
    name := names[((i + off) % n) + 1];
    return next;
  end loop;
end $$;

create or replace function public.opd_dist_group(p_source text, p_service text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_source = 'pe' then 'G4'
    when p_source = 'fu' then 'G2'
    when p_service = 'تجديد الموعد' then 'G1'
    when p_service = 'تعديل الموعد' then 'G2'
    when p_service = 'إعادة جدولة تعطل النظام' then 'G4'
    else 'G3' end
$$;

-- اختيار المسؤول عن طلب
create or replace function public.opd_dist_pick(p_grp text, p_clinic text, p_day date, p_period text,
  out assignee uuid, out how text)
language plpgsql stable security definer set search_path = '' as $$
declare s public.opd_dist_settings;
begin
  select * into s from public.opd_dist_settings where id = 1;
  if p_period = 'N' then assignee := s.night_user; how := 'night'; return; end if;
  -- صاحب المجموعة اللي عنده صلاحية العيادة (الأقل طلبات)
  select p.user_id into assignee from public.opd_dist_plan(p_day, p_period) p
  where p.grp = p_grp and public.opd_dist_can(p.user_id, p_clinic)
  order by (select count(*) from public.opd_dist_assign a where a.assignee = p.user_id and a.day = p_day and a.period = p_period), p.name
  limit 1;
  if assignee is not null then how := 'holder'; return; end if;
  -- أي موظف في الدور عنده الصلاحية
  select p.user_id into assignee from public.opd_dist_present(p_day, p_period) p
  where p.in_pool and public.opd_dist_can(p.user_id, p_clinic)
  order by (select count(*) from public.opd_dist_assign a where a.assignee = p.user_id and a.day = p_day and a.period = p_period), p.name
  limit 1;
  if assignee is not null then how := 'perm'; return; end if;
  -- أي موجود عنده الصلاحية ولو كان مستثنى من الدور
  select p.user_id into assignee from public.opd_dist_present(p_day, p_period) p
  where public.opd_dist_can(p.user_id, p_clinic)
  order by (select count(*) from public.opd_dist_assign a where a.assignee = p.user_id and a.day = p_day and a.period = p_period), p.name
  limit 1;
  if assignee is not null then how := 'other'; return; end if;
  assignee := s.fallback_user; how := 'none';
end $$;

-- تسجيل المسؤول عن الطلبات الجديدة. p_items: [{source:'es', sheet, key, ts, clinic}] من الخدمات الإلكترونية.
-- بلاغات تجربة المريض وحالات «حجز موعد جديد» تنقرى من القاعدة مباشرة.
create or replace function public.opd_dist_sync(p_items jsonb default '[]'::jsonb, p_msgs jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.opd_dist_settings; r record; pr record; pk record; n_new int := 0; n_none int := 0; n_closed int := 0;
  start_ts timestamptz; open_es text[];
begin
  if coalesce(auth.role(), '') <> 'service_role'
     and not (public.opd_is_approved() and (public.opd_has_perm('eservices') or public.opd_has_perm('pe_handle') or public.opd_kpi_is_admin())) then
    raise exception 'Not authorized';
  end if;
  select * into s from public.opd_dist_settings where id = 1;
  if s is null or (now() at time zone 'Asia/Riyadh')::date < s.active_from then
    return jsonb_build_object('active', false, 'from', s.active_from);
  end if;
  start_ts := (s.active_from::timestamp + time '07:00') at time zone 'Asia/Riyadh';

  for r in
    select 'es'::text src, (e->>'sheet') || '#' || (e->>'key') ref, e->>'sheet' service, nullif(btrim(e->>'clinic'), '') clinic,
           public.opd_try_ts(e->>'ts') ts
    from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) e
    where public.opd_try_ts(e->>'ts') is not null and coalesce(e->>'key', '') <> ''
    union all
    select 'pe', c.id::text, coalesce(nullif(c.request_type, ''), 'بلاغ'), nullif(btrim(c.department), ''), c.created_at
    from public.opd_pe_cases c where c.status <> 'closed'
    union all
    select 'fu', f.id::text, 'حجز موعد جديد', nullif(btrim(coalesce(nullif(f.to_clinic, ''), f.clinic)), ''), coalesce(f.stage_at, f.created_at)
    from public.opd_fu_cases f where f.state = 'book' and not f.sample
  loop
    if exists (select 1 from public.opd_dist_assign a where a.source = r.src and a.ref = r.ref) then continue; end if;
    select * into pr from public.opd_dist_period(greatest(r.ts, start_ts));
    select * into pk from public.opd_dist_pick(public.opd_dist_group(r.src, r.service), r.clinic, pr.day, pr.period);
    insert into public.opd_dist_assign (source, ref, grp, service, clinic, arrived_at, day, period, assignee, how)
    values (r.src, r.ref, public.opd_dist_group(r.src, r.service), r.service, r.clinic, r.ts, pr.day, pr.period, pk.assignee, pk.how)
    on conflict do nothing;
    n_new := n_new + 1;
    if pk.how = 'none' then n_none := n_none + 1; end if;
  end loop;

  -- اقفال اللي انحلت (الخدمات الإلكترونية تُقفل فقط إذا وصلت القائمة كاملة من الفحص الدوري)
  if coalesce(auth.role(), '') = 'service_role' then
    select array_agg((e->>'sheet') || '#' || (e->>'key')) into open_es from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) e;
    update public.opd_dist_assign a set closed_at = now()
    where a.closed_at is null and a.source = 'es' and not (a.ref = any (coalesce(open_es, '{}')));
    get diagnostics n_closed = row_count;
  end if;
  update public.opd_dist_assign a set closed_at = now()
  where a.closed_at is null and a.source = 'pe' and exists (select 1 from public.opd_pe_cases c where c.id::text = a.ref and c.status = 'closed');
  update public.opd_dist_assign a set closed_at = now()
  where a.closed_at is null and a.source = 'fu' and not exists (select 1 from public.opd_fu_cases f where f.id::text = a.ref and f.state = 'book');

  -- الرسائل: وقت الجاهزية ووقت الإرسال، والمسؤول مناوب الرسائل في فترتها
  if p_msgs is not null and coalesce(auth.role(), '') = 'service_role' then
    insert into public.opd_dist_msgs (key, service, ready_at, sent_at, status, sender, day, period, holder, due_at, updated_at)
    select distinct on (m.k) m.k, m.service, m.ready, m.sent, m.status, m.sender, pp.day, pp.period,
           case when pp.period = 'N' then s.night_user
                else (select p.user_id from public.opd_dist_plan(pp.day, pp.period) p where p.grp = 'G5' limit 1) end,
           case pp.period when 'P1' then (pp.day + time '11:30') at time zone 'Asia/Riyadh'
                          when 'P2' then (pp.day + time '15:30') at time zone 'Asia/Riyadh'
                          when 'P3' then (pp.day + time '19:30') at time zone 'Asia/Riyadh'
                          else m.ready + interval '12 hours' end,
           now()
    from (select x->>'key' k, x->>'service' service, public.opd_try_ts(x->>'ready') ready, public.opd_try_ts(x->>'sent') sent,
                 x->>'status' status, nullif(x->>'sender', '') sender
          from jsonb_array_elements(p_msgs) x) m
    cross join lateral public.opd_dist_period(m.ready) pp
    where coalesce(m.k, '') <> '' and m.ready is not null and m.ready >= start_ts
    order by m.k
    on conflict (key) do update set sent_at = coalesce(excluded.sent_at, public.opd_dist_msgs.sent_at),
      status = excluded.status, sender = coalesce(excluded.sender, public.opd_dist_msgs.sender), updated_at = now();
  end if;

  return jsonb_build_object('active', true, 'new', n_new, 'none', n_none, 'closed', n_closed);
end $$;

-- لصفحة الموظف: مسؤولي طلبات معيّنة + عياداتي
create or replace function public.opd_dist_for(p_refs text[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when not public.opd_is_approved() then null else jsonb_build_object(
    'me', auth.uid(),
    'admin', public.opd_kpi_is_admin(),
    'active', (now() at time zone 'Asia/Riyadh')::date >= (select active_from from public.opd_dist_settings where id = 1),
    'clinics', (select jsonb_agg(clinic) from public.opd_clinic_perms where user_id = auth.uid()),
    'restricted', (select jsonb_agg(clinic) from public.opd_clinic_restricted),
    'rows', coalesce((select jsonb_object_agg(a.source || ':' || a.ref, jsonb_build_object('u', a.assignee, 'n',
        (select m.full_name from public.opd_appt_members m where m.user_id = a.assignee), 'how', a.how))
      from public.opd_dist_assign a where (a.source || ':' || a.ref) = any (p_refs)), '{}'::jsonb)) end
$$;

-- «مهامي»: مجموعاتي اليوم وطلباتي المفتوحة
create or replace function public.opd_dist_my()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := auth.uid(); d date := (now() at time zone 'Asia/Riyadh')::date; s public.opd_dist_settings; out jsonb := '[]'::jsonb; p text;
  labels jsonb := '{"G1":"التجديد","G2":"التعديل وحجز موعد جديد","G3":"الاستعلام والإثبات والإلغاء وتحديث الجوال","G4":"بلاغات تجربة المريض وإعادة الجدولة","G5":"الرسائل"}';
  times jsonb := '{"P1":["7:30 ص","11:30 ص","11:00 ص"],"P2":["11:30 ص","3:30 م","3:00 م"],"P3":["3:30 م","7:30 م","7:00 م"]}';
begin
  if not public.opd_is_approved() then return null; end if;
  select * into s from public.opd_dist_settings where id = 1;
  foreach p in array array['P1','P2','P3'] loop
    out := out || coalesce((select jsonb_agg(jsonb_build_object('period', p, 'from', times->p->>0, 'to', times->p->>1, 'msg_from', times->p->>2,
                'grp', x.grp, 'label', labels->>x.grp)) from public.opd_dist_plan(d, p) x where x.user_id = uid), '[]'::jsonb);
  end loop;
  return jsonb_build_object('active', d >= s.active_from, 'from', s.active_from, 'today', d,
    'night', uid = s.night_user, 'duties', out,
    'open', (select count(*) from public.opd_dist_assign where assignee = uid and closed_at is null),
    'msgs_open', (select count(*) from public.opd_dist_msgs where holder = uid and sent_at is null and status is distinct from 'تم' and day = d));
end $$;

-- للمدير: خطة اليوم والأحمال والتنبيهات ومهلة الرسائل
create or replace function public.opd_dist_admin(p_day date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d date := coalesce(p_day, (now() at time zone 'Asia/Riyadh')::date);
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object('day', d,
    'settings', (select to_jsonb(s) from public.opd_dist_settings s where id = 1),
    'plan', (select coalesce(jsonb_agg(jsonb_build_object('period', p, 'grp', x.grp, 'name', x.name) order by p, x.grp), '[]'::jsonb)
             from unnest(array['P1','P2','P3']) p cross join lateral public.opd_dist_plan(d, p) x),
    'load', (select coalesce(jsonb_agg(jsonb_build_object('name', m.full_name, 'n', z.n, 'open', z.o) order by z.n desc), '[]'::jsonb)
             from (select assignee, count(*) n, count(*) filter (where closed_at is null) o from public.opd_dist_assign where day = d group by 1) z
             left join public.opd_appt_members m on m.user_id = z.assignee),
    'none', (select coalesce(jsonb_agg(jsonb_build_object('service', a.service, 'clinic', a.clinic, 'at', a.assigned_at, 'period', a.period) order by a.assigned_at desc), '[]'::jsonb)
             from public.opd_dist_assign a where a.how = 'none' and a.closed_at is null),
    'msgs', (select coalesce(jsonb_agg(jsonb_build_object('period', z.period, 'name', m.full_name, 'total', z.t, 'ontime', z.ok, 'late', z.late, 'open', z.op) order by z.period), '[]'::jsonb)
             from (select period, holder, count(*) t, count(*) filter (where sent_at <= due_at) ok,
                          count(*) filter (where coalesce(sent_at, now()) > due_at) late, count(*) filter (where sent_at is null) op
                   from public.opd_dist_msgs where day = d group by 1, 2) z
             left join public.opd_appt_members m on m.user_id = z.holder));
end $$;

create or replace function public.opd_dist_seen()
returns integer language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  update public.opd_dist_assign set seen = true where how = 'none' and not seen;
  get diagnostics n = row_count; return n;
end $$;

-- صلاحيات العيادات من صفحة الصلاحيات (المدير)
create or replace function public.opd_clinic_perms_all()
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when not public.opd_kpi_is_admin() then null else jsonb_build_object(
    'clinics', (select coalesce(jsonb_agg(name order by sort_order, name), '[]'::jsonb) from public.opd_eservice_clinics where active),
    'restricted', (select coalesce(jsonb_agg(clinic), '[]'::jsonb) from public.opd_clinic_restricted),
    'perms', (select coalesce(jsonb_object_agg(u, cl), '{}'::jsonb) from (select user_id u, jsonb_agg(clinic order by clinic) cl from public.opd_clinic_perms group by 1) z)) end
$$;

-- p_clinics = null: كل العيادات (يرجع للأصل). مصفوفة: هذي العيادات فقط.
create or replace function public.opd_clinic_perms_set(p_user uuid, p_clinics text[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  delete from public.opd_clinic_perms where user_id = p_user;
  if p_clinics is not null then
    insert into public.opd_clinic_perms (user_id, clinic, updated_by)
    select p_user, btrim(c), 'المنصة' from unnest(p_clinics) c where coalesce(btrim(c), '') <> '' on conflict do nothing;
  end if;
  insert into public.opd_audit_log (actor, action, target, detail)
  values (auth.uid(), 'clinic_perms_set', p_user, jsonb_build_object('clinics', p_clinics));
end $$;

revoke all on function public.opd_dist_can(uuid, text), public.opd_dist_period(timestamptz), public.opd_dist_present(date, text),
  public.opd_dist_plan(date, text), public.opd_dist_group(text, text), public.opd_dist_pick(text, text, date, text) from public, anon, authenticated;
grant execute on function public.opd_dist_can(uuid, text), public.opd_dist_period(timestamptz), public.opd_dist_present(date, text),
  public.opd_dist_plan(date, text), public.opd_dist_group(text, text), public.opd_dist_pick(text, text, date, text) to service_role;
revoke all on function public.opd_dist_sync(jsonb, jsonb), public.opd_dist_for(text[]), public.opd_dist_my(), public.opd_dist_admin(date),
  public.opd_dist_seen(), public.opd_clinic_perms_all(), public.opd_clinic_perms_set(uuid, text[]) from public, anon;
grant execute on function public.opd_dist_sync(jsonb, jsonb), public.opd_dist_for(text[]), public.opd_dist_my(), public.opd_dist_admin(date),
  public.opd_dist_seen(), public.opd_clinic_perms_all(), public.opd_clinic_perms_set(uuid, text[]) to authenticated, service_role;

-- ربط ثلاثة من جدول الموظفين بحساباتهم (تطابق الاسم)، والعليان والزيدي لهم كل العيادات ومعها العيون: نُفّذ مرة وحدة في الترحيل distribution_clinic_perms.
-- opd_shift_plan_: المسؤول = opd_dist_assign ثم المكلّف ثم المشرف. opd_my_ping: «distnone» للمدير. (ترحيل distribution_shift_responsible_ping)
