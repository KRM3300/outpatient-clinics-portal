-- لوحة المؤشرات: أعداد تجربة المريض وعدم الالتزام لفترة (10 ديسمبر 2026). أعداد فقط بدون أسماء أو ملفات مرضى.
create or replace function public.opd_kpi_live(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare a timestamptz := (p_from::timestamp at time zone 'Asia/Riyadh');
        b timestamptz := ((p_to + 1)::timestamp at time zone 'Asia/Riyadh');
        pe jsonb; nc jsonb;
begin
  if not (public.opd_kpi_is_admin() or public.opd_kpi_can_view()) then raise exception 'not_authorized'; end if;
  if p_to < p_from or p_to - p_from > 800 then raise exception 'bad_range'; end if;

  select jsonb_build_object(
    'total', count(*),
    'open', count(*) filter (where status <> 'closed'),
    'closed', count(*) filter (where status = 'closed'),
    'openNow', (select count(*) from opd_pe_cases where status <> 'closed'),
    'avgCloseHours', round(avg(extract(epoch from (closed_at - created_at)) / 3600) filter (where closed_at is not null)::numeric, 1),
    'byType', coalesce((select jsonb_agg(jsonb_build_array(t, n) order by n desc) from (select coalesce(case_type, '—') t, count(*) n from opd_pe_cases where created_at >= a and created_at < b group by 1) x), '[]'),
    'byDept', coalesce((select jsonb_agg(jsonb_build_array(t, n) order by n desc) from (select coalesce(nullif(department, ''), '—') t, count(*) n from opd_pe_cases where created_at >= a and created_at < b group by 1 order by 2 desc limit 12) x), '[]'),
    'byReason', coalesce((select jsonb_agg(jsonb_build_array(t, n) order by n desc) from (select left(coalesce(nullif(reason, ''), nullif(request_type, ''), '—'), 60) t, count(*) n from opd_pe_cases where created_at >= a and created_at < b group by 1 order by 2 desc limit 12) x), '[]'),
    'daily', coalesce((select jsonb_object_agg(d, n) from (select to_char(created_at at time zone 'Asia/Riyadh', 'YYYY-MM-DD') d, count(*) n from opd_pe_cases where created_at >= a and created_at < b group by 1) x), '{}')
  ) into pe from opd_pe_cases where created_at >= a and created_at < b;

  select jsonb_build_object(
    'total', count(*),
    'byType', coalesce((select jsonb_agg(jsonb_build_array(t, n) order by n desc) from (select coalesce(nullif(observation_type, ''), '—') t, count(*) n from opd_nc_reports where occurred_at >= a and occurred_at < b group by 1 order by 2 desc limit 15) x), '[]'),
    'byNature', coalesce((select jsonb_agg(jsonb_build_array(t, n) order by n desc) from (select coalesce(nullif(work_nature, ''), '—') t, count(*) n from opd_nc_reports where occurred_at >= a and occurred_at < b group by 1 order by 2 desc limit 12) x), '[]'),
    'bySpecialty', coalesce((select jsonb_agg(jsonb_build_array(t, n) order by n desc) from (select coalesce(nullif(specialty, ''), '—') t, count(*) n from opd_nc_reports where occurred_at >= a and occurred_at < b group by 1 order by 2 desc limit 12) x), '[]'),
    'daily', coalesce((select jsonb_object_agg(d, n) from (select to_char(occurred_at at time zone 'Asia/Riyadh', 'YYYY-MM-DD') d, count(*) n from opd_nc_reports where occurred_at >= a and occurred_at < b group by 1) x), '{}')
  ) into nc from opd_nc_reports where occurred_at >= a and occurred_at < b;

  return jsonb_build_object('pe', pe, 'nc', nc);
end $$;
revoke all on function public.opd_kpi_live(date, date) from public;
grant execute on function public.opd_kpi_live(date, date) to authenticated;
