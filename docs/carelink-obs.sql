-- كير لينك: التنبيهات والرصد + مبادرات التحسين (28 ديسمبر 2026، قرار خالد حسب الإطار 1.7)
-- (migration carelink_obs_initiatives). جداول مقفلة والوصول عبر دوال SECURITY DEFINER. نفس بوابة المسارات opd_clp_can() (تجربة).
-- المؤشرات وعدد المبادرات لكل فنية للمدير فقط.

create table if not exists public.opd_cl_obs (
  id bigserial primary key,
  kind text not null check (kind in ('alert', 'dept')),          -- alert: تنبيه صاحب إجراء، dept: حالة قادمة من قسم آخر
  party_type text not null check (party_type in ('طبيب', 'تمريض', 'موظف', 'قسم')),
  party_name text,
  dept text,
  topic text not null,
  unwritten boolean not null default false,                       -- إجراء غير مكتوب أو غير واضح
  note text,
  started_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolution text,
  escalation smallint not null default 0 check (escalation between 0 and 3),  -- 1 المشرف، 2 المدير، 3 الإدارة الطبية
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  log jsonb not null default '[]'::jsonb
);
create index if not exists opd_cl_obs_started on public.opd_cl_obs (started_at desc);
alter table public.opd_cl_obs enable row level security;
revoke all on public.opd_cl_obs from public, anon, authenticated;
revoke all on sequence public.opd_cl_obs_id_seq from public, anon, authenticated;

create table if not exists public.opd_cl_initiatives (
  id bigserial primary key,
  quarter text not null check (quarter ~ '^\d{4}-Q[1-4]$'),
  title text not null,
  observed text not null,
  proposal text not null,
  status text not null default 'مقترحة' check (status in ('مقترحة', 'معتمدة', 'قيد التنفيذ', 'منفذة', 'مرفوضة')),
  decision text,
  owner uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  log jsonb not null default '[]'::jsonb
);
alter table public.opd_cl_initiatives enable row level security;
revoke all on public.opd_cl_initiatives from public, anon, authenticated;
revoke all on sequence public.opd_cl_initiatives_id_seq from public, anon, authenticated;

create or replace function public.opd_cl_quarter(d date) returns text language sql immutable set search_path = '' as $$
  select extract(year from d)::int || '-Q' || extract(quarter from d)::int;
$$;

-- ===== التنبيهات والرصد =====
create or replace function public.opd_clo_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare lead boolean := public.opd_clp_lead();
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  return jsonb_build_object('lead', lead, 'now', now(),
    'rows', (select coalesce(jsonb_agg(to_jsonb(o) - 'created_by' || jsonb_build_object('by', public.opd_clp_name(o.created_by), 'mine', o.created_by = auth.uid(),
               'repeat', case when lead and o.party_name is not null then (select count(*) from public.opd_cl_obs x where x.kind = 'alert' and x.party_name = o.party_name and x.topic = o.topic and x.started_at > now() - interval '30 days') else null end)
               order by (o.resolved_at is null) desc, o.started_at desc), '[]')
             from public.opd_cl_obs o
             where (lead or o.created_by = auth.uid()) and (o.resolved_at is null or o.started_at > now() - interval '60 days')));
end $$;

