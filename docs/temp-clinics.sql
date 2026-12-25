-- العيادات المؤقتة في صفحة جدول العيادات (25 ديسمبر 2026)
-- كل صف عيادة بتاريخ واحد: ما تتكرر، وما ترجع من opd_clinic_schedule_get بعد انتهاء يومها.
-- مستقل عن opd_clinic_schedule، فمزامنة الشيت ما تمسحه. SCH_DATA ما يتغير، والمؤقت في مفتاح TEMP.
create table if not exists public.opd_temp_clinics (
  id bigint generated always as identity primary key,
  day date not null check (extract(dow from day) between 0 and 4),
  period smallint not null check (period between 0 and 2),
  clinic text not null check (length(clinic) between 2 and 120),
  name text not null check (length(name) between 2 and 120),
  full_name text not null default '',
  triage text check (triage in ('internal', 'external')),
  room text check (length(room) <= 20),
  req_id bigint references public.opd_sc_requests(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (day, period, clinic, full_name)
);
create index if not exists opd_temp_clinics_req on public.opd_temp_clinics (req_id);
alter table public.opd_temp_clinics enable row level security;
revoke all on public.opd_temp_clinics from public, anon, authenticated;

create or replace function public.opd_clinic_schedule_get()
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select c.data || jsonb_build_object('updated_at', c.updated_at, 'TEMP', (
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('date', t.day, 'period', t.period, 'clinic', t.clinic,
      'name', t.name, 'fullName', t.full_name, 'triage', t.triage, 'room', t.room)) order by t.day, t.period, t.clinic), '[]'::jsonb)
    from public.opd_temp_clinics t where t.day >= (now() at time zone 'Asia/Riyadh')::date))
  from public.opd_clinic_schedule c where c.id = 1;
$fn$;

-- طلب عيادة مؤقتة من رابط الأطباء: يظهر في الجدول أول ما تصير حالته «تم»، ويتحدث مع أي تعديل، وينشال إذا تغيرت حالته.
create or replace function public.opd_temp_from_request_()
returns trigger language plpgsql security definer set search_path = '' as $fn$
begin
  delete from public.opd_temp_clinics where req_id = new.id;
  if new.state = 'done' and new.clinic_type = 'temporary' and new.auto_of is null and new.end_on is not null and new.end_on <= new.start_on + 366 then
    insert into public.opd_temp_clinics (day, period, clinic, name, full_name, triage, req_id)
    select g.d::date, (i->>'p2')::smallint, coalesce(sc.clinic, i->>'clinic2'), coalesce(nm.name, new.full_name, new.doctor), coalesce(new.full_name, ''),
      case i->>'kind' when 'int' then 'internal' when 'ext' then 'external' end, new.id
    from jsonb_array_elements(new.items) i
    cross join lateral generate_series(new.start_on::timestamp, new.end_on::timestamp, interval '1 day') g(d)
    left join lateral (select e->>'clinic' clinic from public.opd_clinic_schedule c, jsonb_array_elements(c.data->'SCH_DATA') e
      where c.id = 1 and i->>'kind' in ('int', 'ext') and e->>'clinic' = (i->>'clinic2') || ' Screening' limit 1) sc on true
    left join lateral (select e->>'name' name from public.opd_clinic_schedule c, jsonb_array_elements(c.data->'SCH_DATA') e
      where c.id = 1 and upper(btrim(e->>'fullName')) = upper(btrim(new.full_name)) limit 1) nm on true
    where i->>'op' in ('add', 'move') and i->>'clinic2' is not null and (i->>'p2') ~ '^[0-2]$'
      and extract(dow from g.d) = (i->>'d2')::int and extract(dow from g.d) between 0 and 4
    on conflict do nothing;
  end if;
  return new;
end $fn$;
revoke all on function public.opd_temp_from_request_() from public, anon, authenticated;
drop trigger if exists opd_temp_from_request on public.opd_sc_requests;
create trigger opd_temp_from_request after insert or update of state, items, start_on, end_on, clinic_type on public.opd_sc_requests
  for each row execute function public.opd_temp_from_request_();
