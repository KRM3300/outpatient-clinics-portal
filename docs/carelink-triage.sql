-- كير لينك: غياب عيادات الفرز + مؤشرات التبويب (28 ديسمبر 2026، قرار خالد)
create table if not exists public.opd_cl_triage_ns (
  id text primary key,                 -- رقم الموعد في موعد
  appt_date date,
  appt_time text,
  clinic text,
  doctor text,
  name text not null,
  nid text,
  mobile text,
  loaded_at timestamptz not null default now(),
  assignee text,
  contact text check (contact is null or contact in ('تم التواصل','لم يرد','رقم غير صحيح')),
  wants text check (wants is null or wants in ('نعم','لا')),
  note text,
  followed_at timestamptz,
  followed_by text,
  log jsonb not null default '[]'::jsonb
);
create index if not exists opd_cl_triage_ns_date on public.opd_cl_triage_ns (appt_date desc);
alter table public.opd_cl_triage_ns enable row level security;
revoke all on public.opd_cl_triage_ns from public, anon, authenticated;
grant select, insert, update on public.opd_cl_triage_ns to service_role;

-- مؤشرات تبويب كير لينك: أرقام مجمّعة فقط
create or replace function public.opd_cl_stats() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if public.opd_cl_role() is null then raise exception 'Not authorized'; end if;
  with rd as (
    select distinct on (x->>'d') (x->>'d')::date d, nullif(x->>'in','')::int i, coalesce(nullif(x->>'out','')::int, 0) o
    from public.opd_kpi_reports r, jsonb_array_elements(r.summary->'days') x
    where r.report_type in ('reverse_daily','reverse_weekly') and x ? 'd'
    order by x->>'d', r.created_at desc),
  ad as (
    select distinct on (x->>'d') (x->>'d')::date d, x
    from public.opd_kpi_reports r, jsonb_array_elements(r.summary->'days') x
    where r.report_type = 'appointments_daily' and x ? 'd' and jsonb_array_length(coalesce(x->'clinics','[]'::jsonb)) > 0
    order by x->>'d', r.created_at desc),
  tc as (select ad.d, c->>0 clinic, (c->>1)::int att, (c->>2)::int ns from ad, jsonb_array_elements(ad.x->'clinics') c where c->>0 ~ 'فرز'),
  rv as (select appt_status st, appt_date, center from public.opd_cl_reverse)
  select jsonb_build_object(
    'rev', jsonb_build_object(
      'from', (select min(d) from rd), 'to', (select max(d) from rd),
      'out', (select coalesce(sum(o),0) from rd),
      'in', (select coalesce(sum(i),0) from rd where i is not null),
      'out_with_in', (select coalesce(sum(o),0) from rd where i is not null),
      'weeks', (select coalesce(jsonb_agg(w order by w->>'from' desc), '[]') from (
          select jsonb_build_object('from', min(d), 'to', max(d), 'out', sum(o), 'in', sum(i), 'out_with_in', sum(o) filter (where i is not null)) w
          from (select d, i, o, d - ((extract(dow from d)::int + 2) % 7) ws from rd) z group by ws) q)),
    'triage', jsonb_build_object(
      'from', (select min(d) from tc), 'to', (select max(d) from tc),
      'att', (select coalesce(sum(att),0) from tc), 'ns', (select coalesce(sum(ns),0) from tc),
      'clinics', (select coalesce(jsonb_agg(jsonb_build_object('clinic', clinic, 'att', a, 'ns', n) order by n desc, clinic), '[]') from (select clinic, sum(att) a, sum(ns) n from tc group by clinic) q where a + n > 0),
      'days', (select coalesce(jsonb_agg(jsonb_build_object('d', d, 'att', a, 'ns', n) order by d desc), '[]') from (select d, sum(att) a, sum(ns) n from tc group by d) q)),
    'revAppt', jsonb_build_object(
      'from', (select min(appt_date) from rv),
      'arrived', (select count(*) from rv where st in ('وصل','مغلق')),
      'noshow', (select count(*) from rv where st = 'لم يحضر'),
      'cancelled', (select count(*) from rv where st ~ 'ملغ'),
      'resched', (select count(*) from rv where st ~ 'جدول'),
      'booked', (select count(*) from rv where st = 'محجوز'),
      'other', (select count(*) from rv where coalesce(st,'') not in ('وصل','مغلق','لم يحضر','محجوز') and coalesce(st,'') !~ 'ملغ|جدول'),
      'centers', (select coalesce(jsonb_agg(jsonb_build_object('center', center, 'arrived', a, 'noshow', n) order by a + n desc, center), '[]') from (
          select coalesce(nullif(center,''),'غير محدد') center, count(*) filter (where st in ('وصل','مغلق')) a, count(*) filter (where st = 'لم يحضر') n from rv group by 1) q where a + n > 0)),
    'at', now()) into v;
  return v;
end $$;
revoke all on function public.opd_cl_stats() from public, anon;
grant execute on function public.opd_cl_stats() to authenticated;