create or replace function public.opd_clo_add(p jsonb) returns bigint language plpgsql security definer set search_path = '' as $$
declare v_id bigint; k text := p->>'kind'; pt text := p->>'party_type'; t text := left(btrim(coalesce(p->>'topic', '')), 160);
  st timestamptz := coalesce(nullif(p->>'started_at', '')::timestamptz, now());
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  if k not in ('alert', 'dept') then raise exception 'اختر النوع'; end if;
  if pt not in ('طبيب', 'تمريض', 'موظف', 'قسم') then raise exception 'اختر صاحب الإجراء'; end if;
  if char_length(t) < 3 then raise exception 'اختر الإجراء أو نوع الحالة'; end if;
  if st > now() + interval '5 minutes' or st < now() - interval '7 days' then raise exception 'وقت البداية غير صحيح'; end if;
  insert into public.opd_cl_obs (kind, party_type, party_name, dept, topic, unwritten, note, started_at, log)
  values (k, pt, nullif(left(btrim(coalesce(p->>'party_name', '')), 120), ''), nullif(left(btrim(coalesce(p->>'dept', '')), 120), ''), t,
          coalesce((p->>'unwritten')::boolean, false), nullif(left(btrim(coalesce(p->>'note', '')), 1000), ''), st,
          jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', 'توثيق')))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.opd_clo_close(p_id bigint, p_resolution text, p_resolved_at timestamptz) returns void language plpgsql security definer set search_path = '' as $$
declare o public.opd_cl_obs; r text := nullif(left(btrim(coalesce(p_resolution, '')), 1000), ''); t timestamptz := coalesce(p_resolved_at, now());
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  select * into o from public.opd_cl_obs where id = p_id;
  if o.id is null then raise exception 'الحالة غير موجودة، حدّث الصفحة'; end if;
  if not public.opd_clp_lead() and o.created_by <> auth.uid() then raise exception 'الحالة مو لك'; end if;
  if r is null then raise exception 'اكتب وش صار والحل'; end if;
  if t < o.started_at or t > now() + interval '5 minutes' then raise exception 'وقت الحل غير صحيح'; end if;
  update public.opd_cl_obs set resolved_at = t, resolution = r,
    log = log || jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', 'إغلاق')) where id = p_id;
end $$;

create or replace function public.opd_clo_escalate(p_id bigint, p_level int, p_note text) returns void language plpgsql security definer set search_path = '' as $$
declare o public.opd_cl_obs;
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  select * into o from public.opd_cl_obs where id = p_id;
  if o.id is null then raise exception 'الحالة غير موجودة، حدّث الصفحة'; end if;
  if p_level not between 1 and 3 then raise exception 'اختر مستوى التصعيد'; end if;
  if p_level = 1 and not (public.opd_clp_lead() or o.created_by = auth.uid()) then raise exception 'Not authorized'; end if;
  if p_level = 2 and not public.opd_clp_lead() then raise exception 'التصعيد للمدير من المشرفة'; end if;
  if p_level = 3 and not public.opd_kpi_is_admin() then raise exception 'التصعيد للإدارة الطبية من المدير'; end if;
  update public.opd_cl_obs set escalation = greatest(escalation, p_level),
    log = log || jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', 'تصعيد', 'level', p_level, 'note', nullif(left(btrim(coalesce(p_note, '')), 500), ''))) where id = p_id;
end $$;

-- ===== المبادرات =====
create or replace function public.opd_cli_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare lead boolean := public.opd_clp_lead();
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  return jsonb_build_object('lead', lead, 'admin', public.opd_kpi_is_admin(), 'quarter', public.opd_cl_quarter(public.opd_clp_today()),
    'rows', (select coalesce(jsonb_agg(to_jsonb(i) - 'owner' || jsonb_build_object('owner_name', public.opd_clp_name(i.owner), 'mine', i.owner = auth.uid()) order by i.quarter desc, i.created_at desc), '[]')
             from public.opd_cl_initiatives i where lead or i.owner = auth.uid()));
end $$;

create or replace function public.opd_cli_save(p jsonb) returns bigint language plpgsql security definer set search_path = '' as $$
declare v_id bigint := nullif(p->>'id', '')::bigint; i public.opd_cl_initiatives;
  t text := left(btrim(coalesce(p->>'title', '')), 160); ob text := left(btrim(coalesce(p->>'observed', '')), 1500); pr text := left(btrim(coalesce(p->>'proposal', '')), 1500);
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  if char_length(t) < 5 or char_length(ob) < 10 or char_length(pr) < 10 then raise exception 'اكتب العنوان، ووش رصدتي، والمقترح'; end if;
  if v_id is null then
    insert into public.opd_cl_initiatives (quarter, title, observed, proposal, log)
    values (public.opd_cl_quarter(public.opd_clp_today()), t, ob, pr, jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', 'اقتراح')))
    returning id into v_id;
  else
    select * into i from public.opd_cl_initiatives where id = v_id;
    if i.id is null or i.owner <> auth.uid() then raise exception 'المبادرة مو لك'; end if;
    if i.status <> 'مقترحة' then raise exception 'المبادرة انعتمدت أو انرفضت، ما تتعدّل'; end if;
    update public.opd_cl_initiatives set title = t, observed = ob, proposal = pr, updated_at = now(),
      log = log || jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', 'تعديل'))  where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function public.opd_cli_decide(p_id bigint, p_status text, p_note text) returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'القرار للمدير'; end if;
  if p_status not in ('مقترحة', 'معتمدة', 'قيد التنفيذ', 'منفذة', 'مرفوضة') then raise exception 'حالة غير صحيحة'; end if;
  update public.opd_cl_initiatives set status = p_status, decision = nullif(left(btrim(coalesce(p_note, '')), 500), ''), updated_at = now(),
    log = log || jsonb_build_array(jsonb_build_object('at', now(), 'by', public.opd_clp_name(auth.uid()), 'act', p_status)) where id = p_id;
  if not found then raise exception 'المبادرة غير موجودة'; end if;
end $$;

-- ===== مؤشرات الإطار (المدير فقط) =====
create or replace function public.opd_clo_stats() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare q text := public.opd_cl_quarter(public.opd_clp_today());
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    -- عدم التكرار: أول تنبيه لكل (جهة، إجراء) قبل 30 يوماً أو أكثر، وما تكرر خلال 30 يوماً بعده
    'norepeat', (select jsonb_build_object('base', count(*), 'ok', count(*) filter (where not exists (
                   select 1 from public.opd_cl_obs y where y.kind = 'alert' and y.party_name = f.party_name and y.topic = f.topic and y.started_at > f.first_at and y.started_at <= f.first_at + interval '30 days')))
                 from (select party_name, topic, min(started_at) first_at from public.opd_cl_obs where kind = 'alert' and party_name is not null group by 1, 2) f
                 where f.first_at <= now() - interval '30 days'),
    'alerted', (select count(distinct (party_name, topic)) from public.opd_cl_obs where kind = 'alert' and party_name is not null),
    'ontime', (select jsonb_build_object('total', count(*), 'ok', count(*) filter (where resolved_at is not null and resolved_at <= started_at + interval '24 hours'),
                 'open', count(*) filter (where resolved_at is null)) from public.opd_cl_obs),
    'erip', (select coalesce(jsonb_agg(jsonb_build_object('week', w, 'n', n) order by w desc), '[]') from (
               select (started_at at time zone 'Asia/Riyadh')::date - ((extract(dow from (started_at at time zone 'Asia/Riyadh'))::int + 2) % 7) w, count(*) n
               from public.opd_cl_obs where kind = 'dept' and topic ~ 'طوارئ|تنويم' group by 1) z),
    'deptmin', (select jsonb_build_object('n', count(*), 'median', round(percentile_cont(0.5) within group (order by extract(epoch from resolved_at - started_at) / 60)))
                from public.opd_cl_obs where kind = 'dept' and resolved_at is not null),
    'topics', (select coalesce(jsonb_agg(jsonb_build_object('topic', topic, 'kind', kind, 'n', n) order by n desc), '[]') from (
                 select topic, kind, count(*) n from public.opd_cl_obs where started_at > now() - interval '30 days' group by 1, 2) z),
    'unwritten', (select count(*) from public.opd_cl_obs where unwritten),
    'initiatives', (select coalesce(jsonb_agg(jsonb_build_object('name', public.opd_clp_name(m.id), 'n', (select count(*) from public.opd_cl_initiatives i where i.owner = m.id and i.quarter = q))
                      order by public.opd_clp_name(m.id)), '[]') from (select (e->>'id')::uuid id from jsonb_array_elements(public.opd_clp_team()) e) m),
    'quarter', q);
end $$;

do $$
declare f text;
begin
  foreach f in array array['opd_clo_list()', 'opd_clo_add(jsonb)', 'opd_clo_close(bigint, text, timestamptz)', 'opd_clo_escalate(bigint, int, text)',
    'opd_cli_list()', 'opd_cli_save(jsonb)', 'opd_cli_decide(bigint, text, text)', 'opd_clo_stats()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
