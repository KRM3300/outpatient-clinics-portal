-- [2026-12-30] تواريخ رمضان في المنصة (قرار خالد): من تقويم أم القرى مقدماً، والمدير يعدّلها يوماً عند إعلان الرؤية.
-- يُقبل وقت دوام رمضان من «البداية» إلى «النهاية» + يوم احتياطي لاكتمال الشهر. الواجهة تقرأ نفس الجدول (opd_ramadan_list).
create table if not exists public.opd_ramadan (
  hijri_year int primary key check (hijri_year between 1440 and 1500),
  starts date not null,
  ends date not null check (ends > starts and ends - starts between 27 and 31),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
alter table public.opd_ramadan enable row level security;
insert into public.opd_ramadan (hijri_year, starts, ends) values
  (1448, '2027-02-08', '2027-03-08'), (1449, '2028-01-28', '2028-02-25'), (1450, '2029-01-16', '2029-02-13'),
  (1451, '2030-01-05', '2030-02-03'), (1452, '2030-12-26', '2031-01-23'), (1453, '2031-12-16', '2032-01-13')
on conflict (hijri_year) do nothing;
create trigger opd_audit_row after insert or update or delete on public.opd_ramadan for each row execute function public.opd_audit_row_trg('full');

create or replace function public.opd_es_in_ramadan_(d date) returns boolean language sql stable security definer set search_path to ''
as $$ select exists (select 1 from public.opd_ramadan r where d between r.starts and r.ends + 1) $$;
revoke all on function public.opd_es_in_ramadan_(date) from public, anon;
grant execute on function public.opd_es_in_ramadan_(date) to authenticated, service_role;

create or replace function public.opd_ramadan_list() returns jsonb language sql stable security definer set search_path to ''
as $$ select case when auth.uid() is not null then coalesce((select jsonb_agg(jsonb_build_object('year', hijri_year, 'starts', starts, 'ends', ends) order by hijri_year) from public.opd_ramadan), '[]'::jsonb) end $$;
revoke all on function public.opd_ramadan_list() from public, anon;
grant execute on function public.opd_ramadan_list() to authenticated;

create or replace function public.opd_ramadan_set(p_year int, p_starts date, p_ends date) returns void language plpgsql security definer set search_path to ''
as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'غير مصرح'; end if;
  if p_ends <= p_starts or p_ends - p_starts not between 27 and 31 then raise exception 'مدة رمضان يجب أن تكون 28 إلى 32 يوماً'; end if;
  insert into public.opd_ramadan (hijri_year, starts, ends, updated_at, updated_by) values (p_year, p_starts, p_ends, now(), auth.uid())
  on conflict (hijri_year) do update set starts = excluded.starts, ends = excluded.ends, updated_at = now(), updated_by = auth.uid();
end $$;
revoke all on function public.opd_ramadan_set(int, date, date) from public, anon;
grant execute on function public.opd_ramadan_set(int, date, date) to authenticated;

CREATE OR REPLACE FUNCTION public.opd_es_appt_ok_(v text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare m text[]; h int; mins int; d date;
begin
  m := regexp_match(v, '^موعدكم في عيادة .{2,60} يوم (?:الأحد|الاثنين|الثلاثاء|الأربعاء|الخميس) (\d{2})/(\d{2})/(\d{4}) الساعة (\d{1,2}):(\d{2}) (ص|م)$');
  if m is null then return false; end if;
  begin d := make_date(m[3]::int, m[2]::int, m[1]::int); exception when others then return false; end;
  h := m[4]::int % 12 + case when m[6] = 'م' then 12 else 0 end;
  mins := h * 60 + m[5]::int;
  if public.opd_es_in_ramadan_(d) then
    return mins between 600 and 960 or mins between 1260 and 1439;
  end if;
  return mins between 450 and 1170;
end $function$;
